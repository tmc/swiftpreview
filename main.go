//go:build darwin && arm64

// Command swiftpreview compiles and renders SwiftUI #Preview blocks without
// Xcode or cgo, and exposes an MCP server for rapid agentic SwiftUI iteration.
//
// Usage:
//
//	swiftpreview mcp [-window] [-ax=true] [-cache-dir dir] [file.swift ...]
//	swiftpreview show [-watch=true] [-scheme dark] [-index 0] <file.swift ...>
//	swiftpreview render [-window] [-out dir] [-width 640] [-height 480] [-scale 2] [-scheme dark] [-json] <file.swift ...>
//	swiftpreview list [-json] <file.swift ...>
//	swiftpreview skills [name]
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"text/tabwriter"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/mcpserver"
	"github.com/tmc/swiftpreview/skills"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}

	cmd := os.Args[1]
	args := os.Args[2:]

	if err := claimStdout(); err != nil {
		log.Fatal(err)
	}

	switch cmd {
	case "mcp", "-mcp", "--mcp":
		runMCP(args)
	case "show", "window":
		if err := runShow(args); err != nil {
			log.Fatal(err)
		}
	case "render":
		if err := runRender(args); err != nil {
			log.Fatal(err)
		}
	case "_render-dylib":
		if err := runRenderDylib(args); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	case "list":
		if err := runList(args); err != nil {
			log.Fatal(err)
		}
	case "skills":
		if err := runSkills(args); err != nil {
			log.Fatal(err)
		}
	case "-h", "--help", "help":
		usage()
	default:
		fmt.Fprintf(os.Stderr, "swiftpreview: unknown command %q\n\n", cmd)
		usage()
		os.Exit(2)
	}
}

func usage() {
	fmt.Fprintf(os.Stderr, `Usage:
  swiftpreview mcp [-window] [-ax=true] [-cache-dir dir] [file.swift ...]
  swiftpreview show [-watch=true] [-scheme dark] [-index 0] <file.swift ...>
  swiftpreview render [-window] [-out dir] [-width 640] [-height 480] [-scale 2] [-scheme dark] [-json] <file.swift ...>
  swiftpreview list [-json] <file.swift ...>
  swiftpreview skills [name]
`)
}

func runMCP(args []string) {
	fs := flag.NewFlagSet("mcp", flag.ExitOnError)
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	showWindow := fs.Bool("window", false, "open a live interactive macOS preview window synced with MCP calls")
	schemeName := fs.String("scheme", "dark", "initial window color scheme: dark or light")
	axTools := fs.Bool("ax", true, "with -window, register ax_* accessibility tools (click, hover, drag, tree, OCR, screenshot) for the live window")
	_ = fs.Parse(args)

	if *showWindow {
		runMCPWithWindow(*cacheDir, strings.ToLower(strings.TrimSpace(*schemeName)) != "light", *axTools, fs.Args())
		return
	}

	exe, _ := os.Executable()
	ui.Main(func() {
		disp := mcpserver.NewMainDispatcher()
		srv := mcpserver.NewServer(mcpserver.Options{
			CacheDir:        *cacheDir,
			RenderOnMain:    disp.Dispatch,
			RenderWorkerExe: exe,
		})

		ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer cancel()

		var runErr error
		done := make(chan struct{})
		go func() {
			defer close(done)
			runErr = srv.Run(ctx, mcpserver.SkillsTransport(&mcp.IOTransport{Reader: os.Stdin, Writer: stdout}))
			disp.Stop()
		}()

		disp.Run(ctx)
		<-done
		if runErr != nil && !errors.Is(runErr, context.Canceled) {
			log.Printf("swiftpreview mcp: %v", runErr)
			os.Exit(1)
		}
	})
}

func runMCPWithWindow(cacheDir string, dark, axTools bool, initialFiles []string) {
	exe, _ := os.Executable()
	ui.Main(func() {
		applyAppAppearance(dark)
		win := newLiveWindow(initialFiles, cacheDir, dark, len(initialFiles) > 0)
		if len(initialFiles) > 0 {
			_ = win.reload()
			go watchPreviewFiles(initialFiles, win.watching.Peek, win.reloadAsync)
		}

		srv := mcpserver.NewServer(mcpserver.Options{
			CacheDir: cacheDir,
			RenderOnMain: func(fn func()) {
				if err := ui.WithAnimation(ui.AnimationDefault, fn); err != nil {
					fn()
				}
			},
			OnShowPreview:   win.ShowBundle,
			AutoShowWindow:  true,
			AXTools:         axTools,
			MainThread:      ui.RunOnMain,
			RenderWorkerExe: exe,
		})

		ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer cancel()

		go func() {
			if err := srv.Run(ctx, mcpserver.SkillsTransport(&mcp.IOTransport{Reader: os.Stdin, Writer: stdout})); err != nil && !errors.Is(err, context.Canceled) {
				log.Printf("swiftpreview mcp: %v", err)
			}
			cancel()
		}()

		if err := ui.Run(ui.App{
			StandardMenus: true,
			Windows: []ui.WindowConfig{{
				ID:     "swiftpreview",
				Title:  "swiftpreview",
				Width:  960,
				Height: 640,
				Render: func() ui.Viewable { return win.view() },
			}},
		}); err != nil {
			log.Fatal(err)
		}
	})
}

func runShow(args []string) error {
	fs := flag.NewFlagSet("show", flag.ExitOnError)
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	schemeName := fs.String("scheme", "dark", "initial color scheme: dark or light")
	index := fs.Int("index", 0, "0-based index of #Preview to select")
	watch := fs.Bool("watch", true, "watch .swift files and auto-reload on save")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("show: at least one .swift file is required")
	}
	dark := true
	switch strings.ToLower(strings.TrimSpace(*schemeName)) {
	case "dark":
		dark = true
	case "light":
		dark = false
	default:
		return fmt.Errorf("show: invalid -scheme %q (must be dark or light)", *schemeName)
	}

	var retErr error
	ui.Main(func() {
		applyAppAppearance(dark)
		win := newLiveWindow(files, *cacheDir, dark, *watch)
		_ = win.reload()
		if *index > 0 {
			win.selected.Set(*index)
		}
		go watchPreviewFiles(files, win.watching.Peek, win.reloadAsync)

		retErr = ui.Run(ui.App{
			StandardMenus: true,
			Windows: []ui.WindowConfig{{
				ID:     "swiftpreview",
				Title:  "swiftpreview",
				Width:  960,
				Height: 640,
				Render: func() ui.Viewable { return win.view() },
			}},
		})
	})
	return retErr
}

func runList(args []string) error {
	fs := flag.NewFlagSet("list", flag.ExitOnError)
	asJSON := fs.Bool("json", false, "output JSON")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("list: at least one .swift file is required")
	}

	start := time.Now()
	b, err := preview.CompileAndLoad(files...)
	if err != nil {
		return err
	}
	compileMS := time.Since(start).Milliseconds()
	entries := b.Entries()

	if *asJSON {
		out := mcpserver.ListPreviewsOutput{
			CompileMS: compileMS,
			DylibPath: b.DylibPath,
			Previews:  make([]mcpserver.PreviewInfo, 0, len(entries)),
		}
		for i, e := range entries {
			out.Previews = append(out.Previews, mcpserver.PreviewInfo{
				Index:    i,
				Name:     e.Name,
				Location: e.Location(),
				FileID:   e.FileID,
				Line:     e.Line,
			})
		}
		enc := json.NewEncoder(stdout)
		enc.SetIndent("", "  ")
		return enc.Encode(out)
	}

	tw := tabwriter.NewWriter(stdout, 0, 0, 2, ' ', 0)
	fmt.Fprintln(tw, "INDEX\tNAME\tLOCATION")
	for i, e := range entries {
		fmt.Fprintf(tw, "%d\t%s\t%s\n", i, e.Name, e.Location())
	}
	return tw.Flush()
}

func runRender(args []string) error {
	fs := flag.NewFlagSet("render", flag.ExitOnError)
	showWindow := fs.Bool("window", false, "open an interactive live preview window instead of rendering PNGs")
	outDir := fs.String("out", "", "output directory for rendered PNGs (defaults to a temporary directory)")
	width := fs.Float64("width", 640, "render width in points")
	height := fs.Float64("height", 480, "render height in points")
	scale := fs.Float64("scale", 2, "display scale factor")
	schemeName := fs.String("scheme", "dark", "color scheme: dark or light")
	asJSON := fs.Bool("json", false, "output JSON")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("render: at least one .swift file is required")
	}
	if *showWindow {
		// -window opens an interactive window and runs until it is
		// closed; it writes no PNGs. Reject PNG flags rather than
		// silently ignoring them, which looks like a hang.
		var pngFlags []string
		fs.Visit(func(f *flag.Flag) {
			switch f.Name {
			case "out", "json", "width", "height", "scale":
				pngFlags = append(pngFlags, "-"+f.Name)
			}
		})
		if len(pngFlags) > 0 {
			return fmt.Errorf("render: -window opens an interactive window and writes no PNGs; drop %s or drop -window", strings.Join(pngFlags, ", "))
		}
		return runShow(append([]string{"-scheme", *schemeName}, files...))
	}
	if *width <= 0 || *height <= 0 || *scale <= 0 {
		return fmt.Errorf("render: -width, -height, and -scale must be positive")
	}

	var scheme ui.ColorScheme
	switch strings.ToLower(strings.TrimSpace(*schemeName)) {
	case "dark":
		scheme = ui.ColorSchemeDark
	case "light":
		scheme = ui.ColorSchemeLight
	default:
		return fmt.Errorf("render: invalid -scheme %q (must be dark or light)", *schemeName)
	}

	dir := *outDir
	if dir == "" {
		var err error
		dir, err = os.MkdirTemp("", "swiftpreview-render-*")
		if err != nil {
			return fmt.Errorf("render: create temp dir: %w", err)
		}
	} else if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("render: create output dir: %w", err)
	}

	var retErr error
	ui.Main(func() {
		start := time.Now()
		b, err := preview.CompileAndLoad(files...)
		if err != nil {
			retErr = err
			return
		}
		compileMS := time.Since(start).Milliseconds()

		entries := b.Entries()
		results := make([]mcpserver.RenderedPreview, 0, len(entries))
		for i, e := range entries {
			pngPath := filepath.Join(dir, fmt.Sprintf("%02d-%s.png", i, sanitizeName(e.Name)))
			rStart := time.Now()
			rErr := ui.RenderPNG(pngPath, e.View().ColorScheme(scheme), *width, *height, *scale)
			rMS := time.Since(rStart).Milliseconds()
			item := mcpserver.RenderedPreview{
				Index:    i,
				Name:     e.Name,
				Location: e.Location(),
				PNGPath:  pngPath,
				Width:    *width,
				Height:   *height,
				RenderMS: rMS,
			}
			if rErr != nil {
				item.Error = rErr.Error()
				item.PNGPath = ""
			}
			results = append(results, item)
		}

		if *asJSON {
			enc := json.NewEncoder(stdout)
			enc.SetIndent("", "  ")
			retErr = enc.Encode(mcpserver.RenderAllPreviewsOutput{
				CompileMS: compileMS,
				OutDir:    dir,
				DylibPath: b.DylibPath,
				Previews:  results,
			})
			return
		}

		tw := tabwriter.NewWriter(stdout, 0, 0, 2, ' ', 0)
		fmt.Fprintln(tw, "INDEX\tNAME\tRENDER_MS\tPNG")
		for _, r := range results {
			target := r.PNGPath
			if r.Error != "" {
				target = "ERROR: " + r.Error
			}
			fmt.Fprintf(tw, "%d\t%s\t%dms\t%s\n", r.Index, r.Name, r.RenderMS, target)
		}
		retErr = tw.Flush()
	})
	return retErr
}

func runRenderDylib(args []string) error {
	fs := flag.NewFlagSet("_render-dylib", flag.ContinueOnError)
	dylibPath := fs.String("dylib", "", "path to already-compiled preview dylib")
	index := fs.Int("index", 0, "0-based preview index")
	width := fs.Float64("width", 640, "render width in points")
	height := fs.Float64("height", 480, "render height in points")
	scale := fs.Float64("scale", 2, "display scale factor")
	schemeName := fs.String("scheme", "dark", "color scheme: dark or light")
	outPath := fs.String("out", "", "output PNG path")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if *dylibPath == "" || *outPath == "" {
		return fmt.Errorf("_render-dylib: -dylib and -out are required")
	}
	scheme := ui.ColorSchemeDark
	if strings.EqualFold(strings.TrimSpace(*schemeName), "light") {
		scheme = ui.ColorSchemeLight
	}

	var retErr error
	ui.Main(func() {
		b, err := preview.LoadDylib(*dylibPath)
		if err != nil {
			retErr = err
			return
		}
		entries := b.Entries()
		if *index < 0 || *index >= len(entries) {
			retErr = fmt.Errorf("_render-dylib: index %d out of range (0..%d)", *index, len(entries)-1)
			return
		}
		retErr = ui.RenderPNG(*outPath, entries[*index].View().ColorScheme(scheme), *width, *height, *scale)
	})
	return retErr
}

func runSkills(args []string) error {
	if len(args) == 0 {
		tw := tabwriter.NewWriter(stdout, 0, 0, 2, ' ', 0)
		fmt.Fprintln(tw, "NAME\tDESCRIPTION")
		for _, sk := range skills.Catalog() {
			fmt.Fprintf(tw, "%s\t%s\n", sk.Name, sk.Description)
		}
		return tw.Flush()
	}
	sk, ok := skills.Lookup(args[0])
	if !ok {
		return fmt.Errorf("unknown skill %q", args[0])
	}
	content, err := skills.Read(sk.Name)
	if err != nil {
		return err
	}
	fmt.Fprintln(stdout, content)
	return nil
}

func sanitizeName(name string) string {
	var b strings.Builder
	lastDash := false
	for _, r := range strings.ToLower(name) {
		isAlnum := (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9')
		if isAlnum {
			b.WriteRune(r)
			lastDash = false
		} else if !lastDash && b.Len() > 0 {
			b.WriteByte('-')
			lastDash = true
		}
	}
	s := strings.Trim(b.String(), "-")
	if s == "" {
		return "preview"
	}
	return s
}
