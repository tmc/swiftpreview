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
	RequestedOffsetMS int64             `json:"requested_offset_ms,omitempty"`
	ActualOffsetMS    int64             `json:"actual_offset_ms,omitempty"`
	Settled           bool              `json:"settled,omitempty"`
	PNGPath           string            `json:"png_path"`
	Width             float64           `json:"width"`
	Height            float64           `json:"height"`
	FittingWidth      float64           `json:"fitting_width,omitempty"`
	FittingHeight     float64           `json:"fitting_height,omitempty"`
	PixelWidth        int               `json:"pixel_width,omitempty"`
	PixelHeight       int               `json:"pixel_height,omitempty"`
	ColorSpace        string            `json:"color_space,omitempty"`
	AccessibilityTree string            `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string            `json:"view_hierarchy,omitempty"`
	VisualLint        *VisualLintReport `json:"visual_lint,omitempty"`
}

type cliRenderedPreview struct {
	Index             int                `json:"index"`
	BundleIndex       int                `json:"-"`
	Name              string             `json:"name"`
	Location          string             `json:"location"`
	PNGPath           string             `json:"png_path"`
	Scheme            string             `json:"scheme,omitempty"`
	CaptureMode       string             `json:"capture_mode,omitempty"`
	Settled           bool               `json:"settled,omitempty"`
	AppliedOverrides  []string           `json:"applied_overrides,omitempty"`
	Width             float64            `json:"width"`
	Height            float64            `json:"height"`
	FittingWidth      float64            `json:"fitting_width,omitempty"`
	FittingHeight     float64            `json:"fitting_height,omitempty"`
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
	Protocol   int                  `json:"protocol"`
	CompileMS  int64                `json:"compile_ms"`
	Cached     bool                 `json:"cached"`
	OK         int                  `json:"ok"`
	Failed     int                  `json:"failed"`
	OutDir     string               `json:"out_dir,omitempty"`
	DylibPath  string               `json:"dylib_path"`
	Renderer   string               `json:"renderer,omitempty"`
	ColorSpace string               `json:"color_space,omitempty"`
	Previews   []cliRenderedPreview `json:"previews"`
}

type listErrorOutput struct {
	Error       string               `json:"error"`
	LogPath     string               `json:"log_path,omitempty"`
	Diagnostics []preview.Diagnostic `json:"diagnostics,omitempty"`
}

type renderDylibFrameOutput struct {
	OffsetMS          int64   `json:"offset_ms"`
	RequestedOffsetMS int64   `json:"requested_offset_ms,omitempty"`
	ActualOffsetMS    int64   `json:"actual_offset_ms,omitempty"`
	Settled           bool    `json:"settled,omitempty"`
	PNGPath           string  `json:"png_path"`
	Width             float64 `json:"width"`
	Height            float64 `json:"height"`
	FittingWidth      float64 `json:"fitting_width,omitempty"`
	FittingHeight     float64 `json:"fitting_height,omitempty"`
	PixelWidth        int     `json:"pixel_width"`
	PixelHeight       int     `json:"pixel_height"`
	ColorSpace        string  `json:"color_space"`
	AccessibilityTree string  `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string  `json:"view_hierarchy,omitempty"`
}

type renderDylibOutput struct {
	Width             float64                  `json:"width"`
	Height            float64                  `json:"height"`
	FittingWidth      float64                  `json:"fitting_width,omitempty"`
	FittingHeight     float64                  `json:"fitting_height,omitempty"`
	PixelWidth        int                      `json:"pixel_width"`
	PixelHeight       int                      `json:"pixel_height"`
	ColorSpace        string                   `json:"color_space"`
	Settled           bool                     `json:"settled,omitempty"`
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
	case "replay":
		if err := runReplay(args); err != nil {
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
	case "doctor":
		if err := runDoctor(args); err != nil {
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
  swiftpreview gallery [-name NAME] [-state dir] [-list] [-ensure] [-scheme dark] [-ctl-socket path]
  swiftpreview render [-window] [-out dir] [-out-file path.png] [-index N] [-name title] [-include-deps] [-module dir] [-width W] [-height H] [-fit] [-scale 2] [-scheme auto|dark|light] [-renderer hosting] [-capture-mode hosting|layer|window] [-window-chrome] [-transparent] [-settle dur] [-disable-animations] [-inactive-window] [-color-space p3] [-at dur] [-frames csv] [-timeout dur] [-lint] [-inline] [-dep file.swift] [-gallery NAME] [-gallery-tile id] [-fail-on-publish] [-json] <file.swift ...>
  swiftpreview replay -out dir [-root project] record.json ...
  swiftpreview test [-json] [-junit path] [-golden-dir dir] [-update] [-dep file.swift] [-jobs N] [path ...]
  swiftpreview list [-json] [-include-deps] [-module dir] [-dep file.swift] [-jobs N] <file.swift ...>
  swiftpreview ctl [-socket path] [-gallery NAME] [-timeout dur] <ping|status|select|scheme|reload|screenshot|tiles|tile-upsert|tile-upsert-batch|tile-upsert-dir|tile-remove|cursor|cursors|annotations|annotate|clear-annotations> [args]
  swiftpreview doctor [-json]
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
		defer srv.Close()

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
		_ = srv.Close()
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
		defer srv.Close()

		ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer cancel()

		go func() {
			if err := srv.Run(ctx, mcpserver.SkillsTransport(&mcp.IOTransport{Reader: os.Stdin, Writer: stdout})); err != nil && !errors.Is(err, context.Canceled) {
				log.Printf("swiftpreview mcp: %v", err)
			}
			cancel()
			_ = srv.Close()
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
	var metalFiles stringSliceFlag
	fs.Var(&metalFiles, "metal", "Metal shader source file (.metal) to compile into default.metallib (repeatable)")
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

	directiveDeps, err := parseDepDirectives(files)
	if err != nil {
		return fmt.Errorf("show: %w", err)
	}
	allDeps := mergeDepFiles(depFiles, directiveDeps, nil)
	directiveMetals, err := parseMetalDirectives(append(append([]string(nil), files...), allDeps...))
	if err != nil {
		return fmt.Errorf("show: %w", err)
	}
	allMetals := mergeDepFiles(metalFiles, directiveMetals, nil)
	watchPaths := append(append([]string(nil), files...), allDeps...)
	watchPaths = append(watchPaths, allMetals...)

	var retErr error
	ui.Main(func() {
		preventAppNap("swiftpreview show live window")
		applyAppAppearance(dark)
		win := newLiveWindow(files, *cacheDir, dark, *watch)
		win.depFiles = allDeps
		win.metalFiles = allMetals
		win.jobs = *jobs
		if ctlSrv, err := startCtlServer(*ctlSocket, *ctlSocket == "", win); err != nil {
			log.Printf("swiftpreview ctl server: %v", err)
		} else {
			defer ctlSrv.Close()
		}
		fmt.Fprintln(os.Stderr, "compiling...")
		compileStart := time.Now()
		if err := win.reload(); err == nil {
			n := 0
			if b := win.bundle.Get(); b != nil {
				n = len(b.Entries())
			}
			fmt.Fprintf(os.Stderr, "ready in %.2fs, %d previews\n", time.Since(compileStart).Seconds(), n)
		}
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
	includeDeps := fs.Bool("include-deps", false, "include #Preview blocks declared in -dep / -module files")
	moduleDir := fs.String("module", "", "compile all .swift files in this directory as one module while listing target files")
	autoSPM := fs.Bool("auto-spm", true, "auto-discover SwiftPM package context")
	optimize := fs.Bool("O", false, "compile Swift with -O optimization")
	deploymentTarget := fs.String("deployment-target", "", "macOS deployment target override (e.g. 15.0)")
	suppressWarnings := fs.Bool("suppress-warnings", false, "suppress Swift compiler warnings")
	noDebug := fs.Bool("no-debug", false, "omit -DDEBUG when compiling Swift")
	wholeTarget := fs.Bool("whole-target", false, "compile all AutoSPM-discovered target files together as one module")
	hotPatch := fs.Bool("hot-patch", false, "keep live hot-patching compiler flags enabled (default off for batch/list)")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file compiled and cached separately (repeatable)")
	var metalFiles stringSliceFlag
	fs.Var(&metalFiles, "metal", "Metal shader source file (.metal) to compile into default.metallib (repeatable)")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("list: at least one .swift file is required")
	}

	directiveDeps, err := parseDepDirectives(files)
	if err != nil {
		return fmt.Errorf("list: %w", err)
	}
	var moduleDeps, moduleMetals []string
	if strings.TrimSpace(*moduleDir) != "" {
		moduleDeps, err = expandModuleDir(*moduleDir, files)
		if err != nil {
			return fmt.Errorf("list: %w", err)
		}
		moduleMetals, err = preview.DiscoverMetalFiles(*moduleDir)
		if err != nil {
			return fmt.Errorf("list: %w", err)
		}
	}
	allDeps := mergeDepFiles(depFiles, directiveDeps, moduleDeps)
	directiveMetals, err := parseMetalDirectives(append(append([]string(nil), files...), allDeps...))
	if err != nil {
		return fmt.Errorf("list: %w", err)
	}
	allMetals := mergeDepFiles(metalFiles, directiveMetals, moduleMetals)

	compileOpts := preview.CompileOptions{
		CacheDir:         *cacheDir,
		DepFiles:         allDeps,
		MetalFiles:       allMetals,
		AutoSPM:          *autoSPM,
		Jobs:             *jobs,
		DisableHotPatch:  !*hotPatch,
		NoDebug:          *noDebug,
		Optimize:         *optimize,
		SuppressWarnings: *suppressWarnings,
		DeploymentTarget: *deploymentTarget,
		WholeTarget:      *wholeTarget,
	}

	inputHash := compileInputHash(compileOpts, files)
	if summary, logPath, ok := checkCachedCompileFailure(*cacheDir, inputHash); ok {
		logBytes, _ := os.ReadFile(logPath)
		diags := preview.ParseDiagnostics(string(logBytes))
		fmt.Fprintf(os.Stderr, "%s (cached failure)\n", summary)
		if *asJSON {
			enc := json.NewEncoder(stdout)
			enc.SetIndent("", "  ")
			_ = enc.Encode(listErrorOutput{
				Error:       summary,
				LogPath:     logPath,
				Diagnostics: diags,
			})
		}
		return fmt.Errorf("%s", summary)
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(compileOpts, files...)
	if err != nil {
		enriched := enrichCompileError(err, files, allDeps)
		summary, logPath := recordCompileFailure(*cacheDir, inputHash, enriched)
		fmt.Fprintln(os.Stderr, enriched.Error())
		fmt.Fprintln(os.Stderr, summary)
		if *asJSON {
			enc := json.NewEncoder(stdout)
			enc.SetIndent("", "  ")
			_ = enc.Encode(listErrorOutput{
				Error:       summary,
				LogPath:     logPath,
				Diagnostics: preview.ParseDiagnostics(enriched.Error()),
			})
		}
		return fmt.Errorf("%s", summary)
	}
	compileMS := time.Since(start).Milliseconds()
	cached := false
	if fi, sErr := os.Stat(b.DylibPath); sErr == nil && fi.ModTime().Before(start) {
		cached = true
	}

	filtered := filterEntriesForFiles(b.Entries(), files, *includeDeps)
	for dupName, count := range duplicatePreviewNames(filtered) {
		fmt.Fprintf(os.Stderr, "warning: duplicate preview name %q (appears %d times)\n", dupName, count)
	}

	if *asJSON {
		out := mcpserver.ListPreviewsOutput{
			CompileMS: compileMS,
			Cached:    cached,
			DylibPath: b.DylibPath,
			Previews:  make([]mcpserver.PreviewInfo, 0, len(filtered)),
		}
		for _, item := range filtered {
			e := item.Entry
			out.Previews = append(out.Previews, mcpserver.PreviewInfo{
				Index:    item.Index,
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
	for _, item := range filtered {
		e := item.Entry
		fmt.Fprintf(tw, "%d\t%s\t%s\n", item.Index, e.Name, e.Location())
	}
	if err := tw.Flush(); err != nil {
		return err
	}
	cacheLabel := "miss"
	if cached {
		cacheLabel = "hit"
	}
	fmt.Fprintf(os.Stderr, "compile: %dms (cache %s), %d previews\n", compileMS, cacheLabel, len(filtered))
	return nil
}

func runRender(args []string) error {
	fs := flag.NewFlagSet("render", flag.ExitOnError)
	showWindow := fs.Bool("window", false, "open an interactive live preview window instead of rendering PNGs")
	outDir := fs.String("out", "", "output directory for rendered PNGs (defaults to a temporary directory)")
	outFile := fs.String("out-file", "", "output PNG file path for single-preview rendering (atomic temp+rename)")
	index := fs.Int("index", -1, "0-based index of #Preview within target files to render (-1 renders all)")
	var names stringSliceFlag
	fs.Var(&names, "name", "#Preview name to render: exact, case-insensitive, slug, or unique substring (repeatable)")
	includeDeps := fs.Bool("include-deps", false, "also render #Preview blocks declared in -dep / -module files")
	moduleDir := fs.String("module", "", "compile all .swift files in this directory as one module while rendering target files")
	width := fs.Float64("width", 640, "render width in points (default: fit intrinsic size when neither -width nor -height is set)")
	height := fs.Float64("height", 480, "render height in points (default: fit intrinsic size when neither -width nor -height is set)")
	scale := fs.Float64("scale", 2, "display scale factor")
	fit := fs.Bool("fit", false, "size each preview to its intrinsic fittingSize (default when no explicit size or fixed layout)")
	schemeName := fs.String("scheme", "auto", "color scheme: auto (uses .preferredColorScheme, default dark), dark, or light")
	rendererName := fs.String("renderer", "hosting", "offscreen renderer: hosting or imagerenderer")
	captureMode := fs.String("capture-mode", "", "hosting capture backend: hosting (default; auto-promotes NSSplitView and sheets/popovers to window), layer, or window (required for antialiased Capsule/RoundedRectangle strokes)")
	windowChrome := fs.Bool("window-chrome", false, "include titled NSWindow frame, navigationTitle, and toolbar chrome")
	transparent := fs.Bool("transparent", false, "render with a transparent background (alpha=0 outside SwiftUI content bounds)")
	settleStr := fs.String("settle", "", "poll frames up to this duration until two consecutive captures converge (e.g. 500ms)")
	disableAnimations := fs.Bool("disable-animations", false, "disable implicit CoreAnimation/AppKit animations during still capture")
	inactiveWindow := fs.Bool("inactive-window", false, "render offscreen window with inactive/unfocused appearance")
	colorSpaceName := fs.String("color-space", "p3", "output PNG color space: p3 or srgb")
	atStr := fs.String("at", "", "runloop pump duration before capture (e.g. 0.94s, 940ms, or 0.94)")
	framesStr := fs.String("frames", "", "comma-separated animation timestamps to capture in one window (e.g. 0.08,0.51,0.94)")
	timeout := fs.Duration("timeout", 60*time.Second, "per-preview render timeout (0 disables)")
	accessibilityTree := fs.Bool("accessibility-tree", false, "include live offscreen NSAccessibility tree in -json output")
	viewHierarchy := fs.Bool("view-hierarchy", false, "include live offscreen NSView subview hierarchy in -json output")
	accessibilityMode := fs.Bool("accessibility-mode", false, "enable accessibility mode (high-contrast appearance) and capture accessibility tree")
	lintFlag := fs.Bool("lint", false, "run visual-lint checks on rendered PNGs (default true in -json mode)")
	inlineFlag := fs.Bool("inline", false, "display rendered PNGs inline in iTerm2 or Kitty terminals")
	autoSPM := fs.Bool("auto-spm", true, "auto-discover SwiftPM package context")
	cacheDir := fs.String("cache-dir", "", "compiled dylib cache directory")
	jobs := fs.Int("jobs", 0, "max swift-frontend parallel jobs (0 = default)")
	stackSize := fs.Int("stack-size", 0, "render evaluation stack size in bytes (0 = default)")
	optimize := fs.Bool("O", false, "compile Swift with -O optimization")
	deploymentTarget := fs.String("deployment-target", "", "macOS deployment target override (e.g. 15.0)")
	suppressWarnings := fs.Bool("suppress-warnings", false, "suppress Swift compiler warnings")
	noDebug := fs.Bool("no-debug", false, "omit -DDEBUG when compiling Swift")
	wholeTarget := fs.Bool("whole-target", false, "compile all AutoSPM-discovered target files together as one module")
	hotPatch := fs.Bool("hot-patch", false, "keep live hot-patching compiler flags enabled (default off for batch render)")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file compiled and cached separately (repeatable)")
	var metalFiles stringSliceFlag
	fs.Var(&metalFiles, "metal", "Metal shader source file (.metal) to compile into default.metallib (repeatable)")
	asJSON := fs.Bool("json", false, "output JSON")
	galleryName := fs.String("gallery", "", "target named gallery or socket path when publishing with -gallery-tile")
	galleryTile := fs.String("gallery-tile", "", "publish each rendered preview to the running gallery as a live tile (<id>-<file-stem>-<name-slug>)")
	agentID := fs.String("agent-id", "", "agent identity shown on gallery tiles published with -gallery-tile")
	failOnPublish := fs.Bool("fail-on-publish", false, "exit non-zero if publishing to gallery fails (default warns only)")

	fs.Usage = func() {
		fmt.Fprintf(os.Stderr, `Usage: swiftpreview render [flags] <file.swift ...>

Compiles SwiftUI #Preview blocks and renders them to PNGs in a crash-isolated
worker process (one crashing preview does not abort the batch).

Selection & Naming:
  -index -1 (default) renders every preview in the target file(s); dep-file
  previews are compiled but excluded unless -include-deps is set. -index counts
  0-based within the target file(s). Repeatable -name matches exact,
  case-insensitive, slug, or unique substring in one compile.
  Output files are named <index>-<name-slug>.png (stable across -fit and -scheme).

Timing Caveat:
  -at pumps the AppKit RunLoop for wall-clock time before capture; it does not
  fast-forward wall-clock animations beyond real elapsed time. Use -settle to
  wait for animations to converge or -disable-animations for deterministic stills.

Exit Codes:
  0  All requested previews compiled and rendered successfully.
  1  Compilation failed, one or more previews failed/crashed/timed out, or
     gallery publish failed with -fail-on-publish.
  2  Invalid flags or usage.

Flags:
`)
		fs.PrintDefaults()
	}

	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("render: at least one .swift file is required")
	}

	var explicitWidth, explicitHeight, explicitFit, explicitLint, explicitScheme, explicitScale, explicitColorSpace bool
	var pngFlags []string
	fs.Visit(func(f *flag.Flag) {
		switch f.Name {
		case "width":
			explicitWidth = true
			pngFlags = append(pngFlags, "-width")
		case "height":
			explicitHeight = true
			pngFlags = append(pngFlags, "-height")
		case "fit":
			explicitFit = true
			pngFlags = append(pngFlags, "-fit")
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
		case "out", "out-file", "json", "at", "frames", "renderer", "capture-mode", "window-chrome", "transparent", "settle", "disable-animations", "inactive-window", "accessibility-tree", "view-hierarchy", "accessibility-mode", "inline":
			pngFlags = append(pngFlags, "-"+f.Name)
		}
	})

	if *showWindow {
		if len(pngFlags) > 0 {
			return fmt.Errorf("render: -window opens an interactive window and writes no PNGs; drop %s or drop -window", strings.Join(pngFlags, ", "))
		}
		showScheme := *schemeName
		if strings.EqualFold(strings.TrimSpace(showScheme), "auto") {
			showScheme = "dark"
		}
		showArgs := []string{"-scheme", showScheme}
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
		for _, m := range metalFiles {
			showArgs = append(showArgs, "-metal", m)
		}
		return runShow(append(showArgs, files...))
	}

	if *index >= 0 && len(names) > 0 {
		return fmt.Errorf("render: specify at most one of -index or -name")
	}
	if *scale <= 0 {
		return fmt.Errorf("render: -scale must be positive")
	}
	if explicitWidth && *width <= 0 {
		return fmt.Errorf("render: explicit -width must be positive")
	}
	if explicitHeight && *height <= 0 {
		return fmt.Errorf("render: explicit -height must be positive")
	}
	if !*fit && explicitFit && (*width <= 0 || *height <= 0) {
		return fmt.Errorf("render: -width and -height must be positive")
	}

	renderer := strings.ToLower(strings.TrimSpace(*rendererName))
	switch renderer {
	case "hosting", "imagerenderer":
	default:
		return fmt.Errorf("render: invalid -renderer %q (must be hosting or imagerenderer)", *rendererName)
	}

	capMode := strings.ToLower(strings.TrimSpace(*captureMode))
	switch capMode {
	case "", "hosting", "layer", "window":
	default:
		return fmt.Errorf("render: invalid -capture-mode %q (must be hosting, layer, or window)", *captureMode)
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

	var settleDur time.Duration
	if strings.TrimSpace(*settleStr) != "" {
		d, err := parseDurationArg(*settleStr)
		if err != nil {
			return fmt.Errorf("render: invalid -settle %q: %w", *settleStr, err)
		}
		settleDur = d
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

	reqScheme := strings.ToLower(strings.TrimSpace(*schemeName))
	switch reqScheme {
	case "", "auto", "dark", "light":
	default:
		return fmt.Errorf("render: invalid -scheme %q (must be auto, dark, or light)", *schemeName)
	}

	runLint := *lintFlag || (*asJSON && !explicitLint)

	directiveDeps, err := parseDepDirectives(files)
	if err != nil {
		return fmt.Errorf("render: %w", err)
	}
	var moduleDeps, moduleMetals []string
	if strings.TrimSpace(*moduleDir) != "" {
		moduleDeps, err = expandModuleDir(*moduleDir, files)
		if err != nil {
			return fmt.Errorf("render: %w", err)
		}
		moduleMetals, err = preview.DiscoverMetalFiles(*moduleDir)
		if err != nil {
			return fmt.Errorf("render: %w", err)
		}
	}
	allDeps := mergeDepFiles(depFiles, directiveDeps, moduleDeps)
	directiveMetals, err := parseMetalDirectives(append(append([]string(nil), files...), allDeps...))
	if err != nil {
		return fmt.Errorf("render: %w", err)
	}
	allMetals := mergeDepFiles(metalFiles, directiveMetals, moduleMetals)
	if capMode == "" && renderer == "hosting" && len(allMetals) > 0 {
		capMode = "window"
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

	compileOpts := preview.CompileOptions{
		CacheDir:         *cacheDir,
		DepFiles:         allDeps,
		MetalFiles:       allMetals,
		AutoSPM:          *autoSPM,
		Jobs:             *jobs,
		DisableHotPatch:  !*hotPatch,
		NoDebug:          *noDebug,
		Optimize:         *optimize,
		SuppressWarnings: *suppressWarnings,
		DeploymentTarget: *deploymentTarget,
		WholeTarget:      *wholeTarget,
		StackSize:        *stackSize,
	}

	inputHash := compileInputHash(compileOpts, files)
	if summary, _, ok := checkCachedCompileFailure(*cacheDir, inputHash); ok {
		if *outFile != "" {
			_ = os.Remove(*outFile)
		}
		fmt.Fprintf(os.Stderr, "%s (cached failure)\n", summary)
		return fmt.Errorf("%s", summary)
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(compileOpts, files...)
	if err != nil {
		if *outFile != "" {
			_ = os.Remove(*outFile)
		}
		enriched := enrichCompileError(err, files, allDeps)
		summary, _ := recordCompileFailure(*cacheDir, inputHash, enriched)
		fmt.Fprintln(os.Stderr, enriched.Error())
		fmt.Fprintln(os.Stderr, summary)
		return fmt.Errorf("%s", summary)
	}
	compileMS := time.Since(start).Milliseconds()
	cached := false
	if fi, sErr := os.Stat(b.DylibPath); sErr == nil && fi.ModTime().Before(start) {
		cached = true
	}

	filtered := filterEntriesForFiles(b.Entries(), files, *includeDeps)
	if len(filtered) == 0 {
		if *outFile != "" {
			_ = os.Remove(*outFile)
		}
		return fmt.Errorf("render: no #Preview blocks found in target files")
	}

	for dupName, count := range duplicatePreviewNames(filtered) {
		fmt.Fprintf(os.Stderr, "warning: duplicate preview name %q (appears %d times)\n", dupName, count)
	}

	var targets []indexedEntry
	switch {
	case len(names) > 0:
		selected, selErr := selectEntriesByNames(filtered, names)
		if selErr != nil {
			if *outFile != "" {
				_ = os.Remove(*outFile)
			}
			return fmt.Errorf("render: %w", selErr)
		}
		targets = selected
	case *index >= 0:
		if *index >= len(filtered) {
			if *outFile != "" {
				_ = os.Remove(*outFile)
			}
			return fmt.Errorf("render: -index %d out of range (0..%d)", *index, len(filtered)-1)
		}
		targets = []indexedEntry{filtered[*index]}
	case *outFile != "":
		targets = []indexedEntry{filtered[0]}
	default:
		targets = filtered
	}

	exe, err := os.Executable()
	if err != nil {
		return fmt.Errorf("render: locate executable: %w", err)
	}
	worker := newCLIRenderWorker(exe)
	defer worker.Close()

	var totalRenderMS int64
	results := make([]cliRenderedPreview, 0, len(targets))
	for _, t := range targets {
		e := t.Entry
		effScheme, _, _ := resolveRenderScheme(reqScheme, e.PreferredColorScheme)
		effW, effH, effFit := resolveRenderSize(e, *width, *height, explicitWidth, explicitHeight, *fit, explicitFit)

		overrides := renderOverrides{
			Width:                 effW,
			Height:                effH,
			ExplicitSize:          explicitWidth || explicitHeight,
			Fit:                   effFit,
			Scale:                 *scale,
			ExplicitScale:         explicitScale,
			AccessibilityMode:     *accessibilityMode,
			TransparentBackground: *transparent,
		}
		if explicitScheme && reqScheme != "auto" {
			overrides.ColorScheme = effScheme
		}
		if explicitColorSpace {
			overrides.ColorSpace = colorSpace
		}
		appliedOverrides := overrides.appliedOverrides()

		fmt.Fprintf(os.Stderr, "rendering preview %d %q...\n", t.Index, e.Name)
		rStart := time.Now()

		if len(frameOffsets) > 0 {
			framesMS := make([]int64, len(frameOffsets))
			for fi, d := range frameOffsets {
				framesMS[fi] = d.Milliseconds()
			}
			outBase := *outFile
			if outBase == "" {
				outBase = filepath.Join(dir, overrideTaggedFilename(t.Index, e.Name, overrides, ".png"))
			}
			wResp, wErr := worker.do(workerRequest{
				Op:                       "frames",
				DylibPath:                b.DylibPath,
				Index:                    t.BundleIndex,
				OutPath:                  outBase,
				Width:                    effW,
				Height:                   effH,
				Scale:                    *scale,
				Fit:                      effFit,
				ColorScheme:              effScheme,
				Renderer:                 renderer,
				ColorSpace:               colorSpace,
				WaitMS:                   waitDur.Milliseconds(),
				FramesMS:                 framesMS,
				IncludeAccessibilityTree: *accessibilityTree,
				IncludeViewHierarchy:     *viewHierarchy,
				AccessibilityMode:        *accessibilityMode,
				CaptureMode:              capMode,
				IncludeWindowChrome:      *windowChrome,
				SettleMS:                 settleDur.Milliseconds(),
				DisableAnimations:        *disableAnimations,
				InactiveWindow:           *inactiveWindow,
				TransparentBackground:    *transparent,
			}, *timeout)
			rMS := time.Since(rStart).Milliseconds()
			totalRenderMS += rMS

			item := cliRenderedPreview{
				Index:            t.Index,
				BundleIndex:      t.BundleIndex,
				Name:             e.Name,
				Location:         e.Location(),
				Scheme:           effScheme,
				CaptureMode:      capMode,
				AppliedOverrides: appliedOverrides,
				Renderer:         renderer,
				ColorSpace:       colorSpace,
				RenderMS:         rMS,
			}
			if wErr != nil {
				item.Error = fmt.Sprintf("preview %d %s %v", t.Index, e.Name, wErr)
			} else if !wResp.OK {
				item.Error = wResp.Error
			} else {
				item.Frames = make([]cliRenderedFrame, 0, len(wResp.Frames))
				for fi, fr := range wResp.Frames {
					cf := cliRenderedFrame{
						OffsetMS:          frameOffsets[fi].Milliseconds(),
						RequestedOffsetMS: fr.RequestedOffsetMS,
						ActualOffsetMS:    fr.ActualOffsetMS,
						Settled:           fr.Settled,
						PNGPath:           fr.PNGPath,
						Width:             fr.Width,
						Height:            fr.Height,
						FittingWidth:      fr.FittingWidth,
						FittingHeight:     fr.FittingHeight,
						PixelWidth:        fr.PixelWidth,
						PixelHeight:       fr.PixelHeight,
						ColorSpace:        fr.ColorSpace,
						AccessibilityTree: fr.AccessibilityTree,
						ViewHierarchy:     fr.ViewHierarchy,
					}
					if runLint {
						if rep, lErr := LintPNG(fr.PNGPath); lErr == nil {
							rep.RecordOverflow(fr.Width, fr.Height, fr.FittingWidth, fr.FittingHeight)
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
					item.FittingWidth = first.FittingWidth
					item.FittingHeight = first.FittingHeight
					item.PixelWidth = first.PixelWidth
					item.PixelHeight = first.PixelHeight
					item.ColorSpace = first.ColorSpace
					item.Settled = first.Settled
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
			pngPath = filepath.Join(dir, overrideTaggedFilename(t.Index, e.Name, overrides, ".png"))
		}
		writeTarget := pngPath
		useAtomic := *outFile != ""
		if useAtomic {
			writeTarget = atomicTempPath(pngPath)
			_ = os.Remove(writeTarget)
		}

		req := workerRequest{
			Op:                       "render",
			DylibPath:                b.DylibPath,
			Index:                    t.BundleIndex,
			OutPath:                  writeTarget,
			Width:                    effW,
			Height:                   effH,
			Scale:                    *scale,
			Fit:                      effFit,
			ColorScheme:              effScheme,
			Renderer:                 renderer,
			ColorSpace:               colorSpace,
			WaitMS:                   waitDur.Milliseconds(),
			IncludeAccessibilityTree: *accessibilityTree,
			IncludeViewHierarchy:     *viewHierarchy,
			AccessibilityMode:        *accessibilityMode,
			CaptureMode:              capMode,
			IncludeWindowChrome:      *windowChrome,
			SettleMS:                 settleDur.Milliseconds(),
			DisableAnimations:        *disableAnimations,
			InactiveWindow:           *inactiveWindow,
			TransparentBackground:    *transparent,
		}
		wResp, wErr := worker.do(req, *timeout)

		usedCaptureMode := capMode
		var lintRep *VisualLintReport
		if wErr == nil && wResp.OK {
			if useAtomic {
				if renErr := os.Rename(writeTarget, pngPath); renErr != nil {
					_ = os.Remove(writeTarget)
					_ = os.Remove(pngPath)
					wErr = fmt.Errorf("rename output: %w", renErr)
				}
			}
		} else if useAtomic {
			_ = os.Remove(writeTarget)
			_ = os.Remove(pngPath)
		}

		if wErr == nil && wResp.OK && (runLint || (renderer == "hosting" && capMode == "")) {
			if rep, lErr := LintPNG(pngPath); lErr == nil {
				rep.RecordOverflow(wResp.Width, wResp.Height, wResp.FittingWidth, wResp.FittingHeight)
				// Auto-retry with CaptureMode "window" when default hosting capture
				// produces placeholder-yellow or large uniform black bar artifacts.
				if renderer == "hosting" && capMode == "" && (rep.PlaceholderYellowPixels > 40 || rep.LargeBlackRegion) {
					retryReq := req
					retryReq.CaptureMode = "window"
					retryTarget := pngPath
					if useAtomic {
						retryTarget = atomicTempPath(pngPath)
						_ = os.Remove(retryTarget)
					}
					retryReq.OutPath = retryTarget
					if retryResp, retryErr := worker.do(retryReq, *timeout); retryErr == nil && retryResp.OK {
						commitOK := true
						if useAtomic {
							if err := os.Rename(retryTarget, pngPath); err != nil {
								_ = os.Remove(retryTarget)
								commitOK = false
							}
						}
						if commitOK {
							wResp = retryResp
							usedCaptureMode = "window"
							if rep2, lErr2 := LintPNG(pngPath); lErr2 == nil {
								rep2.RecordOverflow(wResp.Width, wResp.Height, wResp.FittingWidth, wResp.FittingHeight)
								rep = rep2
							}
						}
					} else if useAtomic {
						_ = os.Remove(retryTarget)
					}
				}
				if runLint {
					lintRep = &rep
				}
			}
		}

		rMS := time.Since(rStart).Milliseconds()
		totalRenderMS += rMS

		item := cliRenderedPreview{
			Index:             t.Index,
			BundleIndex:       t.BundleIndex,
			Name:              e.Name,
			Location:          e.Location(),
			PNGPath:           pngPath,
			Scheme:            effScheme,
			CaptureMode:       usedCaptureMode,
			Settled:           wResp.Settled,
			AppliedOverrides:  appliedOverrides,
			Width:             wResp.Width,
			Height:            wResp.Height,
			FittingWidth:      wResp.FittingWidth,
			FittingHeight:     wResp.FittingHeight,
			PixelWidth:        wResp.PixelWidth,
			PixelHeight:       wResp.PixelHeight,
			ColorSpace:        wResp.ColorSpace,
			Renderer:          renderer,
			RenderMS:          rMS,
			AccessibilityTree: wResp.AccessibilityTree,
			ViewHierarchy:     wResp.ViewHierarchy,
			VisualLint:        lintRep,
		}
		if wErr != nil {
			item.Error = fmt.Sprintf("preview %d %s %v", t.Index, e.Name, wErr)
			item.PNGPath = ""
		} else if !wResp.OK {
			item.Error = wResp.Error
			item.PNGPath = ""
		}
		results = append(results, item)
	}

	var okCount, failCount int
	for _, r := range results {
		if r.Error != "" {
			failCount++
		} else {
			okCount++
		}
	}

	var publishErr error
	if *galleryTile != "" {
		if err := publishGalleryTiles(*galleryName, *galleryTile, *agentID, files, b.DylibPath, compileMS, results); err != nil {
			if *failOnPublish {
				publishErr = err
			} else {
				fmt.Fprintf(os.Stderr, "warning: %v\n", err)
			}
		}
	}

	if *asJSON {
		enc := json.NewEncoder(stdout)
		enc.SetIndent("", "  ")
		if err := enc.Encode(cliRenderOutput{
			Protocol:   1,
			CompileMS:  compileMS,
			Cached:     cached,
			OK:         okCount,
			Failed:     failCount,
			OutDir:     dir,
			DylibPath:  b.DylibPath,
			Renderer:   renderer,
			ColorSpace: colorSpace,
			Previews:   results,
		}); err != nil {
			return err
		}
	} else {
		tw := tabwriter.NewWriter(stdout, 0, 0, 2, ' ', 0)
		fmt.Fprintln(tw, "INDEX\tNAME\tSCHEME\tRENDER_MS\tPNG")
		for _, r := range results {
			target := r.PNGPath
			if r.Error != "" {
				target = "ERROR: " + r.Error
			} else if len(r.Frames) > 1 {
				target = fmt.Sprintf("%s (+%d frames)", r.PNGPath, len(r.Frames)-1)
			}
			fmt.Fprintf(tw, "%d\t%s\t%s\t%dms\t%s\n", r.Index, r.Name, r.Scheme, r.RenderMS, target)
			if r.VisualLint != nil && len(r.VisualLint.Warnings) > 0 {
				for _, w := range r.VisualLint.Warnings {
					fmt.Fprintf(os.Stderr, "visual-lint [%d %s]: %s\n", r.Index, r.Name, w)
				}
			}
		}
		if err := tw.Flush(); err != nil {
			return err
		}
		fmt.Fprintf(stdout, "STATUS ok=%d failed=%d compile_ms=%d cached=%t render_ms=%d\n", okCount, failCount, compileMS, cached, totalRenderMS)
		if *inlineFlag {
			for _, r := range results {
				if r.Error != "" || r.PNGPath == "" {
					continue
				}
				if err := writeInlineImage(stdout, r.PNGPath); err != nil {
					fmt.Fprintf(os.Stderr, "inline [%d %s]: %v\n", r.Index, r.Name, err)
				}
			}
		}
	}

	if failCount > 0 {
		return fmt.Errorf("render: %d of %d previews failed", failCount, len(results))
	}
	return publishErr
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
	captureMode := fs.String("capture-mode", "", "hosting capture backend: hosting, layer, or window")
	windowChrome := fs.Bool("window-chrome", false, "include titled NSWindow frame and toolbar chrome")
	transparent := fs.Bool("transparent", false, "render with a transparent background (alpha=0 outside SwiftUI content bounds)")
	settle := fs.Duration("settle", 0, "poll frames up to this duration until two consecutive captures converge")
	disableAnimations := fs.Bool("disable-animations", false, "disable implicit CoreAnimation/AppKit animations during capture")
	inactiveWindow := fs.Bool("inactive-window", false, "render offscreen window with inactive appearance")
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

		_, scheme, dark := resolveRenderScheme(*schemeName, entries[*index].PreferredColorScheme)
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
			CaptureMode:              *captureMode,
			IncludeWindowChrome:      *windowChrome,
			Settle:                   *settle,
			DisableAnimations:        *disableAnimations,
			InactiveWindow:           *inactiveWindow,
			TransparentBackground:    *transparent,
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
						RequestedOffsetMS: fr.RequestedOffset.Milliseconds(),
						ActualOffsetMS:    fr.ActualOffset.Milliseconds(),
						Settled:           fr.Settled,
						PNGPath:           framePaths[fi],
						Width:             fr.Width,
						Height:            fr.Height,
						FittingWidth:      fr.FittingWidth,
						FittingHeight:     fr.FittingHeight,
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
					out.FittingWidth = first.FittingWidth
					out.FittingHeight = first.FittingHeight
					out.PixelWidth = first.PixelWidth
					out.PixelHeight = first.PixelHeight
					out.ColorSpace = first.ColorSpace
					out.Settled = first.Settled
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
				FittingWidth:      res.FittingWidth,
				FittingHeight:     res.FittingHeight,
				PixelWidth:        res.PixelWidth,
				PixelHeight:       res.PixelHeight,
				ColorSpace:        res.ColorSpace,
				Settled:           res.Settled,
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
	optimize := fs.Bool("O", false, "compile Swift with -O optimization")
	deploymentTarget := fs.String("deployment-target", "", "macOS deployment target override")
	suppressWarnings := fs.Bool("suppress-warnings", false, "suppress Swift compiler warnings")
	noDebug := fs.Bool("no-debug", false, "omit -DDEBUG when compiling Swift")
	wholeTarget := fs.Bool("whole-target", false, "compile all AutoSPM-discovered target files together")
	stackSize := fs.Int("stack-size", 0, "render evaluation stack size in bytes")
	hotPatch := fs.Bool("hot-patch", false, "keep live hot-patching compiler flags enabled")
	var depFiles stringSliceFlag
	fs.Var(&depFiles, "dep", "shared Swift dependency file compiled and cached separately (repeatable)")
	var metalFiles stringSliceFlag
	fs.Var(&metalFiles, "metal", "Metal shader source file (.metal) to compile into default.metallib (repeatable)")
	if err := fs.Parse(args); err != nil {
		return err
	}
	files := fs.Args()
	if len(files) == 0 {
		return fmt.Errorf("_compile-list: at least one .swift file is required")
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir:         *cacheDir,
		ModuleName:       *moduleName,
		Salt:             *salt,
		Jobs:             *jobs,
		DepFiles:         depFiles,
		MetalFiles:       metalFiles,
		AutoSPM:          *autoSPM,
		DisableHotPatch:  !*hotPatch,
		NoDebug:          *noDebug,
		Optimize:         *optimize,
		SuppressWarnings: *suppressWarnings,
		DeploymentTarget: *deploymentTarget,
		WholeTarget:      *wholeTarget,
		StackSize:        *stackSize,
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
	fs := flag.NewFlagSet("ctl", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	socketPath := fs.String("socket", "", "Unix socket path of running swiftpreview window (defaults to latest)")
	galleryName := fs.String("gallery", "", "target named gallery or socket path (overrides SWIFTPREVIEW_GALLERY)")
	timeout := fs.Duration("timeout", defaultCtlTimeout, "request timeout")
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			fmt.Fprintln(stdout, ctlHelp(""))
			return nil
		}
		return emitCtlError(err)
	}
	rest := fs.Args()
	if len(rest) == 0 {
		fmt.Fprintln(os.Stderr, ctlHelp(""))
		return emitCtlError(fmt.Errorf("ctl: command required"))
	}
	cmd := strings.ToLower(strings.TrimSpace(rest[0]))
	subArgs := rest[1:]

	if cmd == "help" || cmd == "-h" || cmd == "--help" {
		topic := ""
		if len(subArgs) > 0 {
			topic = subArgs[0]
		}
		fmt.Fprintln(stdout, ctlHelp(topic))
		return nil
	}
	for _, a := range subArgs {
		if a == "-h" || a == "--help" {
			fmt.Fprintln(stdout, ctlHelp(cmd))
			return nil
		}
	}

	sock := strings.TrimSpace(*socketPath)
	if sock == "" && strings.TrimSpace(*galleryName) != "" {
		sock = resolveGalleryEnv(*galleryName)
	}
	resolveGallerySock := func() (string, error) {
		if sock != "" {
			return sock, nil
		}
		return gallerySocket()
	}

	arg := strings.TrimSpace(strings.Join(subArgs, " "))
	var resp ctlResponse
	var err error
	switch cmd {
	case "ping":
		targetSock := sock
		if targetSock == "" {
			targetSock = defaultGallerySocket()
		}
		resp, err = ctlPing(targetSock, *timeout)
	case "status", "reload":
		if arg != "" {
			return emitCtlError(fmt.Errorf("ctl %s: unexpected argument %q", cmd, arg))
		}
		resp, err = sendCtlRequestWithTimeout(sock, ctlRequest{Command: cmd}, *timeout)
	case "select", "scheme", "screenshot":
		if arg == "" {
			return emitCtlError(fmt.Errorf("ctl %s: argument required", cmd))
		}
		resp, err = sendCtlRequestWithTimeout(sock, ctlRequest{Command: cmd, Arg: arg}, *timeout)
	case "tiles":
		tfs := flag.NewFlagSet("ctl tiles", flag.ContinueOnError)
		tfs.SetOutput(io.Discard)
		qFlag := tfs.String("q", "", "substring filter across tile metadata")
		agentFlag := tfs.String("agent", "", "filter by agent_id")
		sinceFlag := tfs.String("since", "", "only include tiles updated within this duration (e.g. 5m, 1h)")
		if pErr := tfs.Parse(subArgs); pErr != nil {
			if errors.Is(pErr, flag.ErrHelp) {
				fmt.Fprintln(stdout, ctlHelp("tiles"))
				return nil
			}
			return emitCtlError(fmt.Errorf("ctl tiles: %w", pErr))
		}
		var sinceTime time.Time
		if strings.TrimSpace(*sinceFlag) != "" {
			d, dErr := parseDurationArg(*sinceFlag)
			if dErr != nil {
				return emitCtlError(fmt.Errorf("ctl tiles: invalid -since %q: %w", *sinceFlag, dErr))
			}
			sinceTime = time.Now().Add(-d)
		}
		var gSock string
		gSock, err = resolveGallerySock()
		if err == nil {
			resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "tiles"}, *timeout)
		}
		if err == nil && resp.OK {
			resp.Tiles = filterGalleryTiles(resp.Tiles, tileFilter{
				Query: *qFlag,
				Agent: *agentFlag,
				Since: sinceTime,
			})
		}
	case "tile-upsert", "tile_upsert":
		if arg == "" {
			return emitCtlError(fmt.Errorf("ctl %s: JSON GalleryTile argument required", cmd))
		}
		var tile GalleryTile
		if err := json.Unmarshal([]byte(arg), &tile); err != nil {
			return emitCtlError(fmt.Errorf("ctl %s: decode tile JSON: %w", cmd, err))
		}
		var gSock string
		gSock, err = resolveGallerySock()
		if err == nil {
			resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "tile_upsert", Tile: &tile}, *timeout)
		}
	case "tile-upsert-batch", "tile_upsert_batch":
		tiles, pErr := parseTilesJSONL(os.Stdin)
		if pErr != nil {
			return emitCtlError(fmt.Errorf("ctl %s: %w", cmd, pErr))
		}
		if len(tiles) == 0 {
			return emitCtlError(fmt.Errorf("ctl %s: no tiles found on stdin", cmd))
		}
		var gSock string
		gSock, err = resolveGallerySock()
		if err == nil {
			resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "tile_upsert_batch", Tiles: tiles}, *timeout)
		}
	case "tile-upsert-dir", "tile_upsert_dir":
		dfs := flag.NewFlagSet("ctl tile-upsert-dir", flag.ContinueOnError)
		dfs.SetOutput(io.Discard)
		agentFlag := dfs.String("agent", "", "agent_id to attach to tiles")
		prefixFlag := dfs.String("prefix", "", "tile_id prefix")
		if pErr := dfs.Parse(subArgs); pErr != nil {
			if errors.Is(pErr, flag.ErrHelp) {
				fmt.Fprintln(stdout, "Usage: swiftpreview ctl [-socket path] [-gallery NAME] tile-upsert-dir [-agent id] [-prefix p] <dir>\nBatch upsert all .png files in <dir> as gallery tiles.")
				return nil
			}
			return emitCtlError(fmt.Errorf("ctl tile-upsert-dir: %w", pErr))
		}
		if dfs.NArg() != 1 {
			return emitCtlError(fmt.Errorf("ctl tile-upsert-dir: directory argument required"))
		}
		dirPath := dfs.Arg(0)
		entries, rErr := os.ReadDir(dirPath)
		if rErr != nil {
			return emitCtlError(fmt.Errorf("ctl tile-upsert-dir: %w", rErr))
		}
		var tiles []GalleryTile
		for _, ent := range entries {
			if ent.IsDir() || !strings.HasSuffix(strings.ToLower(ent.Name()), ".png") {
				continue
			}
			absPNG, _ := filepath.Abs(filepath.Join(dirPath, ent.Name()))
			stem := strings.TrimSuffix(ent.Name(), filepath.Ext(ent.Name()))
			tileID := sanitizeName(stem)
			if p := strings.TrimSpace(*prefixFlag); p != "" {
				tileID = p + "-" + tileID
			}
			tiles = append(tiles, GalleryTile{
				TileID:      tileID,
				AgentID:     *agentFlag,
				Component:   stem,
				PreviewName: stem,
				PNGPath:     absPNG,
			})
		}
		if len(tiles) == 0 {
			return emitCtlError(fmt.Errorf("ctl tile-upsert-dir: no .png files found in %s", dirPath))
		}
		var gSock string
		gSock, err = resolveGallerySock()
		if err == nil {
			resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "tile_upsert_batch", Tiles: tiles}, *timeout)
		}
	case "tile-remove", "tile_remove":
		rfs := flag.NewFlagSet("ctl tile-remove", flag.ContinueOnError)
		rfs.SetOutput(io.Discard)
		prefixFlag := rfs.String("prefix", "", "remove all tiles whose tile_id starts with this prefix")
		if pErr := rfs.Parse(subArgs); pErr != nil {
			if errors.Is(pErr, flag.ErrHelp) {
				fmt.Fprintln(stdout, ctlHelp("tile-remove"))
				return nil
			}
			return emitCtlError(fmt.Errorf("ctl tile-remove: %w", pErr))
		}
		var gSock string
		gSock, err = resolveGallerySock()
		if err == nil {
			if strings.TrimSpace(*prefixFlag) != "" {
				resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "tile_remove_prefix", Prefix: strings.TrimSpace(*prefixFlag)}, *timeout)
			} else {
				tileID := strings.TrimSpace(strings.Join(rfs.Args(), " "))
				if tileID == "" {
					return emitCtlError(fmt.Errorf("ctl %s: tile_id or -prefix required", cmd))
				}
				resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "tile_remove", Arg: tileID}, *timeout)
			}
		}
	case "cursor", "cursor_update":
		cfs := flag.NewFlagSet("ctl cursor", flag.ContinueOnError)
		cfs.SetOutput(io.Discard)
		clearFlag := cfs.Bool("clear", false, "clear active cursor(s) (optionally for one agent_id)")
		if pErr := cfs.Parse(subArgs); pErr != nil {
			if errors.Is(pErr, flag.ErrHelp) {
				fmt.Fprintln(stdout, ctlHelp("cursor"))
				return nil
			}
			return emitCtlError(fmt.Errorf("ctl cursor: %w", pErr))
		}
		var gSock string
		gSock, err = resolveGallerySock()
		if err == nil {
			if *clearFlag {
				agentArg := strings.TrimSpace(strings.Join(cfs.Args(), " "))
				resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "cursor_clear", Arg: agentArg}, *timeout)
			} else {
				c, pErr := parseCtlCursorArgs(cfs.Args())
				if pErr != nil {
					return emitCtlError(pErr)
				}
				resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "cursor_update", Cursor: &c}, *timeout)
			}
		}
	case "cursors":
		var gSock string
		gSock, err = resolveGallerySock()
		if err == nil {
			resp, err = sendCtlRequestWithTimeout(gSock, ctlRequest{Command: "cursors"}, *timeout)
		}
	case "annotations":
		targetSock := sock
		if targetSock == "" {
			targetSock = defaultGallerySocket()
		}
		resp, err = sendCtlRequestWithTimeout(targetSock, ctlRequest{Command: "annotations"}, *timeout)
	case "annotate":
		if arg == "" {
			return emitCtlError(fmt.Errorf("ctl annotate: JSON annotation or note required"))
		}
		targetSock := sock
		if targetSock == "" {
			targetSock = defaultGallerySocket()
		}
		resp, err = sendCtlRequestWithTimeout(targetSock, ctlRequest{Command: "annotate", Arg: arg}, *timeout)
	case "clear-annotations", "clear_annotations":
		targetSock := sock
		if targetSock == "" {
			targetSock = defaultGallerySocket()
		}
		resp, err = sendCtlRequestWithTimeout(targetSock, ctlRequest{Command: "clear_annotations"}, *timeout)
	default:
		return emitCtlError(fmt.Errorf("ctl: unknown command %q (run `swiftpreview ctl -h` for usage)", rest[0]))
	}
	if err != nil {
		return emitCtlError(err)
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

func emitCtlError(err error) error {
	enc := json.NewEncoder(stdout)
	enc.SetIndent("", "  ")
	_ = enc.Encode(ctlResponse{
		OK:    false,
		Error: err.Error(),
	})
	return err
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
// Tile IDs use the stable form <id>-<file-stem>-<name-slug> so reordering
// previews in a file does not churn tile IDs.
func publishGalleryTiles(galleryName, id, agentID string, files []string, dylib string, compileMS int64, results []cliRenderedPreview) error {
	results = previewsIn(files, results)
	sock := ""
	if strings.TrimSpace(galleryName) != "" {
		sock = resolveGalleryEnv(galleryName)
	}
	file := ""
	if len(files) > 0 {
		file = files[0]
	}
	seenIDs := make(map[string]int, len(results))
	var errs []error
	for _, r := range results {
		srcFile := file
		if locFile, _, ok := strings.Cut(r.Location, ":"); ok && locFile != "" {
			srcFile = locFile
		}
		baseID := galleryTileID(id, srcFile, r.Name)
		seenIDs[baseID]++
		tileID := baseID
		if seenIDs[baseID] > 1 {
			tileID = fmt.Sprintf("%s-%d", baseID, seenIDs[baseID])
		}
		previewIdx := r.BundleIndex
		if previewIdx == 0 && r.Index > 0 {
			previewIdx = r.Index
		}
		tile := GalleryTile{
			TileID:       tileID,
			AgentID:      agentID,
			Component:    r.Name,
			File:         srcFile,
			PNGPath:      r.PNGPath,
			DylibPath:    dylib,
			PreviewIndex: previewIdx,
			PreviewName:  r.Name,
			CompileMS:    compileMS,
			RenderMS:     r.RenderMS,
			ErrorSummary: r.Error,
		}
		if r.Error != "" {
			tile.DylibPath = ""
		}
		resp, err := ctlTileUpsert(sock, tile)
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
