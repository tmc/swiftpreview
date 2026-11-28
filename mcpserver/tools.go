//go:build darwin && arm64

package mcpserver

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/skills"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

const (
	defaultWidth       = 640.0
	defaultHeight      = 480.0
	defaultScale       = 2.0
	defaultColorScheme = "dark"
)

// SkillInfo describes an embedded skill exposed by list_skills.
type SkillInfo struct {
	Name        string `json:"name"`
	PromptName  string `json:"prompt_name"`
	URI         string `json:"uri"`
	Description string `json:"description"`
}

// ListSkillsOutput is the structured output of list_skills.
type ListSkillsOutput struct {
	Skills []SkillInfo `json:"skills"`
}

// GetSkillInput is the input schema for get_skill.
type GetSkillInput struct {
	Name string `json:"name" jsonschema:"Skill name (e.g. preview-rules or preview_rules)"`
}

// GetSkillOutput is the structured output of get_skill.
type GetSkillOutput struct {
	Name        string `json:"name"`
	PromptName  string `json:"prompt_name"`
	URI         string `json:"uri"`
	Description string `json:"description"`
	Content     string `json:"content"`
}

func (st *state) registerSkillTools(s *mcp.Server) {
	mcp.AddTool(s, &mcp.Tool{
		Name:        "list_skills",
		Title:       "List Skills",
		Description: "List all baked-in SwiftUI preview, Swift, and Swift Charts skill guides.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, _ struct{}) (*mcp.CallToolResult, ListSkillsOutput, error) {
		catalog := skills.Catalog()
		out := ListSkillsOutput{Skills: make([]SkillInfo, 0, len(catalog))}
		for _, sk := range catalog {
			out.Skills = append(out.Skills, SkillInfo{
				Name:        sk.Name,
				PromptName:  skillPromptName(sk.Name),
				URI:         skillURI(sk.Name),
				Description: sk.Description,
			})
		}
		return nil, out, nil
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "get_skill",
		Title:       "Get Skill",
		Description: "Read the full markdown contents of a baked-in skill by name.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args GetSkillInput) (*mcp.CallToolResult, GetSkillOutput, error) {
		name := strings.TrimSpace(args.Name)
		if name == "" {
			return nil, GetSkillOutput{}, fmt.Errorf("skill name is required")
		}
		canonical := resolveSkillName(name)
		content, err := skills.Read(canonical)
		if err != nil {
			return nil, GetSkillOutput{}, err
		}
		desc := ""
		for _, sk := range skills.Catalog() {
			if sk.Name == canonical {
				desc = sk.Description
				break
			}
		}
		return nil, GetSkillOutput{
			Name:        canonical,
			PromptName:  skillPromptName(canonical),
			URI:         skillURI(canonical),
			Description: desc,
			Content:     content,
		}, nil
	})
}

func resolveSkillName(name string) string {
	trimmed := strings.TrimSuffix(strings.TrimSpace(name), ".md")
	if _, err := skills.Read(trimmed); err == nil {
		return trimmed
	}
	dashed := strings.ReplaceAll(trimmed, "_", "-")
	if _, err := skills.Read(dashed); err == nil {
		return dashed
	}
	return trimmed
}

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
	Files []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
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
	Name        string   `json:"name,omitempty" jsonschema:"Optional #Preview display name to render"`
	Index       int      `json:"index,omitempty" jsonschema:"0-based index of #Preview to render (default 0)"`
	Width       float64  `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height      float64  `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale       float64  `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme string   `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
	OutPath     string   `json:"out_path,omitempty" jsonschema:"Optional output PNG file path"`
	ShowWindow  bool     `json:"show_window,omitempty" jsonschema:"Also display/hot-reload this preview in the live macOS window (requires swiftpreview mcp -window)"`
}

// RenderPreviewOutput is the structured output of render_preview and edit_and_render.
type RenderPreviewOutput struct {
	Index       int     `json:"index"`
	Name        string  `json:"name"`
	Location    string  `json:"location"`
	PNGPath     string  `json:"png_path"`
	Width       float64 `json:"width"`
	Height      float64 `json:"height"`
	Scale       float64 `json:"scale"`
	ColorScheme string  `json:"color_scheme"`
	CompileMS   int64   `json:"compile_ms"`
	RenderMS    int64   `json:"render_ms"`
	Cached      bool    `json:"cached,omitempty"`
	WindowShown bool    `json:"window_shown,omitempty"`
	HotPatched  bool    `json:"hot_patched,omitempty"`
}

// ShowPreviewInput is the input schema for show_preview.
type ShowPreviewInput struct {
	Files       []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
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
	OutDir      string   `json:"out_dir,omitempty" jsonschema:"Optional output directory for rendered PNGs"`
	Width       float64  `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height      float64  `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale       float64  `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme string   `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
}

// RenderedPreview describes one PNG produced by render_all_previews.
type RenderedPreview struct {
	Index    int     `json:"index"`
	Name     string  `json:"name"`
	Location string  `json:"location"`
	PNGPath  string  `json:"png_path"`
	Width    float64 `json:"width"`
	Height   float64 `json:"height"`
	RenderMS int64   `json:"render_ms"`
	Error    string  `json:"error,omitempty"`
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
	Target      string   `json:"target,omitempty" jsonschema:"Exact substring in file to replace (use target+replacement or content)"`
	Replacement string   `json:"replacement,omitempty" jsonschema:"Replacement text for target"`
	Content     string   `json:"content,omitempty" jsonschema:"Full replacement content for file (mutually exclusive with target)"`
	PreviewName string   `json:"preview_name,omitempty" jsonschema:"Optional #Preview display name to render"`
	Index       int      `json:"index,omitempty" jsonschema:"0-based index of #Preview to render (default 0)"`
	Width       float64  `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height      float64  `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale       float64  `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme string   `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
	OutPath     string   `json:"out_path,omitempty" jsonschema:"Optional output PNG file path"`
	ShowWindow  bool     `json:"show_window,omitempty" jsonschema:"Also display/hot-reload this preview in the live macOS window (requires swiftpreview mcp -window)"`
}

func (st *state) registerPreviewTools(s *mcp.Server) {
	mcp.AddTool(s, &mcp.Tool{
		Name:        "list_previews",
		Title:       "List Previews",
		Description: "Compile one or more .swift files and discover all SwiftUI #Preview entries.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args ListPreviewsInput) (*mcp.CallToolResult, ListPreviewsOutput, error) {
		b, compileMS, cached, err := st.loadBundle(args.Files)
		if err != nil {
			return nil, ListPreviewsOutput{}, err
		}
		entries := b.Entries()
		previews := make([]PreviewInfo, 0, len(entries))
		for i, e := range entries {
			previews = append(previews, PreviewInfo{
				Index:    i,
				Name:     e.Name,
				Location: e.Location(),
				FileID:   e.FileID,
				Line:     e.Line,
			})
		}
		return nil, ListPreviewsOutput{
			CompileMS: compileMS,
			Cached:    cached,
			DylibPath: b.DylibPath,
			Previews:  previews,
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
	b, compileMS, cached, err := st.loadBundle(args.Files)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	idx, entry, err := selectEntry(b.Entries(), args.Name, args.Index)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	_, _, _, schemeName, scheme, err := normalizeRenderParams(defaultWidth, defaultHeight, defaultScale, args.ColorScheme)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	hotPatched, err := st.opts.OnShowPreview(b, idx, scheme == ui.ColorSchemeDark)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	return nil, ShowPreviewOutput{
		Index:       idx,
		Name:        entry.Name,
		Location:    entry.Location(),
		ColorScheme: schemeName,
		CompileMS:   compileMS,
		Cached:      cached,
		HotPatched:  hotPatched,
	}, nil
}

func (st *state) handleRenderPreview(args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
	b, compileMS, cached, err := st.loadBundle(args.Files)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}
	idx, entry, err := selectEntry(b.Entries(), args.Name, args.Index)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}

	width, height, scale, schemeName, scheme, err := normalizeRenderParams(args.Width, args.Height, args.Scale, args.ColorScheme)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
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

	renderMS, err := st.renderEntryPNG(outPath, entry, width, height, scale, scheme)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}
	pngBytes, err := os.ReadFile(outPath)
	if err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("read rendered png: %w", err)
	}

	var windowShown, hotPatched bool
	if (args.ShowWindow || st.opts.AutoShowWindow) && st.opts.OnShowPreview != nil {
		hp, showErr := st.opts.OnShowPreview(b, idx, scheme == ui.ColorSchemeDark)
		if showErr != nil {
			return nil, RenderPreviewOutput{}, showErr
		}
		windowShown = true
		hotPatched = hp
	}

	out := RenderPreviewOutput{
		Index:       idx,
		Name:        entry.Name,
		Location:    entry.Location(),
		PNGPath:     outPath,
		Width:       width,
		Height:      height,
		Scale:       scale,
		ColorScheme: schemeName,
		CompileMS:   compileMS,
		RenderMS:    renderMS,
		Cached:      cached,
		WindowShown: windowShown,
		HotPatched:  hotPatched,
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
	b, compileMS, cached, err := st.loadBundle(args.Files)
	if err != nil {
		return nil, RenderAllPreviewsOutput{}, err
	}
	width, height, scale, _, scheme, err := normalizeRenderParams(args.Width, args.Height, args.Scale, args.ColorScheme)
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

	entries := b.Entries()
	results := make([]RenderedPreview, 0, len(entries))
	for i, e := range entries {
		fileName := fmt.Sprintf("%02d-%s.png", i, sanitizeFilename(e.Name))
		pngPath := filepath.Join(outDir, fileName)
		renderMS, rErr := st.renderEntryPNG(pngPath, e, width, height, scale, scheme)
		item := RenderedPreview{
			Index:    i,
			Name:     e.Name,
			Location: e.Location(),
			PNGPath:  pngPath,
			Width:    width,
			Height:   height,
			RenderMS: renderMS,
		}
		if rErr != nil {
			item.Error = rErr.Error()
			item.PNGPath = ""
		}
		results = append(results, item)
	}

	return nil, RenderAllPreviewsOutput{
		CompileMS: compileMS,
		Cached:    cached,
		OutDir:    outDir,
		DylibPath: b.DylibPath,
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
		Name:        args.PreviewName,
		Index:       args.Index,
		Width:       args.Width,
		Height:      args.Height,
		Scale:       args.Scale,
		ColorScheme: args.ColorScheme,
		OutPath:     args.OutPath,
		ShowWindow:  args.ShowWindow,
	})
}

func (st *state) renderEntryPNG(outPath string, entry *preview.Entry, width, height, scale float64, scheme ui.ColorScheme) (int64, error) {
	var renderErr error
	start := time.Now()
	st.runOnMain(func() {
		renderErr = ui.RenderPNG(outPath, entry.View().ColorScheme(scheme), width, height, scale)
	})
	elapsedMS := time.Since(start).Milliseconds()
	if renderErr != nil {
		return elapsedMS, fmt.Errorf("render %q: %w", entry.Name, renderErr)
	}
	return elapsedMS, nil
}

func selectEntry(entries []*preview.Entry, name string, index int) (int, *preview.Entry, error) {
	if len(entries) == 0 {
		return 0, nil, fmt.Errorf("no #Preview blocks found")
	}
	if name != "" {
		for i, e := range entries {
			if e.Name == name {
				return i, e, nil
			}
		}
		names := make([]string, len(entries))
		for i, e := range entries {
			names[i] = e.Name
		}
		return 0, nil, fmt.Errorf("preview %q not found (available: %s)", name, strings.Join(names, ", "))
	}
	if index < 0 || index >= len(entries) {
		return 0, nil, fmt.Errorf("preview index %d out of range (0..%d)", index, len(entries)-1)
	}
	return index, entries[index], nil
}

func normalizeRenderParams(width, height, scale float64, colorScheme string) (w, h, sc float64, schemeName string, scheme ui.ColorScheme, err error) {
	w = width
	if w <= 0 {
		w = defaultWidth
	}
	h = height
	if h <= 0 {
		h = defaultHeight
	}
	sc = scale
	if sc <= 0 {
		sc = defaultScale
	}
	schemeName = strings.ToLower(strings.TrimSpace(colorScheme))
	if schemeName == "" {
		schemeName = defaultColorScheme
	}
	switch schemeName {
	case "dark":
		scheme = ui.ColorSchemeDark
	case "light":
		scheme = ui.ColorSchemeLight
	default:
		return 0, 0, 0, "", 0, fmt.Errorf("invalid color_scheme %q: must be \"dark\" or \"light\"", colorScheme)
	}
	return w, h, sc, schemeName, scheme, nil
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
