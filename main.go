//go:build darwin && arm64

// Command swiftpreview compiles and renders SwiftUI #Preview blocks without
// Xcode or cgo, and exposes an MCP server for rapid agentic SwiftUI iteration.
//
// Usage:
//
//	swiftpreview mcp
//	swiftpreview render [-out dir] [-width 640] [-height 480] [-scale 2] [-scheme dark] [-json] <file.swift ...>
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

	switch cmd {
	case "mcp", "-mcp", "--mcp":
		runMCP(args)
	case "render":
		if err := runRender(args); err != nil {
			log.Fatal(err)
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
  swiftpreview mcp [-cache-dir dir]
  swiftpreview render [-out dir] [-width 640] [-height 480] [-scale 2] [-scheme dark] [-json] <file.swift ...>
  swiftpreview list [-json] <file.swift ...>
  swiftpreview skills [name]
`)
}

func runMCP(args []string) {
	fs := flag.NewFlagSet("mcp", flag.ExitOnError)
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	_ = fs.Parse(args)

	ui.Main(func() {
		disp := mcpserver.NewMainDispatcher()
		srv := mcpserver.NewServer(mcpserver.Options{
			CacheDir:     *cacheDir,
			RenderOnMain: disp.Dispatch,
		})

		ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer cancel()

		var runErr error
		go func() {
			runErr = srv.Run(ctx, &mcp.StdioTransport{})
			disp.Stop()
		}()

		disp.Run(ctx)
		if runErr != nil && !errors.Is(runErr, context.Canceled) {
			log.Printf("swiftpreview mcp: %v", runErr)
			os.Exit(1)
		}
	})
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
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", "  ")
		return enc.Encode(out)
	}

	tw := tabwriter.NewWriter(os.Stdout, 0, 0, 2, ' ', 0)
	fmt.Fprintln(tw, "INDEX\tNAME\tLOCATION")
	for i, e := range entries {
		fmt.Fprintf(tw, "%d\t%s\t%s\n", i, e.Name, e.Location())
	}
	return tw.Flush()
}

func runRender(args []string) error {
	fs := flag.NewFlagSet("render", flag.ExitOnError)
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
			enc := json.NewEncoder(os.Stdout)
			enc.SetIndent("", "  ")
			retErr = enc.Encode(mcpserver.RenderAllPreviewsOutput{
				CompileMS: compileMS,
				OutDir:    dir,
				DylibPath: b.DylibPath,
				Previews:  results,
			})
			return
		}

		tw := tabwriter.NewWriter(os.Stdout, 0, 0, 2, ' ', 0)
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

func runSkills(args []string) error {
	if len(args) == 0 {
		tw := tabwriter.NewWriter(os.Stdout, 0, 0, 2, ' ', 0)
		fmt.Fprintln(tw, "NAME\tDESCRIPTION")
		for _, sk := range skills.Catalog() {
			fmt.Fprintf(tw, "%s\t%s\n", sk.Name, sk.Description)
		}
		return tw.Flush()
	}
	name := strings.TrimSpace(args[0])
	content, err := skills.Read(name)
	if err != nil {
		if dashed := strings.ReplaceAll(name, "_", "-"); dashed != name {
			if c2, err2 := skills.Read(dashed); err2 == nil {
				fmt.Println(c2)
				return nil
			}
		}
		return err
	}
	fmt.Println(content)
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
