//go:build darwin && arm64

// Command swiftpreview compiles and renders SwiftUI #Preview blocks without
// Xcode or cgo, and exposes an MCP server for rapid agentic SwiftUI iteration.
//
// Usage:
//
//	swiftpreview mcp [-window] [-ax=true] [-xcode-skills] [-cache-dir dir] [file.swift ...]
//	swiftpreview show [-watch=true] [-scheme dark] [-index 0] [-dep file.swift] [-jobs N] <file.swift ...>
//	swiftpreview gallery [-scheme dark] [-ctl-socket path]
//	swiftpreview render [-window] [-out dir] [-out-file path.png] [-index N] [-name title] [-width 640] [-height 480] [-scale 2] [-fit] [-scheme dark] [-renderer hosting] [-color-space p3] [-at 0.94s] [-frames 0.08,0.51] [-accessibility-tree] [-view-hierarchy] [-accessibility-mode] [-lint] [-inline] [-dep file.swift] [-jobs N] [-json] <file.swift ...>
//	swiftpreview test [-json] [-junit path] [-golden-dir dir] [-update] [-dep file.swift] [-jobs N] [path ...]
//	swiftpreview list [-json] [-dep file.swift] [-jobs N] <file.swift ...>
//	swiftpreview ctl [-socket path] <select|scheme|reload|screenshot|status> [arg]
//	swiftpreview hook
//	swiftpreview skills [name]
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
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

type stringSliceFlag []string

func (s *stringSliceFlag) String() string { return strings.Join(*s, ",") }

func (s *stringSliceFlag) Set(v string) error {
	if v == "" {
		return nil
	}
	*s = append(*s, v)
	return nil
}

type cliRenderedFrame struct {
	OffsetMS          int64             `json:"offset_ms"`
	PNGPath           string            `json:"png_path"`
	Width             float64           `json:"width"`
	Height            float64           `json:"height"`
	PixelWidth        int               `json:"pixel_width,omitempty"`
	PixelHeight       int               `json:"pixel_height,omitempty"`
	ColorSpace        string            `json:"color_space,omitempty"`
	AccessibilityTree string            `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string            `json:"view_hierarchy,omitempty"`
	VisualLint        *VisualLintReport `json:"visual_lint,omitempty"`
}

type cliRenderedPreview struct {
	Index             int                `json:"index"`
	Name              string             `json:"name"`
	Location          string             `json:"location"`
	PNGPath           string             `json:"png_path"`
	AppliedOverrides  []string           `json:"applied_overrides,omitempty"`
	Width             float64            `json:"width"`
	Height            float64            `json:"height"`
	PixelWidth        int                `json:"pixel_width,omitempty"`
	PixelHeight       int                `json:"pixel_height,omitempty"`
	ColorSpace        string             `json:"color_space,omitempty"`
	Renderer          string             `json:"renderer,omitempty"`
	RenderMS          int64              `json:"render_ms"`
	AccessibilityTree string             `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string             `json:"view_hierarchy,omitempty"`
	Frames            []cliRenderedFrame `json:"frames,omitempty"`
	VisualLint        *VisualLintReport  `json:"visual_lint,omitempty"`
	Error             string             `json:"error,omitempty"`
}

type cliRenderOutput struct {
	CompileMS  int64                `json:"compile_ms"`
	OutDir     string               `json:"out_dir,omitempty"`
	DylibPath  string               `json:"dylib_path"`
	Renderer   string               `json:"renderer,omitempty"`
	ColorSpace string               `json:"color_space,omitempty"`
	Previews   []cliRenderedPreview `json:"previews"`
}

type renderDylibFrameOutput struct {
	OffsetMS          int64   `json:"offset_ms"`
	PNGPath           string  `json:"png_path"`
	Width             float64 `json:"width"`
	Height            float64 `json:"height"`
	PixelWidth        int     `json:"pixel_width"`
	PixelHeight       int     `json:"pixel_height"`
	ColorSpace        string  `json:"color_space"`
	AccessibilityTree string  `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string  `json:"view_hierarchy,omitempty"`
}

type renderDylibOutput struct {
	Width             float64                  `json:"width"`
	Height            float64                  `json:"height"`
	PixelWidth        int                      `json:"pixel_width"`
	PixelHeight       int                      `json:"pixel_height"`
	ColorSpace        string                   `json:"color_space"`
	AccessibilityTree string                   `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string                   `json:"view_hierarchy,omitempty"`
	Frames            []renderDylibFrameOutput `json:"frames,omitempty"`
}

type compileListOutput struct {
	CompileMS  int64                   `json:"compile_ms"`
	DylibPath  string                  `json:"dylib_path"`
	ModuleName string                  `json:"module_name"`
	Previews   []mcpserver.PreviewInfo `json:"previews"`
}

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
	case "gallery":
		if err := runGallery(args); err != nil {
			log.Fatal(err)
		}
	case "render":
		if err := runRender(args); err != nil {
			log.Fatal(err)
		}
	case "test":
		if err := runTest(args); err != nil {
			log.Fatal(err)
		}
	case "_worker":
		if err := runWorker(args); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	case "_render-dylib":
		if err := runRenderDylib(args); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	case "_compile-list":
		if err := runCompileList(args); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	case "list":
		if err := runList(args); err != nil {
			log.Fatal(err)
		}
	case "ctl":
		if err := runCtl(args); err != nil {
			log.Fatal(err)
		}
	case "hook":
		if err := runHook(args); err != nil {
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
  swiftpreview mcp [-window] [-ax=true] [-xcode-skills] [-cache-dir dir] [-ctl-socket path] [file.swift ...]
  swiftpreview show [-watch=true] [-scheme dark] [-index 0] [-dep file.swift] [-jobs N] [-ctl-socket path] <file.swift ...>
  swiftpreview gallery [-scheme dark] [-ctl-socket path]
  swiftpreview render [-window] [-out dir] [-out-file path.png] [-index N] [-name title] [-width 640] [-height 480] [-scale 2] [-fit] [-scheme dark] [-renderer hosting] [-color-space p3] [-at dur] [-frames csv] [-accessibility-tree] [-view-hierarchy] [-accessibility-mode] [-lint] [-inline] [-dep file.swift] [-jobs N] [-json] <file.swift ...>
  swiftpreview test [-json] [-junit path] [-golden-dir dir] [-update] [-dep file.swift] [-jobs N] [path ...]
  swiftpreview list [-json] [-dep file.swift] [-jobs N] <file.swift ...>
  swiftpreview ctl [-socket path] <select|scheme|reload|screenshot|status|tiles|tile-upsert|tile-remove|cursor|cursors|annotations|clear-annotations> [arg]
  swiftpreview hook
  swiftpreview skills [name]
`)
}

func runMCP(args []string) {
	fs := flag.NewFlagSet("mcp", flag.ExitOnError)
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	showWindow := fs.Bool("window", false, "open a live interactive macOS preview window synced with MCP calls")
	schemeName := fs.String("scheme", "dark", "initial window color scheme: dark or light")
	axTools := fs.Bool("ax", true, "with -window, register ax_* accessibility tools (click, hover, drag, tree, OCR, screenshot) for the live window")
	xcodeSkills := fs.Bool("xcode-skills", false, "lazily discover exported Xcode 27.3 skills via xcrun mcpbridge alongside built-in skills")
	ctlSocket := fs.String("ctl-socket", "", "with -window, Unix socket path for swiftpreview ctl IPC")
	_ = fs.Parse(args)

	if *showWindow {
		runMCPWithWindow(*cacheDir, *ctlSocket, strings.ToLower(strings.TrimSpace(*schemeName)) != "light", *axTools, *xcodeSkills, fs.Args())
		return
	}

	exe, _ := os.Executable()
	ui.Main(func() {
		preventAppNap("swiftpreview mcp renders previews")
		disp := mcpserver.NewMainDispatcher()
		srv := mcpserver.NewServer(mcpserver.Options{
			CacheDir:        *cacheDir,
			RenderOnMain:    disp.Dispatch,
			RenderWorkerExe: exe,
			XcodeSkills:     *xcodeSkills,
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

func runMCPWithWindow(cacheDir, ctlSocket string, dark, axTools, xcodeSkills bool, initialFiles []string) {
	exe, _ := os.Executable()
	ui.Main(func() {
		preventAppNap("swiftpreview mcp live window")
		applyAppAppearance(dark)
		win := newLiveWindow(initialFiles, cacheDir, dark, len(initialFiles) > 0)
		var ctlSrv *ctlServer
		if s, err := startCtlServer(ctlSocket, ctlSocket == "", win); err != nil {
			log.Printf("swiftpreview ctl server: %v", err)
		} else {
			ctlSrv = s
			defer ctlSrv.Close()
		}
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
			XcodeSkills:     xcodeSkills,
		})

		ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer cancel()

		go func() {
			if err := srv.Run(ctx, mcpserver.SkillsTransport(&mcp.IOTransport{Reader: os.Stdin, Writer: stdout})); err != nil && !errors.Is(err, context.Canceled) {
				log.Printf("swiftpreview mcp: %v", err)
			}
			cancel()
			if ctlSrv != nil {
				_ = ctlSrv.Close()
			}
			os.Exit(0)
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
	jobs := fs.Int("jobs", 0, "max swift-frontend parallel jobs (0 = default)")
	ctlSocket := fs.String("ctl-socket", "", "Unix socket path for swiftpreview ctl IPC")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file compiled and cached separately (repeatable)")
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

	watchPaths := append(append([]string(nil), files...), depFiles...)

	var retErr error
	ui.Main(func() {
		preventAppNap("swiftpreview show live window")
		applyAppAppearance(dark)
		win := newLiveWindow(files, *cacheDir, dark, *watch)
		win.depFiles = depFiles
		win.jobs = *jobs
		if ctlSrv, err := startCtlServer(*ctlSocket, *ctlSocket == "", win); err != nil {
			log.Printf("swiftpreview ctl server: %v", err)
		} else {
			defer ctlSrv.Close()
		}
		_ = win.reload()
		if *index > 0 {
			win.selected.Set(*index)
		}
		go watchPreviewFiles(watchPaths, win.watching.Peek, win.reloadAsync)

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
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	jobs := fs.Int("jobs", 0, "max swift-frontend parallel jobs (0 = default)")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file compiled and cached separately (repeatable)")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("list: at least one .swift file is required")
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir: *cacheDir,
		DepFiles: depFiles,
		Jobs:     *jobs,
	}, files...)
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
	outFile := fs.String("out-file", "", "output PNG file path for single-preview rendering")
	index := fs.Int("index", -1, "0-based index of #Preview to render (default -1 renders all)")
	name := fs.String("name", "", "optional #Preview display name to render")
	width := fs.Float64("width", 640, "render width in points")
	height := fs.Float64("height", 480, "render height in points")
	scale := fs.Float64("scale", 2, "display scale factor")
	fit := fs.Bool("fit", false, "size each preview to its intrinsic fittingSize")
	schemeName := fs.String("scheme", "dark", "color scheme: dark or light")
	rendererName := fs.String("renderer", "hosting", "offscreen renderer: hosting or imagerenderer")
	colorSpaceName := fs.String("color-space", "p3", "output PNG color space: p3 or srgb")
	atStr := fs.String("at", "", "runloop pump duration before capture (e.g. 0.94s, 940ms, or 0.94)")
	framesStr := fs.String("frames", "", "comma-separated animation timestamps to capture in one window (e.g. 0.08,0.51,0.94)")
	accessibilityTree := fs.Bool("accessibility-tree", false, "include live offscreen NSAccessibility tree in -json output")
	viewHierarchy := fs.Bool("view-hierarchy", false, "include live offscreen NSView subview hierarchy in -json output")
	accessibilityMode := fs.Bool("accessibility-mode", false, "enable accessibility mode (high-contrast appearance) and capture accessibility tree")
	lintFlag := fs.Bool("lint", false, "run visual-lint checks on rendered PNGs (default true in -json mode)")
	inlineFlag := fs.Bool("inline", false, "display rendered PNGs inline in iTerm2 or Kitty terminals")
	autoSPM := fs.Bool("auto-spm", true, "auto-discover SwiftPM package context")
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	jobs := fs.Int("jobs", 0, "max swift-frontend parallel jobs (0 = default)")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file compiled and cached separately (repeatable)")
	asJSON := fs.Bool("json", false, "output JSON")
	galleryTile := fs.String("gallery-tile", "", "publish each rendered preview to the running gallery as a live tile with this ID (suffixed -<index> when several previews render)")
	agentID := fs.String("agent-id", "", "agent identity shown on gallery tiles published with -gallery-tile")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("render: at least one .swift file is required")
	}

	var explicitWidth, explicitHeight, explicitLint, explicitScheme, explicitScale, explicitColorSpace bool
	var pngFlags []string
	fs.Visit(func(f *flag.Flag) {
		switch f.Name {
		case "width":
			explicitWidth = true
			pngFlags = append(pngFlags, "-width")
		case "height":
			explicitHeight = true
			pngFlags = append(pngFlags, "-height")
		case "lint":
			explicitLint = true
			pngFlags = append(pngFlags, "-lint")
		case "scheme":
			explicitScheme = true
		case "scale":
			explicitScale = true
			pngFlags = append(pngFlags, "-scale")
		case "color-space":
			explicitColorSpace = true
			pngFlags = append(pngFlags, "-color-space")
		case "out", "out-file", "json", "fit", "at", "frames", "renderer", "accessibility-tree", "view-hierarchy", "accessibility-mode", "inline":
			pngFlags = append(pngFlags, "-"+f.Name)
		}
	})

	if *showWindow {
		// -window opens an interactive window and runs until it is
		// closed; it writes no PNGs. Reject PNG flags rather than
		// silently ignoring them, which looks like a hang.
		if len(pngFlags) > 0 {
			return fmt.Errorf("render: -window opens an interactive window and writes no PNGs; drop %s or drop -window", strings.Join(pngFlags, ", "))
		}
		showArgs := []string{"-scheme", *schemeName}
		if *cacheDir != "" {
			showArgs = append(showArgs, "-cache-dir", *cacheDir)
		}
		if *jobs > 0 {
			showArgs = append(showArgs, "-jobs", strconv.Itoa(*jobs))
		}
		if *index >= 0 {
			showArgs = append(showArgs, "-index", strconv.Itoa(*index))
		}
		for _, dep := range depFiles {
			showArgs = append(showArgs, "-dep", dep)
		}
		return runShow(append(showArgs, files...))
	}

	if *index >= 0 && *name != "" {
		return fmt.Errorf("render: specify at most one of -index or -name")
	}
	if *scale <= 0 {
		return fmt.Errorf("render: -scale must be positive")
	}
	if !*fit && (*width <= 0 || *height <= 0) {
		return fmt.Errorf("render: -width, -height, and -scale must be positive")
	}
	if *fit && ((explicitWidth && *width <= 0) || (explicitHeight && *height <= 0)) {
		return fmt.Errorf("render: explicit -width and -height must be positive")
	}

	renderer := strings.ToLower(strings.TrimSpace(*rendererName))
	switch renderer {
	case "hosting", "imagerenderer":
	default:
		return fmt.Errorf("render: invalid -renderer %q (must be hosting or imagerenderer)", *rendererName)
	}

	colorSpace, err := normalizeColorSpace(*colorSpaceName)
	if err != nil {
		return fmt.Errorf("render: %w", err)
	}

	var waitDur time.Duration
	if strings.TrimSpace(*atStr) != "" {
		d, err := parseDurationArg(*atStr)
		if err != nil {
			return fmt.Errorf("render: invalid -at %q: %w", *atStr, err)
		}
		waitDur = d
	}

	var frameOffsets []time.Duration
	if strings.TrimSpace(*framesStr) != "" {
		if renderer != "hosting" {
			return fmt.Errorf("render: -frames requires -renderer hosting")
		}
		offsets, err := parseFrameOffsets(*framesStr)
		if err != nil {
			return fmt.Errorf("render: invalid -frames %q: %w", *framesStr, err)
		}
		frameOffsets = offsets
	}

	var scheme ui.ColorScheme
	var dark bool
	switch strings.ToLower(strings.TrimSpace(*schemeName)) {
	case "dark":
		scheme = ui.ColorSchemeDark
		dark = true
	case "light":
		scheme = ui.ColorSchemeLight
		dark = false
	default:
		return fmt.Errorf("render: invalid -scheme %q (must be dark or light)", *schemeName)
	}

	runLint := *lintFlag || (*asJSON && !explicitLint)

	renderW := *width
	renderH := *height
	if *fit {
		if !explicitWidth {
			renderW = 0
		}
		if !explicitHeight {
			renderH = 0
		}
	}

	dir := *outDir
	if *outFile == "" {
		if dir == "" {
			var err error
			dir, err = os.MkdirTemp("", "swiftpreview-render-*")
			if err != nil {
				return fmt.Errorf("render: create temp dir: %w", err)
			}
		} else if err := os.MkdirAll(dir, 0o755); err != nil {
			return fmt.Errorf("render: create output dir: %w", err)
		}
	} else {
		if err := os.MkdirAll(filepath.Dir(*outFile), 0o755); err != nil {
			return fmt.Errorf("render: create output file dir: %w", err)
		}
		if dir == "" {
			dir = filepath.Dir(*outFile)
		}
	}

	overrides := renderOverrides{
		Width:             *width,
		Height:            *height,
		ExplicitSize:      explicitWidth || explicitHeight,
		Fit:               *fit,
		Scale:             *scale,
		ExplicitScale:     explicitScale,
		AccessibilityMode: *accessibilityMode,
	}
	if explicitScheme {
		overrides.ColorScheme = *schemeName
	}
	if explicitColorSpace {
		overrides.ColorSpace = colorSpace
	}
	appliedOverrides := overrides.appliedOverrides()

	var retErr error
	ui.Main(func() {
		start := time.Now()
		b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
			CacheDir: *cacheDir,
			DepFiles: depFiles,
			AutoSPM:  *autoSPM,
			Jobs:     *jobs,
		}, files...)
		if err != nil {
			retErr = formatCompileError(err)
			return
		}
		compileMS := time.Since(start).Milliseconds()

		entries := b.Entries()
		if len(entries) == 0 {
			retErr = fmt.Errorf("render: no #Preview blocks found")
			return
		}

		type selectedEntry struct {
			index int
			entry *preview.Entry
		}
		var targets []selectedEntry
		switch {
		case *name != "":
			idx := findPreviewByName(entries, *name)
			if idx < 0 {
				retErr = fmt.Errorf("render: preview %q not found", *name)
				return
			}
			targets = append(targets, selectedEntry{index: idx, entry: entries[idx]})
		case *index >= 0:
			if *index >= len(entries) {
				retErr = fmt.Errorf("render: -index %d out of range (0..%d)", *index, len(entries)-1)
				return
			}
			targets = append(targets, selectedEntry{index: *index, entry: entries[*index]})
		case *outFile != "":
			targets = append(targets, selectedEntry{index: 0, entry: entries[0]})
		default:
			for i, e := range entries {
				targets = append(targets, selectedEntry{index: i, entry: e})
			}
		}

		results := make([]cliRenderedPreview, 0, len(targets))
		for _, t := range targets {
			e := t.entry
			view := e.View().ColorScheme(scheme)
			rStart := time.Now()

			if len(frameOffsets) > 0 {
				framePaths := make([]string, len(frameOffsets))
				for fi := range frameOffsets {
					framePaths[fi] = frameOutputPath(*outFile, dir, t.index, e.Name, fi)
				}
				fRes, fErr := ui.RenderHostingFrames(view, ui.RenderOptions{
					Width:                    renderW,
					Height:                   renderH,
					Scale:                    *scale,
					Fit:                      *fit,
					ColorSpace:               colorSpace,
					Wait:                     waitDur,
					Dark:                     dark,
					IncludeAccessibilityTree: *accessibilityTree,
					IncludeViewHierarchy:     *viewHierarchy,
					AccessibilityMode:        *accessibilityMode,
				}, frameOffsets, framePaths)
				rMS := time.Since(rStart).Milliseconds()
				item := cliRenderedPreview{
					Index:      t.index,
					Name:       e.Name,
					Location:   e.Location(),
					Renderer:   renderer,
					ColorSpace: colorSpace,
					RenderMS:   rMS,
				}
				if fErr != nil {
					item.Error = fErr.Error()
				} else {
					item.Frames = make([]cliRenderedFrame, 0, len(fRes))
					for fi, fr := range fRes {
						cf := cliRenderedFrame{
							OffsetMS:          frameOffsets[fi].Milliseconds(),
							PNGPath:           framePaths[fi],
							Width:             fr.Width,
							Height:            fr.Height,
							PixelWidth:        fr.PixelWidth,
							PixelHeight:       fr.PixelHeight,
							ColorSpace:        fr.ColorSpace,
							AccessibilityTree: fr.AccessibilityTree,
							ViewHierarchy:     fr.ViewHierarchy,
						}
						if runLint {
							if rep, lErr := LintPNG(framePaths[fi]); lErr == nil {
								cf.VisualLint = &rep
							}
						}
						item.Frames = append(item.Frames, cf)
					}
					if len(item.Frames) > 0 {
						first := item.Frames[0]
						item.PNGPath = first.PNGPath
						item.Width = first.Width
						item.Height = first.Height
						item.PixelWidth = first.PixelWidth
						item.PixelHeight = first.PixelHeight
						item.ColorSpace = first.ColorSpace
						item.AccessibilityTree = first.AccessibilityTree
						item.ViewHierarchy = first.ViewHierarchy
						item.VisualLint = first.VisualLint
					}
				}
				results = append(results, item)
				continue
			}

			pngPath := *outFile
			if pngPath == "" {
				pngPath = filepath.Join(dir, overrideTaggedFilename(t.index, e.Name, overrides, ".png"))
			}

			var res ui.RenderResult
			var rErr error
			if renderer == "hosting" {
				res, rErr = ui.RenderHostingPNG(pngPath, view, ui.RenderOptions{
					Width:                    renderW,
					Height:                   renderH,
					Scale:                    *scale,
					Fit:                      *fit,
					ColorSpace:               colorSpace,
					Wait:                     waitDur,
					Dark:                     dark,
					IncludeAccessibilityTree: *accessibilityTree,
					IncludeViewHierarchy:     *viewHierarchy,
					AccessibilityMode:        *accessibilityMode,
				})
			} else {
				rErr = ui.RenderPNG(pngPath, view, *width, *height, *scale)
				res = ui.RenderResult{
					Width:       *width,
					Height:      *height,
					PixelWidth:  int(*width * *scale),
					PixelHeight: int(*height * *scale),
					ColorSpace:  "srgb",
				}
			}
			rMS := time.Since(rStart).Milliseconds()
			item := cliRenderedPreview{
				Index:             t.index,
				Name:              e.Name,
				Location:          e.Location(),
				PNGPath:           pngPath,
				AppliedOverrides:  appliedOverrides,
				Width:             res.Width,
				Height:            res.Height,
				PixelWidth:        res.PixelWidth,
				PixelHeight:       res.PixelHeight,
				ColorSpace:        res.ColorSpace,
				Renderer:          renderer,
				RenderMS:          rMS,
				AccessibilityTree: res.AccessibilityTree,
				ViewHierarchy:     res.ViewHierarchy,
			}
			if rErr != nil {
				item.Error = rErr.Error()
				item.PNGPath = ""
			} else if runLint {
				if rep, lErr := LintPNG(pngPath); lErr == nil {
					item.VisualLint = &rep
				}
			}
			results = append(results, item)
		}

		if *galleryTile != "" {
			if err := publishGalleryTiles(*galleryTile, *agentID, files, b.DylibPath, compileMS, results); err != nil {
				defer func() {
					if retErr == nil {
						retErr = err
					}
				}()
			}
		}

		if *asJSON {
			enc := json.NewEncoder(stdout)
			enc.SetIndent("", "  ")
			retErr = enc.Encode(cliRenderOutput{
				CompileMS:  compileMS,
				OutDir:     dir,
				DylibPath:  b.DylibPath,
				Renderer:   renderer,
				ColorSpace: colorSpace,
				Previews:   results,
			})
			return
		}

		tw := tabwriter.NewWriter(stdout, 0, 0, 2, ' ', 0)
		fmt.Fprintln(tw, "INDEX\tNAME\tRENDER_MS\tPNG")
		for _, r := range results {
			target := r.PNGPath
			if r.Error != "" {
				target = "ERROR: " + r.Error
			} else if len(r.Frames) > 1 {
				target = fmt.Sprintf("%s (+%d frames)", r.PNGPath, len(r.Frames)-1)
			}
			fmt.Fprintf(tw, "%d\t%s\t%dms\t%s\n", r.Index, r.Name, r.RenderMS, target)
			if r.VisualLint != nil && len(r.VisualLint.Warnings) > 0 {
				for _, w := range r.VisualLint.Warnings {
					fmt.Fprintf(os.Stderr, "visual-lint [%d %s]: %s\n", r.Index, r.Name, w)
				}
			}
		}
		retErr = tw.Flush()
		if retErr == nil && *inlineFlag {
			for _, r := range results {
				if r.Error != "" || r.PNGPath == "" {
					continue
				}
				if err := writeInlineImage(stdout, r.PNGPath); err != nil {
					fmt.Fprintf(os.Stderr, "inline [%d %s]: %v\n", r.Index, r.Name, err)
				}
			}
		}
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
	rendererName := fs.String("renderer", "hosting", "offscreen renderer: hosting or imagerenderer")
	fit := fs.Bool("fit", false, "size preview to its intrinsic fittingSize")
	colorSpaceName := fs.String("color-space", "p3", "output PNG color space: p3 or srgb")
	wait := fs.Duration("wait", 60*time.Millisecond, "runloop pump duration before capture")
	framesStr := fs.String("frames", "", "comma-separated animation timestamps to capture in one window (e.g. 0.08s,0.51s)")
	accessibilityTree := fs.Bool("accessibility-tree", false, "include live offscreen NSAccessibility tree in -json output")
	viewHierarchy := fs.Bool("view-hierarchy", false, "include live offscreen NSView subview hierarchy in -json output")
	accessibilityMode := fs.Bool("accessibility-mode", false, "enable accessibility mode (high-contrast appearance) and capture accessibility tree")
	asJSON := fs.Bool("json", false, "output render result metadata as JSON")
	if err := fs.Parse(args); err != nil {
		return err
	}
	if *dylibPath == "" || *outPath == "" {
		return fmt.Errorf("_render-dylib: -dylib and -out are required")
	}

	var explicitWidth, explicitHeight bool
	fs.Visit(func(f *flag.Flag) {
		switch f.Name {
		case "width":
			explicitWidth = true
		case "height":
			explicitHeight = true
		}
	})

	renderer := strings.ToLower(strings.TrimSpace(*rendererName))
	switch renderer {
	case "hosting", "imagerenderer":
	default:
		return fmt.Errorf("_render-dylib: invalid -renderer %q (must be hosting or imagerenderer)", *rendererName)
	}

	colorSpace, err := normalizeColorSpace(*colorSpaceName)
	if err != nil {
		return fmt.Errorf("_render-dylib: %w", err)
	}

	var frameOffsets []time.Duration
	if strings.TrimSpace(*framesStr) != "" {
		if renderer != "hosting" {
			return fmt.Errorf("_render-dylib: -frames requires -renderer hosting")
		}
		offsets, err := parseFrameOffsets(*framesStr)
		if err != nil {
			return fmt.Errorf("_render-dylib: invalid -frames %q: %w", *framesStr, err)
		}
		frameOffsets = offsets
	}

	scheme := ui.ColorSchemeDark
	dark := true
	if strings.EqualFold(strings.TrimSpace(*schemeName), "light") {
		scheme = ui.ColorSchemeLight
		dark = false
	}

	renderW := *width
	renderH := *height
	if *fit {
		if !explicitWidth {
			renderW = 0
		}
		if !explicitHeight {
			renderH = 0
		}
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

		view := entries[*index].View().ColorScheme(scheme)
		renderOpts := ui.RenderOptions{
			Width:                    renderW,
			Height:                   renderH,
			Scale:                    *scale,
			Fit:                      *fit,
			ColorSpace:               colorSpace,
			Wait:                     *wait,
			Dark:                     dark,
			IncludeAccessibilityTree: *accessibilityTree,
			IncludeViewHierarchy:     *viewHierarchy,
			AccessibilityMode:        *accessibilityMode,
		}

		if len(frameOffsets) > 0 {
			framePaths := make([]string, len(frameOffsets))
			for fi := range frameOffsets {
				framePaths[fi] = frameOutputPath(*outPath, filepath.Dir(*outPath), *index, "", fi)
			}
			fRes, fErr := ui.RenderHostingFrames(view, renderOpts, frameOffsets, framePaths)
			if fErr != nil {
				retErr = fErr
				return
			}
			if *asJSON {
				out := renderDylibOutput{
					Frames: make([]renderDylibFrameOutput, 0, len(fRes)),
				}
				for fi, fr := range fRes {
					out.Frames = append(out.Frames, renderDylibFrameOutput{
						OffsetMS:          frameOffsets[fi].Milliseconds(),
						PNGPath:           framePaths[fi],
						Width:             fr.Width,
						Height:            fr.Height,
						PixelWidth:        fr.PixelWidth,
						PixelHeight:       fr.PixelHeight,
						ColorSpace:        fr.ColorSpace,
						AccessibilityTree: fr.AccessibilityTree,
						ViewHierarchy:     fr.ViewHierarchy,
					})
				}
				if len(out.Frames) > 0 {
					first := out.Frames[0]
					out.Width = first.Width
					out.Height = first.Height
					out.PixelWidth = first.PixelWidth
					out.PixelHeight = first.PixelHeight
					out.ColorSpace = first.ColorSpace
					out.AccessibilityTree = first.AccessibilityTree
					out.ViewHierarchy = first.ViewHierarchy
				}
				retErr = json.NewEncoder(stdout).Encode(out)
			}
			return
		}

		var res ui.RenderResult
		if renderer == "hosting" {
			res, retErr = ui.RenderHostingPNG(*outPath, view, renderOpts)
		} else {
			retErr = ui.RenderPNG(*outPath, view, *width, *height, *scale)
			res = ui.RenderResult{
				Width:       *width,
				Height:      *height,
				PixelWidth:  int(*width * *scale),
				PixelHeight: int(*height * *scale),
				ColorSpace:  "srgb",
			}
		}
		if retErr != nil {
			return
		}
		if *asJSON {
			retErr = json.NewEncoder(stdout).Encode(renderDylibOutput{
				Width:             res.Width,
				Height:            res.Height,
				PixelWidth:        res.PixelWidth,
				PixelHeight:       res.PixelHeight,
				ColorSpace:        res.ColorSpace,
				AccessibilityTree: res.AccessibilityTree,
				ViewHierarchy:     res.ViewHierarchy,
			})
		}
	})
	return retErr
}

func runCompileList(args []string) error {
	fs := flag.NewFlagSet("_compile-list", flag.ContinueOnError)
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	moduleName := fs.String("module-name", "", "Swift module name override")
	salt := fs.String("salt", "", "cache salt for distinct dylib path")
	jobs := fs.Int("jobs", 0, "max swift-frontend parallel jobs")
	autoSPM := fs.Bool("auto-spm", true, "auto-discover SwiftPM package context")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file compiled and cached separately (repeatable)")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("_compile-list: at least one .swift file is required")
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir:   *cacheDir,
		ModuleName: *moduleName,
		Salt:       *salt,
		Jobs:       *jobs,
		DepFiles:   depFiles,
		AutoSPM:    *autoSPM,
	}, files...)
	if err != nil {
		return formatCompileError(err)
	}
	compileMS := time.Since(start).Milliseconds()

	entries := b.Entries()
	out := compileListOutput{
		CompileMS:  compileMS,
		DylibPath:  b.DylibPath,
		ModuleName: b.ModuleName,
		Previews:   make([]mcpserver.PreviewInfo, 0, len(entries)),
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
	return json.NewEncoder(stdout).Encode(out)
}

func runCtl(args []string) error {
	fs := flag.NewFlagSet("ctl", flag.ExitOnError)
	socketPath := fs.String("socket", "", "Unix socket path of running swiftpreview window (defaults to latest)")
	if err := fs.Parse(args); err != nil {
		return err
	}
	rest := fs.Args()
	if len(rest) == 0 {
		return fmt.Errorf("ctl: command required (select, scheme, reload, screenshot, status, tiles, tile-upsert, tile-remove, cursor, cursors, annotations, clear-annotations)")
	}
	cmd := strings.ToLower(strings.TrimSpace(rest[0]))
	arg := strings.TrimSpace(strings.Join(rest[1:], " "))

	var resp ctlResponse
	var err error
	switch cmd {
	case "status", "reload":
		if arg != "" {
			return fmt.Errorf("ctl %s: unexpected argument %q", cmd, arg)
		}
		resp, err = sendCtlRequest(*socketPath, ctlRequest{Command: cmd})
	case "select", "scheme", "screenshot":
		if arg == "" {
			return fmt.Errorf("ctl %s: argument required", cmd)
		}
		resp, err = sendCtlRequest(*socketPath, ctlRequest{Command: cmd, Arg: arg})
	case "tiles":
		resp, err = ctlTiles(*socketPath)
	case "tile-upsert", "tile_upsert":
		if arg == "" {
			return fmt.Errorf("ctl %s: JSON GalleryTile argument required", cmd)
		}
		var tile GalleryTile
		if err := json.Unmarshal([]byte(arg), &tile); err != nil {
			return fmt.Errorf("ctl %s: decode tile JSON: %w", cmd, err)
		}
		resp, err = ctlTileUpsert(*socketPath, tile)
	case "tile-remove", "tile_remove":
		if arg == "" {
			return fmt.Errorf("ctl %s: tile_id required", cmd)
		}
		resp, err = ctlTileRemove(*socketPath, arg)
	case "cursor", "cursor_update":
		c, pErr := parseCtlCursorArgs(rest[1:])
		if pErr != nil {
			return pErr
		}
		resp, err = ctlCursorUpdate(*socketPath, c)
	case "cursors":
		resp, err = ctlCursors(*socketPath)
	case "annotations":
		resp, err = ctlAnnotations(*socketPath)
	case "clear-annotations", "clear_annotations":
		resp, err = ctlClearAnnotations(*socketPath)
	default:
		return fmt.Errorf("ctl: unknown command %q (valid: select, scheme, reload, screenshot, status, tiles, tile-upsert, tile-remove, cursor, cursors, annotations, clear-annotations)", rest[0])
	}
	if err != nil {
		return err
	}
	enc := json.NewEncoder(stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(resp); err != nil {
		return err
	}
	if !resp.OK {
		return fmt.Errorf("ctl %s: %s", cmd, resp.Error)
	}
	return nil
}

func runHook(args []string) error {
	fs := flag.NewFlagSet("hook", flag.ContinueOnError)
	if err := fs.Parse(args); err != nil {
		return err
	}
	if fs.NArg() > 0 {
		return fmt.Errorf("hook: unexpected arguments %v", fs.Args())
	}
	_, err := io.WriteString(stdout, claudeSwiftPreviewGuardHook)
	return err
}

const claudeSwiftPreviewGuardHook = `#!/usr/bin/env bash
# Claude Code PreToolUse hook that nudges raw swiftc / swift-frontend preview
# shell commands toward swiftpreview's MCP tools (edit_and_render,
# render_preview, render_all_previews, run_code_snippet).
#
# Install:
#   swiftpreview hook > ~/.claude/hooks/swiftpreview-guard.sh
#   chmod +x ~/.claude/hooks/swiftpreview-guard.sh
#
# Add to ~/.claude/settings.json under hooks.PreToolUse:
#   {
#     "matcher": "Bash",
#     "hooks": [{ "type": "command", "command": "~/.claude/hooks/swiftpreview-guard.sh" }]
#   }

set -euo pipefail

payload="${CLAUDE_TOOL_INPUT:-}"
if [ -z "$payload" ] && [ ! -t 0 ]; then
  payload="$(cat)"
fi
[ -z "$payload" ] && exit 0

if command -v jq >/dev/null 2>&1; then
  cmd="$(printf '%s' "$payload" | jq -r '.tool_input.command // .command // empty' 2>/dev/null || true)"
else
  cmd="$payload"
fi
[ -z "$cmd" ] && exit 0

# Allow explicit swiftpreview invocations.
case "$cmd" in
  *swiftpreview*)
    exit 0
    ;;
esac

# Detect manual swiftc / swift-frontend invocations targeting SwiftUI previews.
if printf '%s' "$cmd" | grep -Eq '(^|[[:space:]|;&])(xcrun[[:space:]]+)?(swiftc|swift-frontend)[[:space:]]'; then
  if printf '%s' "$cmd" | grep -Eiq '(#Preview|Preview|SwiftUI|-emit-library|-parse-as-library|\.swift\b)'; then
    cat >&2 <<'EOF'
swiftpreview-guard: avoid compiling SwiftUI #Preview files directly with swiftc in Bash.
Use the swiftpreview MCP tools instead:
  - edit_and_render   (atomic edit + incremental compile + inline PNG + visual_lint)
  - render_preview    (render one #Preview, with optional frames / accessibility_tree / view_hierarchy)
  - render_all_previews (snapshot every #Preview in a file set)
  - run_code_snippet  (compile and run quick standalone Swift snippets without Xcode)
EOF
    exit 2
  fi
fi

exit 0
`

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

func normalizeColorSpace(s string) (string, error) {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "", "p3", "display-p3", "displayp3":
		return "p3", nil
	case "srgb":
		return "srgb", nil
	default:
		return "", fmt.Errorf("invalid -color-space %q (must be p3 or srgb)", s)
	}
}

func parseDurationArg(s string) (time.Duration, error) {
	s = strings.TrimSpace(s)
	if s == "" {
		return 0, fmt.Errorf("empty duration")
	}
	if d, err := time.ParseDuration(s); err == nil {
		if d < 0 {
			return 0, fmt.Errorf("duration must be non-negative")
		}
		return d, nil
	}
	secs, err := strconv.ParseFloat(s, 64)
	if err != nil {
		return 0, fmt.Errorf("parse duration %q: %w", s, err)
	}
	if secs < 0 {
		return 0, fmt.Errorf("duration must be non-negative")
	}
	return time.Duration(secs * float64(time.Second)), nil
}

func parseFrameOffsets(csv string) ([]time.Duration, error) {
	parts := strings.Split(csv, ",")
	offsets := make([]time.Duration, 0, len(parts))
	for _, p := range parts {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		d, err := parseDurationArg(p)
		if err != nil {
			return nil, err
		}
		offsets = append(offsets, d)
	}
	if len(offsets) == 0 {
		return nil, fmt.Errorf("at least one frame offset is required")
	}
	return offsets, nil
}

func frameOutputPath(outFile, dir string, previewIndex int, previewName string, frameIndex int) string {
	if outFile != "" {
		ext := filepath.Ext(outFile)
		if ext == "" {
			ext = ".png"
		}
		base := strings.TrimSuffix(outFile, ext)
		return fmt.Sprintf("%s-f%02d%s", base, frameIndex, ext)
	}
	return filepath.Join(dir, fmt.Sprintf("%02d-%s-f%02d.png", previewIndex, sanitizeName(previewName), frameIndex))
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

// publishGalleryTiles upserts one live gallery tile per rendered preview,
// carrying the compiled dylib so the gallery can mount it interactively.
// The tile ID is id for a single preview and id-<index> for several.
func publishGalleryTiles(id, agentID string, files []string, dylib string, compileMS int64, results []cliRenderedPreview) error {
	results = previewsIn(files, results)
	file := files[0]
	var errs []error
	for _, r := range results {
		tileID := id
		if len(results) > 1 {
			tileID = fmt.Sprintf("%s-%d", id, r.Index)
		}
		tile := GalleryTile{
			TileID:       tileID,
			AgentID:      agentID,
			Component:    r.Name,
			File:         file,
			PNGPath:      r.PNGPath,
			DylibPath:    dylib,
			PreviewIndex: r.Index,
			PreviewName:  r.Name,
			CompileMS:    compileMS,
			RenderMS:     r.RenderMS,
			ErrorSummary: r.Error,
		}
		if r.Error != "" {
			tile.DylibPath = ""
		}
		resp, err := ctlTileUpsert("", tile)
		if err == nil && !resp.OK {
			err = errors.New(resp.Error)
		}
		if err != nil {
			errs = append(errs, fmt.Errorf("render: publish gallery tile %s: %w", tileID, err))
		}
	}
	return errors.Join(errs...)
}

// previewsIn returns the results declared in files, dropping previews that
// -dep files declare: a dependency's previews are not the tiles being
// published. Results without a location are kept.
func previewsIn(files []string, results []cliRenderedPreview) []cliRenderedPreview {
	names := make(map[string]bool)
	for _, f := range files {
		names[filepath.Base(f)] = true
	}
	var out []cliRenderedPreview
	for _, r := range results {
		file, _, _ := strings.Cut(r.Location, ":")
		if r.Location == "" || names[filepath.Base(file)] {
			out = append(out, r)
		}
	}
	return out
}
