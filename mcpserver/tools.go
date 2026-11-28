//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

const (
	defaultWidth       = 640.0
	defaultHeight      = 480.0
	defaultScale       = 2.0
	defaultColorScheme = "dark"
	defaultRenderer    = "hosting"
	defaultColorSpace  = "p3"
)

// PreviewInfo describes one discovered #Preview block.
type PreviewInfo struct {
	Index    int    `json:"index"`
	Name     string `json:"name"`
	Location string `json:"location"`
	FileID   string `json:"file_id"`
	Line     int    `json:"line"`
}

// ListPreviewsInput is the input schema for list_previews.
type ListPreviewsInput struct {
	Files    []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles []string `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	Jobs     int      `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
}

// ListPreviewsOutput is the structured output of list_previews.
type ListPreviewsOutput struct {
	CompileMS int64         `json:"compile_ms"`
	Cached    bool          `json:"cached,omitempty"`
	DylibPath string        `json:"dylib_path"`
	Previews  []PreviewInfo `json:"previews"`
}

// RenderPreviewInput is the input schema for render_preview.
type RenderPreviewInput struct {
	Files       []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles    []string `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	Jobs        int      `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	Name        string   `json:"name,omitempty" jsonschema:"Optional #Preview display name to render"`
	Index       int      `json:"index,omitempty" jsonschema:"0-based index of #Preview to render (default 0)"`
	Width       float64  `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height      float64  `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale       float64  `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme string   `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
	Renderer    string   `json:"renderer,omitempty" jsonschema:"Offscreen renderer: hosting (default, supports AppKit controls and ScrollView) or imagerenderer"`
	Fit         bool     `json:"fit,omitempty" jsonschema:"Auto-fit output dimensions to the view's intrinsic fittingSize"`
	ColorSpace  string   `json:"color_space,omitempty" jsonschema:"Output ICC color space: p3 (default, Display-P3) or srgb"`
	At          string   `json:"at,omitempty" jsonschema:"Optional wait duration before snapshot (for example 0.5s or 250ms)"`
	OutPath     string   `json:"out_path,omitempty" jsonschema:"Optional output PNG file path"`
	ShowWindow  bool     `json:"show_window,omitempty" jsonschema:"Also display/hot-reload this preview in the live macOS window (requires swiftpreview mcp -window)"`
}

// RenderPreviewOutput is the structured output of render_preview and edit_and_render.
type RenderPreviewOutput struct {
	Index       int               `json:"index"`
	Name        string            `json:"name"`
	Location    string            `json:"location"`
	PNGPath     string            `json:"png_path"`
	Width       float64           `json:"width"`
	Height      float64           `json:"height"`
	Scale       float64           `json:"scale"`
	ColorScheme string            `json:"color_scheme"`
	ColorSpace  string            `json:"color_space,omitempty"`
	CompileMS   int64             `json:"compile_ms"`
	RenderMS    int64             `json:"render_ms"`
	Cached      bool              `json:"cached,omitempty"`
	WindowShown bool              `json:"window_shown,omitempty"`
	HotPatched  bool              `json:"hot_patched,omitempty"`
	VisualLint  *VisualLintReport `json:"visual_lint,omitempty"`
}

// ShowPreviewInput is the input schema for show_preview.
type ShowPreviewInput struct {
	Files       []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles    []string `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	Jobs        int      `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	Name        string   `json:"name,omitempty" jsonschema:"Optional #Preview display name to show"`
	Index       int      `json:"index,omitempty" jsonschema:"0-based index of #Preview to show (default 0)"`
	ColorScheme string   `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
}

// ShowPreviewOutput is the structured output of show_preview.
type ShowPreviewOutput struct {
	Index       int    `json:"index"`
	Name        string `json:"name"`
	Location    string `json:"location"`
	ColorScheme string `json:"color_scheme"`
	CompileMS   int64  `json:"compile_ms"`
	Cached      bool   `json:"cached,omitempty"`
	HotPatched  bool   `json:"hot_patched,omitempty"`
}

// RenderAllPreviewsInput is the input schema for render_all_previews.
type RenderAllPreviewsInput struct {
	Files       []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles    []string `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	Jobs        int      `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	OutDir      string   `json:"out_dir,omitempty" jsonschema:"Optional output directory for rendered PNGs"`
	Width       float64  `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height      float64  `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale       float64  `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme string   `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
	Renderer    string   `json:"renderer,omitempty" jsonschema:"Offscreen renderer: hosting (default, supports AppKit controls and ScrollView) or imagerenderer"`
	Fit         bool     `json:"fit,omitempty" jsonschema:"Auto-fit output dimensions to each view's intrinsic fittingSize"`
	ColorSpace  string   `json:"color_space,omitempty" jsonschema:"Output ICC color space: p3 (default, Display-P3) or srgb"`
	At          string   `json:"at,omitempty" jsonschema:"Optional wait duration before snapshot (for example 0.5s or 250ms)"`
}

// RenderedPreview describes one PNG produced by render_all_previews.
type RenderedPreview struct {
	Index      int               `json:"index"`
	Name       string            `json:"name"`
	Location   string            `json:"location"`
	PNGPath    string            `json:"png_path"`
	Width      float64           `json:"width"`
	Height     float64           `json:"height"`
	ColorSpace string            `json:"color_space,omitempty"`
	RenderMS   int64             `json:"render_ms"`
	Error      string            `json:"error,omitempty"`
	VisualLint *VisualLintReport `json:"visual_lint,omitempty"`
}

// RenderAllPreviewsOutput is the structured output of render_all_previews.
type RenderAllPreviewsOutput struct {
	CompileMS int64             `json:"compile_ms"`
	Cached    bool              `json:"cached,omitempty"`
	OutDir    string            `json:"out_dir"`
	DylibPath string            `json:"dylib_path"`
	Previews  []RenderedPreview `json:"previews"`
}

// EditAndRenderInput is the input schema for edit_and_render.
type EditAndRenderInput struct {
	File        string   `json:"file" jsonschema:"Path to the .swift file to edit"`
	Files       []string `json:"files,omitempty" jsonschema:"Optional full list of .swift files to compile together (defaults to [file])"`
	DepFiles    []string `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	Jobs        int      `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	Target      string   `json:"target,omitempty" jsonschema:"Exact substring in file to replace (use target+replacement or content)"`
	Replacement string   `json:"replacement,omitempty" jsonschema:"Replacement text for target"`
	Content     string   `json:"content,omitempty" jsonschema:"Full replacement content for file (mutually exclusive with target)"`
	PreviewName string   `json:"preview_name,omitempty" jsonschema:"Optional #Preview display name to render"`
	Index       int      `json:"index,omitempty" jsonschema:"0-based index of #Preview to render (default 0)"`
	Width       float64  `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height      float64  `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale       float64  `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme string   `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
	Renderer    string   `json:"renderer,omitempty" jsonschema:"Offscreen renderer: hosting (default, supports AppKit controls and ScrollView) or imagerenderer"`
	Fit         bool     `json:"fit,omitempty" jsonschema:"Auto-fit output dimensions to the view's intrinsic fittingSize"`
	ColorSpace  string   `json:"color_space,omitempty" jsonschema:"Output ICC color space: p3 (default, Display-P3) or srgb"`
	At          string   `json:"at,omitempty" jsonschema:"Optional wait duration before snapshot (for example 0.5s or 250ms)"`
	OutPath     string   `json:"out_path,omitempty" jsonschema:"Optional output PNG file path"`
	ShowWindow  bool     `json:"show_window,omitempty" jsonschema:"Also display/hot-reload this preview in the live macOS window (requires swiftpreview mcp -window)"`
}

func (st *state) registerPreviewTools(s *mcp.Server) {
	mcp.AddTool(s, &mcp.Tool{
		Name:        "list_previews",
		Title:       "List Previews",
		Description: "Compile one or more .swift files and discover all SwiftUI #Preview entries.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args ListPreviewsInput) (*mcp.CallToolResult, ListPreviewsOutput, error) {
		cb, compileMS, cached, err := st.resolveBundle(args.Files, args.DepFiles, args.Jobs, false)
		if err != nil {
			return nil, ListPreviewsOutput{}, err
		}
		return nil, ListPreviewsOutput{
			CompileMS: compileMS,
			Cached:    cached,
			DylibPath: cb.dylibPath,
			Previews:  cb.previews,
		}, nil
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "render_preview",
		Title:       "Render Preview",
		Description: "Compile and render a selected SwiftUI #Preview to PNG, returning metadata and inline image content.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
		return st.handleRenderPreview(args)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "render_all_previews",
		Title:       "Render All Previews",
		Description: "Compile once and render every SwiftUI #Preview block in the given files to PNGs.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args RenderAllPreviewsInput) (*mcp.CallToolResult, RenderAllPreviewsOutput, error) {
		return st.handleRenderAllPreviews(args)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "edit_and_render",
		Title:       "Edit and Render Preview",
		Description: "Atomically edit a .swift file, compile immediately, and render the selected #Preview to PNG in one round-trip.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args EditAndRenderInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
		return st.handleEditAndRender(args)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "show_preview",
		Title:       "Show Live Preview Window",
		Description: "Compile and display (or hot-patch in place preserving @State) a #Preview in the live interactive macOS window (requires swiftpreview mcp -window).",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args ShowPreviewInput) (*mcp.CallToolResult, ShowPreviewOutput, error) {
		return st.handleShowPreview(args)
	})
}

func (st *state) handleShowPreview(args ShowPreviewInput) (*mcp.CallToolResult, ShowPreviewOutput, error) {
	if st.opts.OnShowPreview == nil {
		return nil, ShowPreviewOutput{}, fmt.Errorf("live preview window is not enabled; start the server with 'swiftpreview mcp -window'")
	}
	cb, compileMS, cached, err := st.resolveBundle(args.Files, args.DepFiles, args.Jobs, true)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	idx, info, err := selectPreviewInfo(cb.previews, args.Name, args.Index)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	params, err := normalizeRenderParams(defaultWidth, defaultHeight, defaultScale, args.ColorScheme, "", false, "", "")
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	hotPatched, err := st.opts.OnShowPreview(cb.bundle, idx, params.scheme == ui.ColorSchemeDark)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	return nil, ShowPreviewOutput{
		Index:       idx,
		Name:        info.Name,
		Location:    info.Location,
		ColorScheme: params.schemeName,
		CompileMS:   compileMS,
		Cached:      cached,
		HotPatched:  hotPatched,
	}, nil
}

func (st *state) handleRenderPreview(args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
	params, err := normalizeRenderParams(args.Width, args.Height, args.Scale, args.ColorScheme, args.Renderer, args.Fit, args.ColorSpace, args.At)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}

	wantsWindow := (args.ShowWindow || st.opts.AutoShowWindow) && st.opts.OnShowPreview != nil
	cb, compileMS, cached, err := st.resolveBundle(args.Files, args.DepFiles, args.Jobs, wantsWindow)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}
	idx, info, err := selectPreviewInfo(cb.previews, args.Name, args.Index)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}

	var entry *preview.Entry
	if cb.bundle != nil {
		entries := cb.bundle.Entries()
		if idx < len(entries) {
			entry = entries[idx]
		}
	}

	outPath := args.OutPath
	if outPath == "" {
		f, err := os.CreateTemp("", fmt.Sprintf("swiftpreview-%02d-*.png", idx))
		if err != nil {
			return nil, RenderPreviewOutput{}, fmt.Errorf("create temp png path: %w", err)
		}
		outPath = f.Name()
		_ = f.Close()
	} else {
		if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
			return nil, RenderPreviewOutput{}, fmt.Errorf("create output directory: %w", err)
		}
	}

	outcome, err := st.renderEntryPNG(cb.dylibPath, outPath, idx, info.Name, entry, params)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}
	pngBytes, err := os.ReadFile(outPath)
	if err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("read rendered png: %w", err)
	}
	lint := lintPNG(outPath)

	var windowShown, hotPatched bool
	if wantsWindow {
		hp, showErr := st.opts.OnShowPreview(cb.bundle, idx, params.scheme == ui.ColorSchemeDark)
		if showErr != nil {
			return nil, RenderPreviewOutput{}, showErr
		}
		windowShown = true
		hotPatched = hp
	}

	out := RenderPreviewOutput{
		Index:       idx,
		Name:        info.Name,
		Location:    info.Location,
		PNGPath:     outPath,
		Width:       outcome.width,
		Height:      outcome.height,
		Scale:       params.scale,
		ColorScheme: params.schemeName,
		ColorSpace:  outcome.colorSpace,
		CompileMS:   compileMS,
		RenderMS:    outcome.renderMS,
		Cached:      cached,
		WindowShown: windowShown,
		HotPatched:  hotPatched,
		VisualLint:  lint,
	}
	metaJSON, err := json.Marshal(out)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}
	res := &mcp.CallToolResult{
		Content: []mcp.Content{
			&mcp.TextContent{Text: string(metaJSON)},
			&mcp.ImageContent{Data: pngBytes, MIMEType: "image/png"},
		},
	}
	return res, out, nil
}

func (st *state) handleRenderAllPreviews(args RenderAllPreviewsInput) (*mcp.CallToolResult, RenderAllPreviewsOutput, error) {
	params, err := normalizeRenderParams(args.Width, args.Height, args.Scale, args.ColorScheme, args.Renderer, args.Fit, args.ColorSpace, args.At)
	if err != nil {
		return nil, RenderAllPreviewsOutput{}, err
	}
	cb, compileMS, cached, err := st.resolveBundle(args.Files, args.DepFiles, args.Jobs, false)
	if err != nil {
		return nil, RenderAllPreviewsOutput{}, err
	}

	outDir := args.OutDir
	if outDir == "" {
		dir, err := os.MkdirTemp("", "swiftpreview-all-*")
		if err != nil {
			return nil, RenderAllPreviewsOutput{}, fmt.Errorf("create output directory: %w", err)
		}
		outDir = dir
	} else if err := os.MkdirAll(outDir, 0o755); err != nil {
		return nil, RenderAllPreviewsOutput{}, fmt.Errorf("create output directory: %w", err)
	}

	var entries []*preview.Entry
	if cb.bundle != nil {
		entries = cb.bundle.Entries()
	}

	results := make([]RenderedPreview, 0, len(cb.previews))
	for i, info := range cb.previews {
		var entry *preview.Entry
		if i < len(entries) {
			entry = entries[i]
		}
		fileName := fmt.Sprintf("%02d-%s.png", i, sanitizeFilename(info.Name))
		pngPath := filepath.Join(outDir, fileName)
		outcome, rErr := st.renderEntryPNG(cb.dylibPath, pngPath, i, info.Name, entry, params)
		item := RenderedPreview{
			Index:      i,
			Name:       info.Name,
			Location:   info.Location,
			PNGPath:    pngPath,
			Width:      outcome.width,
			Height:     outcome.height,
			ColorSpace: outcome.colorSpace,
			RenderMS:   outcome.renderMS,
		}
		if rErr != nil {
			item.Error = rErr.Error()
			item.PNGPath = ""
		} else {
			item.VisualLint = lintPNG(pngPath)
		}
		results = append(results, item)
	}

	return nil, RenderAllPreviewsOutput{
		CompileMS: compileMS,
		Cached:    cached,
		OutDir:    outDir,
		DylibPath: cb.dylibPath,
		Previews:  results,
	}, nil
}

func (st *state) handleEditAndRender(args EditAndRenderInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
	if strings.TrimSpace(args.File) == "" {
		return nil, RenderPreviewOutput{}, fmt.Errorf("file is required")
	}
	hasTarget := args.Target != ""
	hasContent := args.Content != ""
	if hasTarget && hasContent {
		return nil, RenderPreviewOutput{}, fmt.Errorf("specify either target/replacement or content, not both")
	}
	if !hasTarget && !hasContent {
		return nil, RenderPreviewOutput{}, fmt.Errorf("either target or content is required")
	}

	absFile, err := filepath.Abs(args.File)
	if err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("resolve %q: %w", args.File, err)
	}

	var mode os.FileMode = 0o644
	if info, statErr := os.Stat(absFile); statErr == nil {
		mode = info.Mode().Perm()
	}

	var nextContent []byte
	if hasTarget {
		origBytes, err := os.ReadFile(absFile)
		if err != nil {
			return nil, RenderPreviewOutput{}, fmt.Errorf("read %q: %w", args.File, err)
		}
		orig := string(origBytes)
		if !strings.Contains(orig, args.Target) {
			return nil, RenderPreviewOutput{}, fmt.Errorf("target text not found in %s; file was not modified", args.File)
		}
		nextContent = []byte(strings.ReplaceAll(orig, args.Target, args.Replacement))
	} else {
		nextContent = []byte(args.Content)
	}

	if err := writeFileAtomic(absFile, nextContent, mode); err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("write %q: %w", args.File, err)
	}

	compileFiles := make([]string, 0, len(args.Files)+1)
	if len(args.Files) == 0 {
		compileFiles = append(compileFiles, absFile)
	} else {
		seen := false
		for _, f := range args.Files {
			af, err := filepath.Abs(f)
			if err != nil {
				return nil, RenderPreviewOutput{}, fmt.Errorf("resolve %q: %w", f, err)
			}
			if af == absFile {
				seen = true
			}
			compileFiles = append(compileFiles, af)
		}
		if !seen {
			compileFiles = append(compileFiles, absFile)
		}
	}

	return st.handleRenderPreview(RenderPreviewInput{
		Files:       compileFiles,
		DepFiles:    args.DepFiles,
		Jobs:        args.Jobs,
		Name:        args.PreviewName,
		Index:       args.Index,
		Width:       args.Width,
		Height:      args.Height,
		Scale:       args.Scale,
		ColorScheme: args.ColorScheme,
		Renderer:    args.Renderer,
		Fit:         args.Fit,
		ColorSpace:  args.ColorSpace,
		At:          args.At,
		OutPath:     args.OutPath,
		ShowWindow:  args.ShowWindow,
	})
}

type renderParams struct {
	width      float64
	height     float64
	scale      float64
	schemeName string
	scheme     ui.ColorScheme
	renderer   string
	fit        bool
	colorSpace string
	wait       time.Duration
}

type renderOutcome struct {
	width      float64
	height     float64
	colorSpace string
	renderMS   int64
}

type renderDylibWorkerResult struct {
	Width       float64 `json:"width"`
	Height      float64 `json:"height"`
	PixelWidth  int     `json:"pixel_width"`
	PixelHeight int     `json:"pixel_height"`
	ColorSpace  string  `json:"color_space"`
}

func (st *state) renderEntryPNG(dylibPath, outPath string, index int, previewName string, entry *preview.Entry, params renderParams) (renderOutcome, error) {
	start := time.Now()
	if st.opts.RenderWorkerExe != "" && dylibPath != "" {
		timeout := 30*time.Second + params.wait
		ctx, cancel := context.WithTimeout(context.Background(), timeout)
		defer cancel()

		baseArgs := []string{
			"_render-dylib",
			"-dylib", dylibPath,
			"-index", strconv.Itoa(index),
			"-width", strconv.FormatFloat(params.width, 'f', -1, 64),
			"-height", strconv.FormatFloat(params.height, 'f', -1, 64),
			"-scale", strconv.FormatFloat(params.scale, 'f', -1, 64),
			"-scheme", params.schemeName,
			"-out", outPath,
		}
		fullArgs := append(append([]string(nil), baseArgs...),
			"-renderer", params.renderer,
			"-color-space", params.colorSpace,
			"-json",
		)
		if params.fit {
			fullArgs = append(fullArgs, "-fit")
		}
		if params.wait > 0 {
			fullArgs = append(fullArgs, "-wait", params.wait.String())
		}

		stdoutBuf, stderrBuf, err := runWorkerCmd(ctx, st.opts.RenderWorkerExe, fullArgs)
		if err != nil && strings.Contains(stderrBuf, "flag provided but not defined") {
			// Fall back to base flags when running against an older swiftpreview binary.
			stdoutBuf, stderrBuf, err = runWorkerCmd(ctx, st.opts.RenderWorkerExe, baseArgs)
			elapsedMS := time.Since(start).Milliseconds()
			if err != nil {
				return renderOutcome{renderMS: elapsedMS}, formatWorkerRenderErr(previewName, err, stderrBuf, stdoutBuf)
			}
			return renderOutcome{
				width:      params.width,
				height:     params.height,
				colorSpace: params.colorSpace,
				renderMS:   elapsedMS,
			}, nil
		}

		elapsedMS := time.Since(start).Milliseconds()
		if err != nil {
			return renderOutcome{renderMS: elapsedMS}, formatWorkerRenderErr(previewName, err, stderrBuf, stdoutBuf)
		}

		outcome := renderOutcome{
			width:      params.width,
			height:     params.height,
			colorSpace: params.colorSpace,
			renderMS:   elapsedMS,
		}
		if trimmed := strings.TrimSpace(stdoutBuf); trimmed != "" {
			var parsed renderDylibWorkerResult
			if jsonErr := json.Unmarshal([]byte(trimmed), &parsed); jsonErr == nil {
				if parsed.Width > 0 {
					outcome.width = parsed.Width
				}
				if parsed.Height > 0 {
					outcome.height = parsed.Height
				}
				if parsed.ColorSpace != "" {
					outcome.colorSpace = parsed.ColorSpace
				}
			}
		}
		return outcome, nil
	}

	if entry == nil {
		return renderOutcome{}, fmt.Errorf("render %q: preview bundle is not loaded in-process", previewName)
	}

	if params.renderer == "hosting" {
		var res ui.RenderResult
		var renderErr error
		st.runOnMain(func() {
			res, renderErr = ui.RenderHostingPNG(outPath, entry.View().ColorScheme(params.scheme), ui.RenderOptions{
				Width:      params.width,
				Height:     params.height,
				Scale:      params.scale,
				Fit:        params.fit,
				ColorSpace: params.colorSpace,
				Wait:       params.wait,
				Dark:       params.scheme == ui.ColorSchemeDark,
			})
		})
		elapsedMS := time.Since(start).Milliseconds()
		if renderErr != nil {
			return renderOutcome{renderMS: elapsedMS}, fmt.Errorf("render %q: %w", previewName, renderErr)
		}
		outW := res.Width
		if outW <= 0 {
			outW = params.width
		}
		outH := res.Height
		if outH <= 0 {
			outH = params.height
		}
		cs := res.ColorSpace
		if cs == "" {
			cs = params.colorSpace
		}
		return renderOutcome{
			width:      outW,
			height:     outH,
			colorSpace: cs,
			renderMS:   elapsedMS,
		}, nil
	}

	var renderErr error
	st.runOnMain(func() {
		renderErr = ui.RenderPNG(outPath, entry.View().ColorScheme(params.scheme), params.width, params.height, params.scale)
	})
	elapsedMS := time.Since(start).Milliseconds()
	if renderErr != nil {
		return renderOutcome{renderMS: elapsedMS}, fmt.Errorf("render %q: %w", previewName, renderErr)
	}
	return renderOutcome{
		width:      params.width,
		height:     params.height,
		colorSpace: "srgb",
		renderMS:   elapsedMS,
	}, nil
}

func runWorkerCmd(ctx context.Context, exe string, args []string) (stdout, stderr string, err error) {
	cmd := exec.CommandContext(ctx, exe, args...)
	var outBuf, errBuf bytes.Buffer
	cmd.Stdout = &outBuf
	cmd.Stderr = &errBuf
	err = cmd.Run()
	return outBuf.String(), errBuf.String(), err
}

func formatWorkerRenderErr(previewName string, err error, stderrStr, stdoutStr string) error {
	detail := strings.TrimSpace(stderrStr)
	if detail == "" {
		detail = strings.TrimSpace(stdoutStr)
	}
	if detail != "" {
		return fmt.Errorf("render %q failed in worker (%v): %s", previewName, err, detail)
	}
	return fmt.Errorf("render %q crashed in worker (%v) — SwiftUI/Swift Charts may have hit a runtime trap (for example, a 0 or negative value on a .log chart scale)", previewName, err)
}

func selectPreviewInfo(previews []PreviewInfo, name string, index int) (int, PreviewInfo, error) {
	if len(previews) == 0 {
		return 0, PreviewInfo{}, fmt.Errorf("no #Preview blocks found")
	}
	if name != "" {
		for i, p := range previews {
			if p.Name == name {
				return i, p, nil
			}
		}
		names := make([]string, len(previews))
		for i, p := range previews {
			names[i] = p.Name
		}
		return 0, PreviewInfo{}, fmt.Errorf("preview %q not found (available: %s)", name, strings.Join(names, ", "))
	}
	if index < 0 || index >= len(previews) {
		return 0, PreviewInfo{}, fmt.Errorf("preview index %d out of range (0..%d)", index, len(previews)-1)
	}
	return index, previews[index], nil
}

func normalizeRenderParams(width, height, scale float64, colorScheme, renderer string, fit bool, colorSpace, at string) (renderParams, error) {
	w := width
	if w <= 0 {
		w = defaultWidth
	}
	h := height
	if h <= 0 {
		h = defaultHeight
	}
	sc := scale
	if sc <= 0 {
		sc = defaultScale
	}
	schemeName := strings.ToLower(strings.TrimSpace(colorScheme))
	if schemeName == "" {
		schemeName = defaultColorScheme
	}
	var scheme ui.ColorScheme
	switch schemeName {
	case "dark":
		scheme = ui.ColorSchemeDark
	case "light":
		scheme = ui.ColorSchemeLight
	default:
		return renderParams{}, fmt.Errorf("invalid color_scheme %q: must be \"dark\" or \"light\"", colorScheme)
	}

	rend := strings.ToLower(strings.TrimSpace(renderer))
	if rend == "" {
		rend = defaultRenderer
	}
	switch rend {
	case "hosting", "imagerenderer":
	default:
		return renderParams{}, fmt.Errorf("invalid renderer %q: must be \"hosting\" or \"imagerenderer\"", renderer)
	}

	cs := strings.ToLower(strings.TrimSpace(colorSpace))
	if cs == "" {
		cs = defaultColorSpace
	}
	switch cs {
	case "p3", "display-p3":
		cs = "p3"
	case "srgb":
	default:
		return renderParams{}, fmt.Errorf("invalid color_space %q: must be \"p3\" or \"srgb\"", colorSpace)
	}

	var wait time.Duration
	if strings.TrimSpace(at) != "" {
		d, err := time.ParseDuration(strings.TrimSpace(at))
		if err != nil {
			return renderParams{}, fmt.Errorf("invalid at duration %q: %w", at, err)
		}
		if d < 0 {
			return renderParams{}, fmt.Errorf("invalid at duration %q: must be non-negative", at)
		}
		wait = d
	}

	return renderParams{
		width:      w,
		height:     h,
		scale:      sc,
		schemeName: schemeName,
		scheme:     scheme,
		renderer:   rend,
		fit:        fit,
		colorSpace: cs,
		wait:       wait,
	}, nil
}

func writeFileAtomic(path string, data []byte, mode os.FileMode) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".swiftpreview-edit-*.tmp")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Chmod(mode); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmpName, path); err != nil {
		return err
	}
	cleanup = false
	return nil
}

func sanitizeFilename(name string) string {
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
