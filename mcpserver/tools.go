//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/png"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/internal/visualoracle"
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

var alwaysLoadMeta = mcp.Meta{"anthropic/alwaysLoad": true}

// PreviewInfo describes one discovered #Preview block.
type PreviewInfo struct {
	Index                int     `json:"index"`
	BundleIndex          int     `json:"-"`
	Name                 string  `json:"name"`
	Location             string  `json:"location"`
	FileID               string  `json:"file_id"`
	Line                 int     `json:"line"`
	Layout               string  `json:"layout,omitempty"`
	FixedWidth           float64 `json:"fixed_width,omitempty"`
	FixedHeight          float64 `json:"fixed_height,omitempty"`
	PreferredColorScheme string  `json:"preferred_color_scheme,omitempty"`
}

// RenderedFrame describes per-frame timing and size metadata for frames renders.
type RenderedFrame struct {
	PNGPath           string  `json:"png_path"`
	RequestedOffsetMS int64   `json:"requested_offset_ms"`
	ActualOffsetMS    int64   `json:"actual_offset_ms"`
	Settled           bool    `json:"settled,omitempty"`
	Width             float64 `json:"width,omitempty"`
	Height            float64 `json:"height,omitempty"`
	FittingWidth      float64 `json:"fitting_width,omitempty"`
	FittingHeight     float64 `json:"fitting_height,omitempty"`
}

// ListPreviewsInput is the input schema for list_previews.
type ListPreviewsInput struct {
	Files            []string          `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles         []string          `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	MetalFiles       []string          `json:"metal_files,omitempty" jsonschema:"Optional .metal shader source files compiled into a companion default.metallib for ShaderLibrary and MTLDevice use"`
	VirtualFiles     map[string]string `json:"virtual_files,omitempty" jsonschema:"Optional unsaved in-memory Swift source overlays keyed by file path"`
	AutoSPM          *bool             `json:"auto_spm,omitempty" jsonschema:"Enable zero-config SwiftPM discovery (default true)"`
	IncludeDeps      bool              `json:"include_deps,omitempty" jsonschema:"Include #Preview blocks declared in dep_files / SPM siblings (default false)"`
	DisableHotPatch  *bool             `json:"disable_hot_patch,omitempty" jsonschema:"Disable live hot-patch compiler flags (default true for offscreen)"`
	Optimize         bool              `json:"optimize,omitempty" jsonschema:"Compile with -O instead of -Onone"`
	NoDebug          bool              `json:"no_debug,omitempty" jsonschema:"Omit -DDEBUG from the Swift compiler invocation"`
	SuppressWarnings bool              `json:"suppress_warnings,omitempty" jsonschema:"Pass -suppress-warnings to the Swift compiler"`
	DeploymentTarget string            `json:"deployment_target,omitempty" jsonschema:"Optional macOS deployment target (e.g. 15.0 or 26.0)"`
	WholeTarget      bool              `json:"whole_target,omitempty" jsonschema:"Compile all AutoSPM-discovered target files together as one module"`
	StackSize        int               `json:"stack_size,omitempty" jsonschema:"Optional render evaluation stack size in bytes"`
	Jobs             int               `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
}

// ListPreviewsOutput is the structured output of list_previews.
type ListPreviewsOutput struct {
	CompileMS int64         `json:"compile_ms"`
	Cached    bool          `json:"cached,omitempty"`
	DylibPath string        `json:"dylib_path"`
	Previews  []PreviewInfo `json:"previews"`
	Warnings  []string      `json:"warnings,omitempty"`
}

// RenderPreviewInput is the input schema for render_preview.
type RenderPreviewInput struct {
	Files                    []string             `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles                 []string             `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	MetalFiles               []string             `json:"metal_files,omitempty" jsonschema:"Optional .metal shader source files compiled into a companion default.metallib for ShaderLibrary and MTLDevice use"`
	VirtualFiles             map[string]string    `json:"virtual_files,omitempty" jsonschema:"Optional unsaved in-memory Swift source overlays keyed by file path"`
	AutoSPM                  *bool                `json:"auto_spm,omitempty" jsonschema:"Enable zero-config SwiftPM discovery (default true)"`
	IncludeDeps              bool                 `json:"include_deps,omitempty" jsonschema:"Include #Preview blocks declared in dep_files / SPM siblings (default false)"`
	DisableHotPatch          *bool                `json:"disable_hot_patch,omitempty" jsonschema:"Disable live hot-patch compiler flags (default true for offscreen, false when show_window is active)"`
	Optimize                 bool                 `json:"optimize,omitempty" jsonschema:"Compile with -O instead of -Onone"`
	NoDebug                  bool                 `json:"no_debug,omitempty" jsonschema:"Omit -DDEBUG from the Swift compiler invocation"`
	SuppressWarnings         bool                 `json:"suppress_warnings,omitempty" jsonschema:"Pass -suppress-warnings to the Swift compiler"`
	DeploymentTarget         string               `json:"deployment_target,omitempty" jsonschema:"Optional macOS deployment target (e.g. 15.0 or 26.0)"`
	WholeTarget              bool                 `json:"whole_target,omitempty" jsonschema:"Compile all AutoSPM-discovered target files together as one module"`
	StackSize                int                  `json:"stack_size,omitempty" jsonschema:"Optional render evaluation stack size in bytes"`
	Jobs                     int                  `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	Name                     string               `json:"name,omitempty" jsonschema:"Optional #Preview display name (exact, case-insensitive, slug, or unique substring)"`
	Index                    int                  `json:"index,omitempty" jsonschema:"0-based index of #Preview to render (default 0, counted per target file unless include_deps is true)"`
	Width                    float64              `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height                   float64              `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale                    float64              `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme              string               `json:"color_scheme,omitempty" jsonschema:"Appearance: auto (default, honors .preferredColorScheme else dark), dark, or light"`
	Renderer                 string               `json:"renderer,omitempty" jsonschema:"Offscreen renderer: hosting (default, supports AppKit controls and ScrollView) or imagerenderer"`
	CaptureMode              string               `json:"capture_mode,omitempty" jsonschema:"Hosting capture mode: hosting (default), layer, or window (composites AppKit selection materials, segmented pickers, and Metal/Chart3D)"`
	IncludeWindowChrome      bool                 `json:"include_window_chrome,omitempty" jsonschema:"Host in a titled NSWindow and capture titlebar, .navigationTitle, and toolbar chrome"`
	Settle                   string               `json:"settle,omitempty" jsonschema:"Optional max duration to poll until consecutive frames converge (e.g. 500ms)"`
	DisableAnimations        bool                 `json:"disable_animations,omitempty" jsonschema:"Disable implicit Core Animation / AppKit animations during capture"`
	InactiveWindow           bool                 `json:"inactive_window,omitempty" jsonschema:"Render with inactive offscreen window appearance instead of active key appearance"`
	TransparentBackground    bool                 `json:"transparent_background,omitempty" jsonschema:"Render with a transparent background (alpha=0 outside SwiftUI content bounds)"`
	Fit                      bool                 `json:"fit,omitempty" jsonschema:"Auto-fit output dimensions to the view's intrinsic fittingSize"`
	ColorSpace               string               `json:"color_space,omitempty" jsonschema:"Output ICC color space: p3 (default, Display-P3) or srgb"`
	At                       string               `json:"at,omitempty" jsonschema:"Optional wait duration before snapshot (for example 0.5s or 250ms)"`
	Frames                   []string             `json:"frames,omitempty" jsonschema:"Optional animation timestamp offsets to capture from a single offscreen window (for example [\"0.08s\", \"0.51s\", \"0.94s\"])"`
	Actions                  []PreviewActionInput `json:"actions,omitempty" jsonschema:"Optional scripted headless interaction reel (snapshot, click, drag, wait)"`
	Variants                 []string             `json:"variants,omitempty" jsonschema:"Optional variant matrix (e.g. [\"light\", \"dark\", \"large\"]) stitched into a labeled contact sheet"`
	ReferencePNG             string               `json:"reference_png,omitempty" jsonschema:"Optional reference PNG path to diff against using visualoracle"`
	Audit                    bool                 `json:"audit,omitempty" jsonschema:"Run WCAG/HIG visualoracle audit (blank, placeholders, contrast, hit targets, overlap, clipping)"`
	Assert                   []string             `json:"assert,omitempty" jsonschema:"Optional declarative visual assertions (e.g. 'not_blank', 'no_placeholders', 'contrast >= 4.5', 'ssim >= 0.98')"`
	SpatialGraph             bool                 `json:"spatial_graph,omitempty" jsonschema:"Return a compact spatial layout summary of accessibility elements"`
	ProfileGraph             bool                 `json:"profile_graph,omitempty" jsonschema:"Sample AttributeGraph counters around the render pass"`
	ImagePolicy              string               `json:"image_policy,omitempty" jsonschema:"Image return policy: always (default), on_fail, or never"`
	ExportFormat             string               `json:"export_format,omitempty" jsonschema:"Output format: png (default), pdf (vector PDF), or apng (animated PNG for frames/actions)"`
	GalleryTile              string               `json:"gallery_tile,omitempty" jsonschema:"Optional tile ID to upsert into a running swiftpreview gallery (defaults to auto-publish when gallery is running; pass 'none' to opt out)"`
	AgentID                  string               `json:"agent_id,omitempty" jsonschema:"Optional swarm agent identity shown on gallery tiles, ghost cursors, and the Active Agents sidebar"`
	Backend                  string               `json:"backend,omitempty" jsonschema:"Render backend: direct (default) or xcode (opt-in xcrun mcpbridge passthrough)"`
	IncludeAccessibilityTree bool                 `json:"include_accessibility_tree,omitempty" jsonschema:"Include the live offscreen NSAccessibility tree in the response"`
	IncludeViewHierarchy     bool                 `json:"include_view_hierarchy,omitempty" jsonschema:"Include the live offscreen NSView subview hierarchy in the response"`
	AccessibilityMode        bool                 `json:"accessibility_mode,omitempty" jsonschema:"Enable accessibility mode (high-contrast appearance) and capture the accessibility tree"`
	IncludeAnnotations       bool                 `json:"include_annotations,omitempty" jsonschema:"Attach live human click/marquee annotations from swiftpreview-annotations.json"`
	OutPath                  string               `json:"out_path,omitempty" jsonschema:"Optional output file path"`
	ShowWindow               bool                 `json:"show_window,omitempty" jsonschema:"Also display/hot-reload this preview in the live macOS window (requires swiftpreview mcp -window)"`
}

// RenderPreviewOutput is the structured output of render_preview and edit_and_render.
type RenderPreviewOutput struct {
	Index             int                            `json:"index"`
	Name              string                         `json:"name"`
	Location          string                         `json:"location"`
	PNGPath           string                         `json:"png_path"`
	FramePaths        []string                       `json:"frame_paths,omitempty"`
	Frames            []RenderedFrame                `json:"frames,omitempty"`
	ExportFormat      string                         `json:"export_format,omitempty"`
	ExportPath        string                         `json:"export_path,omitempty"`
	ContactSheetPath  string                         `json:"contact_sheet_path,omitempty"`
	AppliedOverrides  []string                       `json:"applied_overrides,omitempty"`
	Width             float64                        `json:"width"`
	Height            float64                        `json:"height"`
	FittingWidth      float64                        `json:"fitting_width,omitempty"`
	FittingHeight     float64                        `json:"fitting_height,omitempty"`
	Scale             float64                        `json:"scale"`
	ColorScheme       string                         `json:"color_scheme"`
	ColorSchemeUsed   string                         `json:"color_scheme_used,omitempty"`
	ColorSpace        string                         `json:"color_space,omitempty"`
	CaptureModeUsed   string                         `json:"capture_mode_used,omitempty"`
	RequestedOffsetMS int64                          `json:"requested_offset_ms,omitempty"`
	ActualOffsetMS    int64                          `json:"actual_offset_ms,omitempty"`
	Settled           bool                           `json:"settled,omitempty"`
	CompileMS         int64                          `json:"compile_ms"`
	RenderMS          int64                          `json:"render_ms"`
	Cached            bool                           `json:"cached,omitempty"`
	WindowShown       bool                           `json:"window_shown,omitempty"`
	HotPatched        bool                           `json:"hot_patched,omitempty"`
	GalleryPublished  bool                           `json:"gallery_published,omitempty"`
	Backend           string                         `json:"backend,omitempty"`
	AccessibilityTree string                         `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string                         `json:"view_hierarchy,omitempty"`
	SpatialGraph      string                         `json:"spatial_graph,omitempty"`
	GraphProfile      *ui.GraphProfile               `json:"graph_profile,omitempty"`
	VisualLint        *VisualLintReport              `json:"visual_lint,omitempty"`
	Audit             *visualoracle.AuditReport      `json:"audit,omitempty"`
	Diff              *visualoracle.DiffReport       `json:"diff,omitempty"`
	HeatmapPath       string                         `json:"heatmap_path,omitempty"`
	Assertions        []visualoracle.AssertionResult `json:"assertions,omitempty"`
	AssertionsPassed  *bool                          `json:"assertions_passed,omitempty"`
	Annotations       []HumanAnnotation              `json:"annotations,omitempty"`
	Warnings          []string                       `json:"warnings,omitempty"`
}

// ShowPreviewInput is the input schema for show_preview.
type ShowPreviewInput struct {
	Files         []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles      []string `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	MetalFiles    []string `json:"metal_files,omitempty" jsonschema:"Optional .metal shader source files compiled into a companion default.metallib for ShaderLibrary and MTLDevice use"`
	IncludeDeps   bool     `json:"include_deps,omitempty" jsonschema:"Include #Preview blocks declared in dep_files / SPM siblings (default false)"`
	Jobs          int      `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	Name          string   `json:"name,omitempty" jsonschema:"Optional #Preview display name to show"`
	Index         int      `json:"index,omitempty" jsonschema:"0-based index of #Preview to show (default 0)"`
	ColorScheme   string   `json:"color_scheme,omitempty" jsonschema:"Appearance: auto (default, honors .preferredColorScheme else dark), dark, or light"`
	Width         float64  `json:"width,omitempty" jsonschema:"Optional preferred window width in points"`
	Height        float64  `json:"height,omitempty" jsonschema:"Optional preferred window height in points"`
	GallerySocket string   `json:"gallery_socket,omitempty" jsonschema:"Optional Unix socket path of a running swiftpreview show or gallery window"`
}

// ShowPreviewOutput is the structured output of show_preview.
type ShowPreviewOutput struct {
	Index           int      `json:"index"`
	Name            string   `json:"name"`
	Location        string   `json:"location"`
	ColorScheme     string   `json:"color_scheme"`
	ColorSchemeUsed string   `json:"color_scheme_used,omitempty"`
	Width           float64  `json:"width,omitempty"`
	Height          float64  `json:"height,omitempty"`
	CompileMS       int64    `json:"compile_ms"`
	Cached          bool     `json:"cached,omitempty"`
	HotPatched      bool     `json:"hot_patched,omitempty"`
	PID             int      `json:"pid,omitempty"`
	Socket          string   `json:"socket,omitempty"`
	AttachedVia     string   `json:"attached_via,omitempty"`
	Warnings        []string `json:"warnings,omitempty"`
}

// RenderAllPreviewsInput is the input schema for render_all_previews.
type RenderAllPreviewsInput struct {
	Files               []string `json:"files" jsonschema:"Paths to one or more .swift source files"`
	DepFiles            []string `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	MetalFiles          []string `json:"metal_files,omitempty" jsonschema:"Optional .metal shader source files compiled into a companion default.metallib for ShaderLibrary and MTLDevice use"`
	AutoSPM             *bool    `json:"auto_spm,omitempty" jsonschema:"Enable zero-config SwiftPM discovery (default true)"`
	IncludeDeps         bool     `json:"include_deps,omitempty" jsonschema:"Include #Preview blocks declared in dep_files / SPM siblings (default false)"`
	DisableHotPatch     *bool    `json:"disable_hot_patch,omitempty" jsonschema:"Disable live hot-patch compiler flags (default true for offscreen)"`
	Optimize            bool     `json:"optimize,omitempty" jsonschema:"Compile with -O instead of -Onone"`
	NoDebug             bool     `json:"no_debug,omitempty" jsonschema:"Omit -DDEBUG from the Swift compiler invocation"`
	SuppressWarnings    bool     `json:"suppress_warnings,omitempty" jsonschema:"Pass -suppress-warnings to the Swift compiler"`
	DeploymentTarget    string   `json:"deployment_target,omitempty" jsonschema:"Optional macOS deployment target (e.g. 15.0 or 26.0)"`
	WholeTarget         bool     `json:"whole_target,omitempty" jsonschema:"Compile all AutoSPM-discovered target files together as one module"`
	StackSize           int      `json:"stack_size,omitempty" jsonschema:"Optional render evaluation stack size in bytes"`
	Jobs                int      `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	OutDir              string   `json:"out_dir,omitempty" jsonschema:"Optional output directory for rendered PNGs"`
	Width               float64  `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height              float64  `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale               float64  `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme         string   `json:"color_scheme,omitempty" jsonschema:"Appearance: auto (default, honors .preferredColorScheme else dark), dark, or light"`
	Renderer            string   `json:"renderer,omitempty" jsonschema:"Offscreen renderer: hosting (default, supports AppKit controls and ScrollView) or imagerenderer"`
	CaptureMode         string   `json:"capture_mode,omitempty" jsonschema:"Hosting capture mode: hosting (default), layer, or window"`
	IncludeWindowChrome bool     `json:"include_window_chrome,omitempty" jsonschema:"Host in a titled NSWindow and capture titlebar, .navigationTitle, and toolbar chrome"`
	Settle              string   `json:"settle,omitempty" jsonschema:"Optional max duration to poll until consecutive frames converge (e.g. 500ms)"`
	DisableAnimations     bool     `json:"disable_animations,omitempty" jsonschema:"Disable implicit Core Animation / AppKit animations during capture"`
	InactiveWindow        bool     `json:"inactive_window,omitempty" jsonschema:"Render with inactive offscreen window appearance"`
	TransparentBackground bool     `json:"transparent_background,omitempty" jsonschema:"Render with a transparent background (alpha=0 outside SwiftUI content bounds)"`
	Fit                   bool     `json:"fit,omitempty" jsonschema:"Auto-fit output dimensions to each view's intrinsic fittingSize"`
	ColorSpace          string   `json:"color_space,omitempty" jsonschema:"Output ICC color space: p3 (default, Display-P3) or srgb"`
	At                  string   `json:"at,omitempty" jsonschema:"Optional wait duration before snapshot (for example 0.5s or 250ms)"`
	GalleryTile         string   `json:"gallery_tile,omitempty" jsonschema:"Optional tile ID prefix for gallery publishing (tile IDs become <prefix>-<file-stem>-<name-slug>)"`
	AgentID             string   `json:"agent_id,omitempty" jsonschema:"Optional swarm agent identity shown on gallery tiles"`
}

// RenderedPreview describes one PNG produced by render_all_previews.
type RenderedPreview struct {
	Index            int               `json:"index"`
	Name             string            `json:"name"`
	Location         string            `json:"location"`
	PNGPath          string            `json:"png_path"`
	AppliedOverrides []string          `json:"applied_overrides,omitempty"`
	Width            float64           `json:"width"`
	Height           float64           `json:"height"`
	FittingWidth     float64           `json:"fitting_width,omitempty"`
	FittingHeight    float64           `json:"fitting_height,omitempty"`
	ColorSchemeUsed  string            `json:"color_scheme_used,omitempty"`
	ColorSpace       string            `json:"color_space,omitempty"`
	RenderMS         int64             `json:"render_ms"`
	Error            string            `json:"error,omitempty"`
	VisualLint       *VisualLintReport `json:"visual_lint,omitempty"`
}

// RenderAllPreviewsOutput is the structured output of render_all_previews.
type RenderAllPreviewsOutput struct {
	CompileMS int64             `json:"compile_ms"`
	Cached    bool              `json:"cached,omitempty"`
	OutDir    string            `json:"out_dir"`
	DylibPath string            `json:"dylib_path"`
	Previews  []RenderedPreview `json:"previews"`
	Warnings  []string          `json:"warnings,omitempty"`
}

// EditAndRenderInput is the input schema for edit_and_render.
type EditAndRenderInput struct {
	File                     string               `json:"file" jsonschema:"Path to the .swift file to edit"`
	Files                    []string             `json:"files,omitempty" jsonschema:"Optional full list of .swift files to compile together (defaults to [file])"`
	DepFiles                 []string             `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files precompiled and cached separately for fast incremental builds"`
	MetalFiles               []string             `json:"metal_files,omitempty" jsonschema:"Optional .metal shader source files compiled into a companion default.metallib for ShaderLibrary and MTLDevice use"`
	VirtualFiles             map[string]string    `json:"virtual_files,omitempty" jsonschema:"Optional unsaved in-memory Swift source overlays keyed by file path"`
	AutoSPM                  *bool                `json:"auto_spm,omitempty" jsonschema:"Enable zero-config SwiftPM discovery (default true)"`
	IncludeDeps              bool                 `json:"include_deps,omitempty" jsonschema:"Include #Preview blocks declared in dep_files / SPM siblings (default false)"`
	DisableHotPatch          *bool                `json:"disable_hot_patch,omitempty" jsonschema:"Disable live hot-patch compiler flags (default true for offscreen, false when show_window is active)"`
	Optimize                 bool                 `json:"optimize,omitempty" jsonschema:"Compile with -O instead of -Onone"`
	NoDebug                  bool                 `json:"no_debug,omitempty" jsonschema:"Omit -DDEBUG from the Swift compiler invocation"`
	SuppressWarnings         bool                 `json:"suppress_warnings,omitempty" jsonschema:"Pass -suppress-warnings to the Swift compiler"`
	DeploymentTarget         string               `json:"deployment_target,omitempty" jsonschema:"Optional macOS deployment target (e.g. 15.0 or 26.0)"`
	WholeTarget              bool                 `json:"whole_target,omitempty" jsonschema:"Compile all AutoSPM-discovered target files together as one module"`
	StackSize                int                  `json:"stack_size,omitempty" jsonschema:"Optional render evaluation stack size in bytes"`
	Jobs                     int                  `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	Target                   string               `json:"target,omitempty" jsonschema:"Exact substring in file to replace (use target+replacement or content)"`
	Replacement              string               `json:"replacement,omitempty" jsonschema:"Replacement text for target"`
	Content                  string               `json:"content,omitempty" jsonschema:"Full replacement content for file (mutually exclusive with target)"`
	RollbackOnError          bool                 `json:"rollback_on_error,omitempty" jsonschema:"Restore original file contents if compilation or rendering fails"`
	PreviewName              string               `json:"preview_name,omitempty" jsonschema:"Optional #Preview display name to render"`
	Index                    int                  `json:"index,omitempty" jsonschema:"0-based index of #Preview to render (default 0)"`
	Width                    float64              `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height                   float64              `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale                    float64              `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme              string               `json:"color_scheme,omitempty" jsonschema:"Appearance: auto (default, honors .preferredColorScheme else dark), dark, or light"`
	Renderer                 string               `json:"renderer,omitempty" jsonschema:"Offscreen renderer: hosting (default, supports AppKit controls and ScrollView) or imagerenderer"`
	CaptureMode              string               `json:"capture_mode,omitempty" jsonschema:"Hosting capture mode: hosting (default), layer, or window"`
	IncludeWindowChrome      bool                 `json:"include_window_chrome,omitempty" jsonschema:"Host in a titled NSWindow and capture titlebar, .navigationTitle, and toolbar chrome"`
	Settle                   string               `json:"settle,omitempty" jsonschema:"Optional max duration to poll until consecutive frames converge (e.g. 500ms)"`
	DisableAnimations        bool                 `json:"disable_animations,omitempty" jsonschema:"Disable implicit Core Animation / AppKit animations during capture"`
	InactiveWindow           bool                 `json:"inactive_window,omitempty" jsonschema:"Render with inactive offscreen window appearance"`
	TransparentBackground    bool                 `json:"transparent_background,omitempty" jsonschema:"Render with a transparent background (alpha=0 outside SwiftUI content bounds)"`
	Fit                      bool                 `json:"fit,omitempty" jsonschema:"Auto-fit output dimensions to the view's intrinsic fittingSize"`
	ColorSpace               string               `json:"color_space,omitempty" jsonschema:"Output ICC color space: p3 (default, Display-P3) or srgb"`
	At                       string               `json:"at,omitempty" jsonschema:"Optional wait duration before snapshot (for example 0.5s or 250ms)"`
	Frames                   []string             `json:"frames,omitempty" jsonschema:"Optional animation timestamp offsets to capture from a single offscreen window (for example [\"0.08s\", \"0.51s\", \"0.94s\"])"`
	Actions                  []PreviewActionInput `json:"actions,omitempty" jsonschema:"Optional scripted headless interaction reel (snapshot, click, drag, wait)"`
	Variants                 []string             `json:"variants,omitempty" jsonschema:"Optional variant matrix (e.g. [\"light\", \"dark\", \"large\"]) stitched into a labeled contact sheet"`
	ReferencePNG             string               `json:"reference_png,omitempty" jsonschema:"Optional reference PNG path to diff against using visualoracle"`
	Audit                    bool                 `json:"audit,omitempty" jsonschema:"Run WCAG/HIG visualoracle audit"`
	Assert                   []string             `json:"assert,omitempty" jsonschema:"Optional declarative visual assertions"`
	SpatialGraph             bool                 `json:"spatial_graph,omitempty" jsonschema:"Return a compact spatial layout summary of accessibility elements"`
	ProfileGraph             bool                 `json:"profile_graph,omitempty" jsonschema:"Sample AttributeGraph counters around the render pass"`
	ImagePolicy              string               `json:"image_policy,omitempty" jsonschema:"Image return policy: always (default), on_fail, or never"`
	ExportFormat             string               `json:"export_format,omitempty" jsonschema:"Output format: png (default), pdf, or apng"`
	GalleryTile              string               `json:"gallery_tile,omitempty" jsonschema:"Optional tile ID to upsert into a running swiftpreview gallery (defaults to auto-publish when gallery is running; pass 'none' to opt out)"`
	AgentID                  string               `json:"agent_id,omitempty" jsonschema:"Optional swarm agent identity shown on gallery tiles, ghost cursors, and the Active Agents sidebar"`
	Backend                  string               `json:"backend,omitempty" jsonschema:"Render backend: direct (default) or xcode"`
	IncludeAccessibilityTree bool                 `json:"include_accessibility_tree,omitempty" jsonschema:"Include the live offscreen NSAccessibility tree in the response"`
	IncludeViewHierarchy     bool                 `json:"include_view_hierarchy,omitempty" jsonschema:"Include the live offscreen NSView subview hierarchy in the response"`
	AccessibilityMode        bool                 `json:"accessibility_mode,omitempty" jsonschema:"Enable accessibility mode (high-contrast appearance) and capture the accessibility tree"`
	IncludeAnnotations       bool                 `json:"include_annotations,omitempty" jsonschema:"Attach live human click/marquee annotations from swiftpreview-annotations.json"`
	OutPath                  string               `json:"out_path,omitempty" jsonschema:"Optional output file path"`
	ShowWindow               bool                 `json:"show_window,omitempty" jsonschema:"Also display/hot-reload this preview in the live macOS window (requires swiftpreview mcp -window)"`
}

func (st *state) registerPreviewTools(s *mcp.Server) {
	mcp.AddTool(s, &mcp.Tool{
		Name:        "list_previews",
		Title:       "List Previews",
		Description: "Compile one or more .swift files and discover all SwiftUI #Preview entries.",
		Meta:        alwaysLoadMeta,
	}, func(ctx context.Context, req *mcp.CallToolRequest, args ListPreviewsInput) (*mcp.CallToolResult, ListPreviewsOutput, error) {
		autoSPM := true
		if args.AutoSPM != nil {
			autoSPM = *args.AutoSPM
		}
		disableHotPatch := true
		if args.DisableHotPatch != nil {
			disableHotPatch = *args.DisableHotPatch
		}
		cb, compileMS, cached, err := st.resolveBundleWithOptions(ctx, args.Files, args.DepFiles, args.Jobs, false, bundleCompileOpts{
			MetalFiles:       args.MetalFiles,
			VirtualFiles:     args.VirtualFiles,
			AutoSPM:          autoSPM,
			DisableHotPatch:  disableHotPatch,
			NoDebug:          args.NoDebug,
			Optimize:         args.Optimize,
			SuppressWarnings: args.SuppressWarnings,
			DeploymentTarget: args.DeploymentTarget,
			WholeTarget:      args.WholeTarget,
			StackSize:        args.StackSize,
			Progress:         newProgressNotifier(req),
		})
		if err != nil {
			return nil, ListPreviewsOutput{}, err
		}
		visible := filterTargetPreviews(cb.previews, args.Files, args.DepFiles, args.IncludeDeps)
		warnings := duplicatePreviewWarnings(visible)
		return nil, ListPreviewsOutput{
			CompileMS: compileMS,
			Cached:    cached,
			DylibPath: cb.dylibPath,
			Previews:  visible,
			Warnings:  warnings,
		}, nil
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "render_preview",
		Title:       "Render Preview",
		Description: "Compile and render a selected SwiftUI #Preview to PNG/PDF/APNG, with optional variants contact sheets, WCAG/HIG audit, declarative assertions, perceptual diffing, interaction actions, graph profiling, gallery publishing, and inline image content.",
		Meta:        alwaysLoadMeta,
	}, func(ctx context.Context, req *mcp.CallToolRequest, args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
		return st.handleRenderPreviewWithProgress(ctx, newProgressNotifier(req), args)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "render_all_previews",
		Title:       "Render All Previews",
		Description: "Compile once and render every SwiftUI #Preview block in the given files to PNGs.",
		Meta:        alwaysLoadMeta,
	}, func(ctx context.Context, req *mcp.CallToolRequest, args RenderAllPreviewsInput) (*mcp.CallToolResult, RenderAllPreviewsOutput, error) {
		return st.handleRenderAllPreviews(ctx, newProgressNotifier(req), args)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "edit_and_render",
		Title:       "Edit and Render Preview",
		Description: "Atomically edit a .swift file (with optional rollback_on_error), compile immediately, and render the selected #Preview in one round-trip.",
		Meta:        alwaysLoadMeta,
	}, func(ctx context.Context, req *mcp.CallToolRequest, args EditAndRenderInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
		return st.handleEditAndRender(ctx, newProgressNotifier(req), args)
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "show_preview",
		Title:       "Show Live Preview Window",
		Description: "Compile and display (or hot-patch in place preserving @State) a #Preview in the live interactive macOS window, or attach via ctl to a running swiftpreview show/gallery window.",
		Meta:        alwaysLoadMeta,
	}, func(ctx context.Context, req *mcp.CallToolRequest, args ShowPreviewInput) (*mcp.CallToolResult, ShowPreviewOutput, error) {
		return st.handleShowPreview(ctx, newProgressNotifier(req), args)
	})
}

func (st *state) handleShowPreview(ctx context.Context, prog *progressNotifier, args ShowPreviewInput) (*mcp.CallToolResult, ShowPreviewOutput, error) {
	if _, err := validateColorScheme(args.ColorScheme); err != nil {
		return nil, ShowPreviewOutput{}, err
	}

	if st.opts.OnShowPreview != nil {
		cb, compileMS, cached, err := st.resolveBundleWithOptions(ctx, args.Files, args.DepFiles, args.Jobs, true, bundleCompileOpts{
			MetalFiles:      args.MetalFiles,
			AutoSPM:         true,
			DisableHotPatch: false,
			Progress:        prog,
		})
		if err != nil {
			return nil, ShowPreviewOutput{}, err
		}
		visible := filterTargetPreviews(cb.previews, args.Files, args.DepFiles, args.IncludeDeps)
		warnings := duplicatePreviewWarnings(visible)
		idx, info, err := selectPreviewInfo(visible, args.Name, args.Index)
		if err != nil {
			return nil, ShowPreviewOutput{}, err
		}
		schemeName, scheme := resolveColorScheme(args.ColorScheme, info.PreferredColorScheme)
		hotPatched, err := st.opts.OnShowPreview(cb.bundle, info.BundleIndex, scheme == ui.ColorSchemeDark)
		if err != nil {
			return nil, ShowPreviewOutput{}, err
		}
		w, h := args.Width, args.Height
		if w <= 0 && h <= 0 && info.Layout == "fixed" {
			w, h = info.FixedWidth, info.FixedHeight
		}
		return nil, ShowPreviewOutput{
			Index:           idx,
			Name:            info.Name,
			Location:        info.Location,
			ColorScheme:     schemeName,
			ColorSchemeUsed: schemeName,
			Width:           w,
			Height:          h,
			CompileMS:       compileMS,
			Cached:          cached,
			HotPatched:      hotPatched,
			PID:             os.Getpid(),
			AttachedVia:     "in_process",
			Warnings:        warnings,
		}, nil
	}

	// F1 & F2: Attach to an external running swiftpreview show or gallery window via ctl.
	sock, isGallery, status, ok := st.findLiveCtlTarget(args.GallerySocket)
	if !ok {
		return nil, ShowPreviewOutput{}, fmt.Errorf("live preview window is not enabled and no running swiftpreview show/gallery window was found; start with 'swiftpreview mcp -window', 'swiftpreview show', or 'swiftpreview gallery'")
	}

	cb, compileMS, cached, err := st.resolveBundleWithOptions(ctx, args.Files, args.DepFiles, args.Jobs, false, bundleCompileOpts{
		MetalFiles:      args.MetalFiles,
		AutoSPM:         true,
		DisableHotPatch: true,
		Progress:        prog,
	})
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	visible := filterTargetPreviews(cb.previews, args.Files, args.DepFiles, args.IncludeDeps)
	warnings := duplicatePreviewWarnings(visible)
	idx, info, err := selectPreviewInfo(visible, args.Name, args.Index)
	if err != nil {
		return nil, ShowPreviewOutput{}, err
	}
	schemeName, _ := resolveColorScheme(args.ColorScheme, info.PreferredColorScheme)
	w, h := args.Width, args.Height
	if w <= 0 && h <= 0 && info.Layout == "fixed" {
		w, h = info.FixedWidth, info.FixedHeight
	}

	fileForTile := ""
	if len(args.Files) > 0 {
		fileForTile = args.Files[0]
	}
	attachedVia := "ctl_window"
	if isGallery {
		attachedVia = "ctl_gallery"
		tileID := stableGalleryTileID("", fileForTile, info.Name)
		if _, uErr := sendGalleryCtlResp(sock, galleryCtlReq{
			Command: "tile_upsert",
			Tile: &galleryTilePayload{
				TileID:       tileID,
				AgentID:      resolveGalleryAgentID(""),
				Component:    info.Name,
				File:         fileForTile,
				DylibPath:    cb.dylibPath,
				PreviewIndex: info.BundleIndex,
				PreviewName:  info.Name,
				CompileMS:    compileMS,
				UpdatedAt:    time.Now().UTC(),
			},
		}); uErr != nil {
			return nil, ShowPreviewOutput{}, fmt.Errorf("attach gallery %s tile_upsert: %w", sock, uErr)
		}
		_, _ = sendGalleryCtlResp(sock, galleryCtlReq{Command: "select", Arg: tileID})
	} else {
		selectArg := info.Name
		if selectArg == "" {
			selectArg = strconv.Itoa(idx)
		}
		if _, sErr := sendGalleryCtlResp(sock, galleryCtlReq{Command: "select", Arg: selectArg}); sErr != nil {
			// Fall back to numeric index if the running show window doesn't match by name.
			if _, idxErr := sendGalleryCtlResp(sock, galleryCtlReq{Command: "select", Arg: strconv.Itoa(idx)}); idxErr != nil {
				return nil, ShowPreviewOutput{}, fmt.Errorf("attach window %s select: %w", sock, sErr)
			}
		}
		_, _ = sendGalleryCtlResp(sock, galleryCtlReq{Command: "scheme", Arg: schemeName})
	}

	return nil, ShowPreviewOutput{
		Index:           idx,
		Name:            info.Name,
		Location:        info.Location,
		ColorScheme:     schemeName,
		ColorSchemeUsed: schemeName,
		Width:           w,
		Height:          h,
		CompileMS:       compileMS,
		Cached:          cached,
		PID:             status.PID,
		Socket:          sock,
		AttachedVia:     attachedVia,
		Warnings:        warnings,
	}, nil
}

func (st *state) handleRenderPreview(ctx context.Context, args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
	return st.handleRenderPreviewWithProgress(ctx, nil, args)
}

func (st *state) handleRenderPreviewWithProgress(ctx context.Context, prog *progressNotifier, args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
	res, out, _, err := st.renderPreviewCore(ctx, prog, args)
	return res, out, err
}

func (st *state) renderPreviewCore(ctx context.Context, prog *progressNotifier, args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, []ui.AccessibilityNode, error) {
	backend, err := normalizeBackend(args.Backend)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	if backend == "xcode" {
		res, out, err := st.renderViaXcodeBridge(ctx, args)
		return res, out, nil, err
	}

	policy, err := normalizeImagePolicy(args.ImagePolicy)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	exportFmt, err := normalizeExportFormat(args.ExportFormat)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	uiActions, workerActions, err := parseActionsInput(args.Actions)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	if len(uiActions) > 0 && len(args.Frames) > 0 {
		return nil, RenderPreviewOutput{}, nil, fmt.Errorf("specify either frames or actions, not both")
	}

	needAXNodes := args.IncludeAccessibilityTree || args.AccessibilityMode || args.Audit || args.SpatialGraph || len(args.Assert) > 0 || args.ReferencePNG != ""
	params, err := normalizeRenderParams(
		args.Width,
		args.Height,
		args.Scale,
		args.ColorScheme,
		args.Renderer,
		args.Fit,
		args.ColorSpace,
		args.At,
		args.Frames,
		needAXNodes,
		args.IncludeViewHierarchy,
		args.AccessibilityMode,
		args.ProfileGraph,
		args.CaptureMode,
		args.IncludeWindowChrome,
		args.Settle,
		args.DisableAnimations,
		args.InactiveWindow,
		args.TransparentBackground,
	)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	if params.captureMode == "" && params.renderer == "hosting" && len(args.MetalFiles) > 0 {
		params.captureMode = "window"
	}
	params.actions = uiActions
	params.workerActions = workerActions
	params.exportFormat = exportFmt

	autoSPM := true
	if args.AutoSPM != nil {
		autoSPM = *args.AutoSPM
	}

	wantsWindow := (args.ShowWindow || st.opts.AutoShowWindow) && st.opts.OnShowPreview != nil
	disableHotPatch := !wantsWindow
	if args.DisableHotPatch != nil {
		disableHotPatch = *args.DisableHotPatch
	}
	cb, compileMS, cached, err := st.resolveBundleWithOptions(ctx, args.Files, args.DepFiles, args.Jobs, wantsWindow, bundleCompileOpts{
		MetalFiles:       args.MetalFiles,
		VirtualFiles:     args.VirtualFiles,
		AutoSPM:          autoSPM,
		DisableHotPatch:  disableHotPatch,
		NoDebug:          args.NoDebug,
		Optimize:         args.Optimize,
		SuppressWarnings: args.SuppressWarnings,
		DeploymentTarget: args.DeploymentTarget,
		WholeTarget:      args.WholeTarget,
		StackSize:        args.StackSize,
		Progress:         prog,
	})
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	visible := filterTargetPreviews(cb.previews, args.Files, args.DepFiles, args.IncludeDeps)
	warnings := duplicatePreviewWarnings(visible)
	idx, info, err := selectPreviewInfo(visible, args.Name, args.Index)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}

	// A9: resolve "auto" color scheme from Entry.PreferredColorScheme (defaulting to dark).
	if params.schemeAuto {
		params.schemeName, params.scheme = resolveColorScheme(args.ColorScheme, info.PreferredColorScheme)
	}
	// A8: apply #Preview(traits:) layout defaults when the caller didn't override size or fit.
	applyEntryLayoutDefaults(&params, info, args.Width > 0 || args.Height > 0, args.Fit)

	var entry *preview.Entry
	if cb.bundle != nil {
		entries := cb.bundle.Entries()
		if info.BundleIndex >= 0 && info.BundleIndex < len(entries) {
			entry = entries[info.BundleIndex]
		}
	}

	overrides := renderOverrides{
		ColorScheme:         strings.TrimSpace(args.ColorScheme),
		Width:               args.Width,
		Height:              args.Height,
		ExplicitSize:        args.Width > 0 || args.Height > 0,
		Fit:                 args.Fit,
		Scale:               args.Scale,
		ExplicitScale:       args.Scale > 0,
		ColorSpace:          strings.TrimSpace(args.ColorSpace),
		AccessibilityMode:   args.AccessibilityMode,
		CaptureMode:         strings.TrimSpace(args.CaptureMode),
		IncludeWindowChrome: args.IncludeWindowChrome,
		Settle:                strings.TrimSpace(args.Settle),
		DisableAnimations:     args.DisableAnimations,
		InactiveWindow:        args.InactiveWindow,
		TransparentBackground: args.TransparentBackground,
	}
	appliedOverrides := overrides.appliedOverrides()

	// Variant matrix mode: render each variant and stitch a labeled contact sheet.
	if len(args.Variants) > 0 {
		return st.renderVariantsMatrix(ctx, args, cb, idx, info, entry, params, compileMS, cached, appliedOverrides, policy)
	}

	ext := ".png"
	if exportFmt == "pdf" {
		ext = ".pdf"
	}
	outPath := args.OutPath
	tempPlaceholder := false
	if outPath == "" {
		dir, err := os.MkdirTemp("", "swiftpreview-out-*")
		if err != nil {
			return nil, RenderPreviewOutput{}, nil, fmt.Errorf("create temp output dir: %w", err)
		}
		outPath = filepath.Join(dir, overrideTaggedFilename(idx, info.Name, overrides, ext))
		tempPlaceholder = true
	} else {
		if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
			return nil, RenderPreviewOutput{}, nil, fmt.Errorf("create output directory: %w", err)
		}
	}

	renderOutPath := outPath
	if exportFmt == "apng" && strings.EqualFold(filepath.Ext(renderOutPath), ".apng") {
		renderOutPath = strings.TrimSuffix(renderOutPath, filepath.Ext(renderOutPath)) + ".png"
	}
	fileForTile := ""
	if len(args.Files) > 0 {
		fileForTile = args.Files[0]
	}
	tileID := defaultGalleryTileID(args.GalleryTile, fileForTile, info.Name)
	st.publishGalleryCursor(args.GalleryTile, tileID, args.AgentID, 0.5, 0.5, "rendering", info.Name)

	outcome, err := st.renderEntry(ctx, cb.dylibPath, renderOutPath, info.BundleIndex, info.Name, entry, params)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	captureModeUsed := params.captureMode
	if captureModeUsed == "" {
		captureModeUsed = "hosting"
	}

	var pngPath string
	var exportPath string
	var framePaths []string
	var images [][]byte

	switch exportFmt {
	case "pdf":
		exportPath = outPath
	default:
		if len(outcome.framePaths) > 0 {
			if tempPlaceholder {
				_ = os.Remove(outPath)
			}
			framePaths = outcome.framePaths
			pngPath = framePaths[0]
			images = make([][]byte, 0, len(framePaths))
			for _, fp := range framePaths {
				b, err := os.ReadFile(fp)
				if err != nil {
					return nil, RenderPreviewOutput{}, nil, fmt.Errorf("read rendered frame png %q: %w", fp, err)
				}
				images = append(images, b)
			}
			if exportFmt == "apng" && len(images) > 0 {
				apngBytes, err := visualoracle.AssembleAPNG(images, 120)
				if err != nil {
					return nil, RenderPreviewOutput{}, nil, fmt.Errorf("assemble apng: %w", err)
				}
				apngPath := strings.TrimSuffix(outPath, filepath.Ext(outPath)) + ".apng"
				if err := os.WriteFile(apngPath, apngBytes, 0o644); err != nil {
					return nil, RenderPreviewOutput{}, nil, fmt.Errorf("write apng: %w", err)
				}
				exportPath = apngPath
			}
		} else {
			pngPath = outPath
			pngBytes, err := os.ReadFile(outPath)
			if err != nil {
				return nil, RenderPreviewOutput{}, nil, fmt.Errorf("read rendered png: %w", err)
			}
			images = [][]byte{pngBytes}
			if exportFmt == "apng" {
				apngBytes, err := visualoracle.AssembleAPNG(images, 120)
				if err != nil {
					return nil, RenderPreviewOutput{}, nil, fmt.Errorf("assemble apng: %w", err)
				}
				apngPath := strings.TrimSuffix(outPath, filepath.Ext(outPath)) + ".apng"
				if err := os.WriteFile(apngPath, apngBytes, 0o644); err != nil {
					return nil, RenderPreviewOutput{}, nil, fmt.Errorf("write apng: %w", err)
				}
				exportPath = apngPath
			}
		}
	}

	var lint *VisualLintReport
	if pngPath != "" {
		lint = lintPNG(pngPath)
	}

	// C11: auto-retry with capture_mode="window" when default offscreen hosting
	// produces placeholder-yellow pixels or a large pure-black bar/region.
	if exportFmt == "png" && params.renderer == "hosting" && len(params.frames) == 0 && len(params.actions) == 0 &&
		strings.TrimSpace(args.CaptureMode) == "" && captureModeUsed != "window" &&
		lint != nil && (lint.PlaceholderPixels > 40 || lint.LargeBlackRegion) {
		retryParams := params
		retryParams.captureMode = "window"
		if retryOut, rErr := st.renderEntry(ctx, cb.dylibPath, renderOutPath, info.BundleIndex, info.Name, entry, retryParams); rErr == nil {
			if retryBytes, bErr := os.ReadFile(renderOutPath); bErr == nil {
				retryLint := lintPNG(renderOutPath)
				if retryLint != nil && !retryLint.BlankFrame &&
					(retryLint.PlaceholderPixels < lint.PlaceholderPixels || (lint.LargeBlackRegion && !retryLint.LargeBlackRegion)) {
					outcome = retryOut
					images = [][]byte{retryBytes}
					lint = retryLint
					captureModeUsed = "window"
					warnings = append(warnings, `auto-retried with capture_mode="window" after detecting placeholder-yellow or large black region artifact`)
				}
			}
		}
	}

	// D1 & C14: check intrinsic fittingSize overflow and keep applied_overrides truthful.
	if lint != nil && (outcome.fittingWidth > 0 || outcome.fittingHeight > 0) {
		if msg, ok := lint.recordOverflow(outcome.width, outcome.height, outcome.fittingWidth, outcome.fittingHeight); ok {
			warnings = append(warnings, msg)
		}
	}
	if nextOv, ovWarns := reconcileSizeOverrides(appliedOverrides, args.Width, args.Height, outcome.width, outcome.height, outcome.fittingWidth, outcome.fittingHeight, params.fit); len(ovWarns) > 0 {
		appliedOverrides = nextOv
		warnings = append(warnings, ovWarns...)
	}

	// Visual oracle analysis (audit, reference_png diff, assertions, spatial_graph).
	oracleNodes := convertAccessibilityNodes(outcome.accessibilityNodes)
	var auditRep *visualoracle.AuditReport
	var diffRep *visualoracle.DiffReport
	var heatmapPath string
	var heatmapBytes []byte
	var assertions []visualoracle.AssertionResult
	var assertionsPassed *bool
	var spatialGraph string
	failedAny := false

	if pngPath != "" && (args.Audit || len(args.Assert) > 0 || args.ReferencePNG != "") {
		candImg, candBytes, decErr := decodePNGFile(pngPath)
		if decErr != nil {
			return nil, RenderPreviewOutput{}, nil, decErr
		}
		if args.Audit || len(args.Assert) > 0 {
			rep := visualoracle.Audit(candImg, candBytes, oracleNodes, params.scale, "AA")
			if outcome.fittingWidth > 0 || outcome.fittingHeight > 0 {
				rep.RecordOverflow(outcome.width, outcome.height, outcome.fittingWidth, outcome.fittingHeight)
			}
			if args.Audit {
				auditRep = &rep
				if rep.Blank || rep.PlaceholderYellowPixels > 0 || len(rep.Issues) > 0 {
					failedAny = true
				}
			}
			if args.ReferencePNG != "" {
				refImg, refBytes, refErr := decodePNGFile(args.ReferencePNG)
				if refErr != nil {
					return nil, RenderPreviewOutput{}, nil, fmt.Errorf("read reference_png: %w", refErr)
				}
				dr := visualoracle.CompareImages(refImg, candImg, oracleNodes, params.scale, 2, 0.5)
				if visualoracle.DetectColorSpace(refBytes) != visualoracle.DetectColorSpace(candBytes) {
					dr.ColorSpaceMismatch = true
				}
				diffRep = &dr
				if !dr.Passed {
					failedAny = true
					hm := visualoracle.RenderDiffHeatmap(refImg, candImg)
					var buf bytes.Buffer
					if png.Encode(&buf, hm) == nil {
						heatmapBytes = buf.Bytes()
						if f, fErr := os.CreateTemp("", "swiftpreview-heatmap-*.png"); fErr == nil {
							heatmapPath = f.Name()
							_ = f.Close()
							_ = os.WriteFile(heatmapPath, heatmapBytes, 0o644)
						}
					}
				}
			}
			if len(args.Assert) > 0 {
				assertions = visualoracle.EvaluateAssertions(args.Assert, rep, diffRep, oracleNodes, params.scale)
				allPass := true
				for _, a := range assertions {
					if !a.Passed {
						allPass = false
						failedAny = true
					}
				}
				assertionsPassed = &allPass
			}
		} else if args.ReferencePNG != "" {
			refImg, refBytes, refErr := decodePNGFile(args.ReferencePNG)
			if refErr != nil {
				return nil, RenderPreviewOutput{}, nil, fmt.Errorf("read reference_png: %w", refErr)
			}
			dr := visualoracle.CompareImages(refImg, candImg, oracleNodes, params.scale, 2, 0.5)
			if visualoracle.DetectColorSpace(refBytes) != visualoracle.DetectColorSpace(candBytes) {
				dr.ColorSpaceMismatch = true
			}
			diffRep = &dr
			if !dr.Passed {
				failedAny = true
				hm := visualoracle.RenderDiffHeatmap(refImg, candImg)
				var buf bytes.Buffer
				if png.Encode(&buf, hm) == nil {
					heatmapBytes = buf.Bytes()
					if f, fErr := os.CreateTemp("", "swiftpreview-heatmap-*.png"); fErr == nil {
						heatmapPath = f.Name()
						_ = f.Close()
						_ = os.WriteFile(heatmapPath, heatmapBytes, 0o644)
					}
				}
			}
		}
	}

	if args.SpatialGraph {
		spatialGraph = visualoracle.SpatialSummary(oracleNodes, outcome.width, outcome.height)
	}

	var windowShown, hotPatched bool
	if wantsWindow {
		hp, showErr := st.opts.OnShowPreview(cb.bundle, info.BundleIndex, params.scheme == ui.ColorSchemeDark)
		if showErr != nil {
			return nil, RenderPreviewOutput{}, nil, showErr
		}
		windowShown = true
		hotPatched = hp
	}

	var passedCount, failedCount int
	for _, a := range assertions {
		if a.Passed {
			passedCount++
		} else {
			failedCount++
		}
	}
	var lintWarnings []string
	if lint != nil {
		lintWarnings = lint.Warnings
	}
	galleryPublished := false
	if pngPath != "" {
		galleryPublished = st.publishGalleryTile(args.GalleryTile, galleryTilePayload{
			TileID:           tileID,
			AgentID:          args.AgentID,
			Component:        info.Name,
			File:             fileForTile,
			PNGPath:          pngPath,
			DylibPath:        cb.dylibPath,
			PreviewIndex:     info.BundleIndex,
			PreviewName:      info.Name,
			CompileMS:        compileMS,
			RenderMS:         outcome.renderMS,
			LintWarnings:     lintWarnings,
			AssertionsPassed: passedCount,
			AssertionsFailed: failedCount,
		})
		if galleryPublished {
			action := "hovering"
			label := info.Name
			if args.Audit || len(args.Assert) > 0 {
				action = "auditing"
				if failedCount > 0 {
					label = fmt.Sprintf("%d failed", failedCount)
				} else if passedCount > 0 {
					label = fmt.Sprintf("%d✓ passed", passedCount)
				}
			}
			st.publishGalleryCursor(args.GalleryTile, tileID, args.AgentID, 0.5, 0.5, action, label)
		}
	}

	var annotations []HumanAnnotation
	if args.IncludeAnnotations {
		if items, aErr := readAnnotationsFile(st.annotationsPath()); aErr == nil && len(items) > 0 {
			annotations = items
		}
	}

	axTreeOut := ""
	if args.IncludeAccessibilityTree || args.AccessibilityMode {
		axTreeOut = outcome.accessibilityTree
	}

	out := RenderPreviewOutput{
		Index:             idx,
		Name:              info.Name,
		Location:          info.Location,
		PNGPath:           pngPath,
		FramePaths:        framePaths,
		Frames:            outcome.frames,
		ExportFormat:      exportFmt,
		ExportPath:        exportPath,
		AppliedOverrides:  appliedOverrides,
		Width:             outcome.width,
		Height:            outcome.height,
		FittingWidth:      outcome.fittingWidth,
		FittingHeight:     outcome.fittingHeight,
		Scale:             params.scale,
		ColorScheme:       params.schemeName,
		ColorSchemeUsed:   params.schemeName,
		ColorSpace:        outcome.colorSpace,
		CaptureModeUsed:   captureModeUsed,
		RequestedOffsetMS: outcome.requestedOffsetMS,
		ActualOffsetMS:    outcome.actualOffsetMS,
		Settled:           outcome.settled,
		CompileMS:         compileMS,
		RenderMS:          outcome.renderMS,
		Cached:            cached,
		WindowShown:       windowShown,
		HotPatched:        hotPatched,
		GalleryPublished:  galleryPublished,
		Backend:           backend,
		AccessibilityTree: axTreeOut,
		ViewHierarchy:     outcome.viewHierarchy,
		SpatialGraph:      spatialGraph,
		GraphProfile:      outcome.graphProfile,
		VisualLint:        lint,
		Audit:             auditRep,
		Diff:              diffRep,
		HeatmapPath:       heatmapPath,
		Assertions:        assertions,
		AssertionsPassed:  assertionsPassed,
		Annotations:       annotations,
		Warnings:          warnings,
	}
	metaJSON, err := json.Marshal(out)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}

	content := make([]mcp.Content, 0, 1+len(images)+1)
	content = append(content, &mcp.TextContent{Text: string(metaJSON)})
	shouldAttach := policy == "always" || (policy == "on_fail" && failedAny)
	if shouldAttach {
		for _, imgBytes := range images {
			content = append(content, &mcp.ImageContent{Data: imgBytes, MIMEType: "image/png"})
		}
		if len(heatmapBytes) > 0 {
			content = append(content, &mcp.ImageContent{Data: heatmapBytes, MIMEType: "image/png"})
		}
	}
	return &mcp.CallToolResult{Content: content}, out, outcome.accessibilityNodes, nil
}

func (st *state) renderVariantsMatrix(
	ctx context.Context,
	args RenderPreviewInput,
	cb *compiledBundle,
	idx int,
	info PreviewInfo,
	entry *preview.Entry,
	baseParams renderParams,
	compileMS int64,
	cached bool,
	appliedOverrides []string,
	policy string,
) (*mcp.CallToolResult, RenderPreviewOutput, []ui.AccessibilityNode, error) {
	dir, err := os.MkdirTemp("", "swiftpreview-variants-*")
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, fmt.Errorf("create variants dir: %w", err)
	}

	panels := make([]visualoracle.SheetPanel, 0, len(args.Variants))
	framePaths := make([]string, 0, len(args.Variants))
	var totalRenderMS int64
	var firstNodes []ui.AccessibilityNode
	var firstOutcome renderOutcome
	failedAny := false
	var assertions []visualoracle.AssertionResult
	assertionsPassed := true

	for vi, spec := range args.Variants {
		vp, label, err := applyVariantSpec(baseParams, spec)
		if err != nil {
			return nil, RenderPreviewOutput{}, nil, err
		}
		vOv := renderOverrides{Variant: label}
		vPath := filepath.Join(dir, overrideTaggedFilename(idx, info.Name, vOv, ".png"))
		outcome, rErr := st.renderEntry(ctx, cb.dylibPath, vPath, info.BundleIndex, info.Name, entry, vp)
		if rErr != nil {
			return nil, RenderPreviewOutput{}, nil, fmt.Errorf("variant %q: %w", spec, rErr)
		}
		totalRenderMS += outcome.renderMS
		if vi == 0 {
			firstOutcome = outcome
			firstNodes = outcome.accessibilityNodes
		}
		img, pngBytes, decErr := decodePNGFile(vPath)
		if decErr != nil {
			return nil, RenderPreviewOutput{}, nil, decErr
		}
		framePaths = append(framePaths, vPath)
		var passPtr *bool
		var badge string
		if args.Audit || len(args.Assert) > 0 {
			vNodes := convertAccessibilityNodes(outcome.accessibilityNodes)
			rep := visualoracle.Audit(img, pngBytes, vNodes, vp.scale, "AA")
			rep.RecordOverflow(outcome.width, outcome.height, outcome.fittingWidth, outcome.fittingHeight)
			ok := !args.Audit || len(rep.Issues) == 0
			if len(args.Assert) > 0 {
				for _, a := range visualoracle.EvaluateAssertions(args.Assert, rep, nil, vNodes, vp.scale) {
					a.Variant = label
					assertions = append(assertions, a)
					if !a.Passed {
						assertionsPassed = false
						ok = false
					}
				}
			}
			passPtr = &ok
			if !ok {
				failedAny = true
				badge = "FAIL"
			} else {
				badge = "PASS"
			}
		}
		panels = append(panels, visualoracle.SheetPanel{
			Image: img,
			Label: label,
			Badge: badge,
			Pass:  passPtr,
		})
	}

	sheetPath, sheetBytes, err := writeContactSheetPNG(args.OutPath, panels)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}

	out := RenderPreviewOutput{
		Index:            idx,
		Name:             info.Name,
		Location:         info.Location,
		PNGPath:          sheetPath,
		ContactSheetPath: sheetPath,
		FramePaths:       framePaths,
		ExportFormat:     "png",
		AppliedOverrides: append(appliedOverrides, "variants="+strings.Join(args.Variants, ",")),
		Width:            firstOutcome.width,
		Height:           firstOutcome.height,
		FittingWidth:     firstOutcome.fittingWidth,
		FittingHeight:    firstOutcome.fittingHeight,
		Scale:            baseParams.scale,
		ColorScheme:      baseParams.schemeName,
		ColorSchemeUsed:  baseParams.schemeName,
		ColorSpace:       firstOutcome.colorSpace,
		CompileMS:        compileMS,
		RenderMS:         totalRenderMS,
		Cached:           cached,
		Backend:          "direct",
	}
	if len(assertions) > 0 {
		out.Assertions = assertions
		out.AssertionsPassed = &assertionsPassed
	}
	if args.SpatialGraph {
		out.SpatialGraph = visualoracle.SpatialSummary(convertAccessibilityNodes(firstNodes), firstOutcome.width, firstOutcome.height)
	}
	if args.IncludeAnnotations {
		if items, aErr := readAnnotationsFile(st.annotationsPath()); aErr == nil && len(items) > 0 {
			out.Annotations = items
		}
	}
	if len(args.Files) > 0 {
		out.GalleryPublished = st.publishGalleryTile(args.GalleryTile, galleryTilePayload{
			TileID:       defaultGalleryTileID(args.GalleryTile, args.Files[0], info.Name),
			AgentID:      args.AgentID,
			Component:    info.Name,
			File:         args.Files[0],
			PNGPath:      sheetPath,
			DylibPath:    cb.dylibPath,
			PreviewIndex: info.BundleIndex,
			PreviewName:  info.Name,
			CompileMS:    compileMS,
			RenderMS:     totalRenderMS,
		})
	}

	metaJSON, err := json.Marshal(out)
	if err != nil {
		return nil, RenderPreviewOutput{}, nil, err
	}
	content := []mcp.Content{&mcp.TextContent{Text: string(metaJSON)}}
	shouldAttach := policy == "always" || (policy == "on_fail" && failedAny)
	if shouldAttach {
		content = append(content, &mcp.ImageContent{Data: sheetBytes, MIMEType: "image/png"})
	}
	return &mcp.CallToolResult{Content: content}, out, firstNodes, nil
}

func (st *state) handleRenderAllPreviews(ctx context.Context, prog *progressNotifier, args RenderAllPreviewsInput) (*mcp.CallToolResult, RenderAllPreviewsOutput, error) {
	baseParams, err := normalizeRenderParams(
		args.Width, args.Height, args.Scale, args.ColorScheme, args.Renderer, args.Fit, args.ColorSpace, args.At, nil,
		false, false, false, false,
		args.CaptureMode, args.IncludeWindowChrome, args.Settle, args.DisableAnimations, args.InactiveWindow, args.TransparentBackground,
	)
	if err != nil {
		return nil, RenderAllPreviewsOutput{}, err
	}
	if baseParams.captureMode == "" && baseParams.renderer == "hosting" && len(args.MetalFiles) > 0 {
		baseParams.captureMode = "window"
	}
	autoSPM := true
	if args.AutoSPM != nil {
		autoSPM = *args.AutoSPM
	}
	disableHotPatch := true
	if args.DisableHotPatch != nil {
		disableHotPatch = *args.DisableHotPatch
	}
	cb, compileMS, cached, err := st.resolveBundleWithOptions(ctx, args.Files, args.DepFiles, args.Jobs, false, bundleCompileOpts{
		MetalFiles:       args.MetalFiles,
		AutoSPM:          autoSPM,
		DisableHotPatch:  disableHotPatch,
		NoDebug:          args.NoDebug,
		Optimize:         args.Optimize,
		SuppressWarnings: args.SuppressWarnings,
		DeploymentTarget: args.DeploymentTarget,
		WholeTarget:      args.WholeTarget,
		StackSize:        args.StackSize,
		Progress:         prog,
	})
	if err != nil {
		return nil, RenderAllPreviewsOutput{}, err
	}

	visible := filterTargetPreviews(cb.previews, args.Files, args.DepFiles, args.IncludeDeps)
	warnings := duplicatePreviewWarnings(visible)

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

	overrides := renderOverrides{
		ColorScheme:         strings.TrimSpace(args.ColorScheme),
		Width:               args.Width,
		Height:              args.Height,
		ExplicitSize:        args.Width > 0 || args.Height > 0,
		Fit:                 args.Fit,
		Scale:               args.Scale,
		ExplicitScale:       args.Scale > 0,
		ColorSpace:          strings.TrimSpace(args.ColorSpace),
		CaptureMode:         strings.TrimSpace(args.CaptureMode),
		IncludeWindowChrome: args.IncludeWindowChrome,
		Settle:                strings.TrimSpace(args.Settle),
		DisableAnimations:     args.DisableAnimations,
		InactiveWindow:        args.InactiveWindow,
		TransparentBackground: args.TransparentBackground,
	}
	applied := overrides.appliedOverrides()

	var entries []*preview.Entry
	if cb.bundle != nil {
		entries = cb.bundle.Entries()
	}

	fileForTile := ""
	if len(args.Files) > 0 {
		fileForTile = args.Files[0]
	}

	results := make([]RenderedPreview, 0, len(visible))
	for i, info := range visible {
		var entry *preview.Entry
		if info.BundleIndex >= 0 && info.BundleIndex < len(entries) {
			entry = entries[info.BundleIndex]
		}
		p := baseParams
		if p.schemeAuto {
			p.schemeName, p.scheme = resolveColorScheme(args.ColorScheme, info.PreferredColorScheme)
		}
		applyEntryLayoutDefaults(&p, info, args.Width > 0 || args.Height > 0, args.Fit)

		fileName := overrideTaggedFilename(i, info.Name, overrides, ".png")
		pngPath := filepath.Join(outDir, fileName)
		outcome, rErr := st.renderEntry(ctx, cb.dylibPath, pngPath, info.BundleIndex, info.Name, entry, p)
		item := RenderedPreview{
			Index:            i,
			Name:             info.Name,
			Location:         info.Location,
			PNGPath:          pngPath,
			AppliedOverrides: applied,
			Width:            outcome.width,
			Height:           outcome.height,
			FittingWidth:     outcome.fittingWidth,
			FittingHeight:    outcome.fittingHeight,
			ColorSchemeUsed:  p.schemeName,
			ColorSpace:       outcome.colorSpace,
			RenderMS:         outcome.renderMS,
		}
		if rErr != nil {
			item.Error = rErr.Error()
			item.PNGPath = ""
		} else {
			item.VisualLint = lintPNG(pngPath)
			if item.VisualLint != nil && (outcome.fittingWidth > 0 || outcome.fittingHeight > 0) {
				item.VisualLint.recordOverflow(outcome.width, outcome.height, outcome.fittingWidth, outcome.fittingHeight)
			}
			if args.GalleryTile != "" && !strings.EqualFold(strings.TrimSpace(args.GalleryTile), "none") {
				srcFile := fileForTile
				if info.FileID != "" {
					srcFile = info.FileID
				}
				tileID := stableGalleryTileID(args.GalleryTile, srcFile, info.Name)
				var lintWarns []string
				if item.VisualLint != nil {
					lintWarns = item.VisualLint.Warnings
				}
				st.publishGalleryTile(args.GalleryTile, galleryTilePayload{
					TileID:       tileID,
					AgentID:      args.AgentID,
					Component:    info.Name,
					File:         fileForTile,
					PNGPath:      pngPath,
					DylibPath:    cb.dylibPath,
					PreviewIndex: info.BundleIndex,
					PreviewName:  info.Name,
					CompileMS:    compileMS,
					RenderMS:     outcome.renderMS,
					LintWarnings: lintWarns,
				})
			}
		}
		results = append(results, item)
	}

	return nil, RenderAllPreviewsOutput{
		CompileMS: compileMS,
		Cached:    cached,
		OutDir:    outDir,
		DylibPath: cb.dylibPath,
		Previews:  results,
		Warnings:  warnings,
	}, nil
}

func (st *state) handleEditAndRender(ctx context.Context, prog *progressNotifier, args EditAndRenderInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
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
	var origBytes []byte
	origExisted := false
	if info, statErr := os.Stat(absFile); statErr == nil {
		mode = info.Mode().Perm()
		if b, rErr := os.ReadFile(absFile); rErr == nil {
			origBytes = b
			origExisted = true
		}
	}

	var nextContent []byte
	if hasTarget {
		if !origExisted {
			b, err := os.ReadFile(absFile)
			if err != nil {
				return nil, RenderPreviewOutput{}, fmt.Errorf("read %q: %w", args.File, err)
			}
			origBytes = b
			origExisted = true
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

	rollback := func() {
		if !args.RollbackOnError {
			return
		}
		if origExisted {
			_ = writeFileAtomic(absFile, origBytes, mode)
		} else {
			_ = os.Remove(absFile)
		}
	}

	compileFiles := make([]string, 0, len(args.Files)+1)
	if len(args.Files) == 0 {
		compileFiles = append(compileFiles, absFile)
	} else {
		seen := false
		for _, f := range args.Files {
			af, err := filepath.Abs(f)
			if err != nil {
				rollback()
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

	res, out, err := st.handleRenderPreviewWithProgress(ctx, prog, RenderPreviewInput{
		Files:                    compileFiles,
		DepFiles:                 args.DepFiles,
		MetalFiles:               args.MetalFiles,
		VirtualFiles:             args.VirtualFiles,
		AutoSPM:                  args.AutoSPM,
		IncludeDeps:              args.IncludeDeps,
		DisableHotPatch:          args.DisableHotPatch,
		Optimize:                 args.Optimize,
		NoDebug:                  args.NoDebug,
		SuppressWarnings:         args.SuppressWarnings,
		DeploymentTarget:         args.DeploymentTarget,
		WholeTarget:              args.WholeTarget,
		StackSize:                args.StackSize,
		Jobs:                     args.Jobs,
		Name:                     args.PreviewName,
		Index:                    args.Index,
		Width:                    args.Width,
		Height:                   args.Height,
		Scale:                    args.Scale,
		ColorScheme:              args.ColorScheme,
		Renderer:                 args.Renderer,
		CaptureMode:              args.CaptureMode,
		IncludeWindowChrome:      args.IncludeWindowChrome,
		Settle:                   args.Settle,
		DisableAnimations:        args.DisableAnimations,
		InactiveWindow:           args.InactiveWindow,
		TransparentBackground:    args.TransparentBackground,
		Fit:                      args.Fit,
		ColorSpace:               args.ColorSpace,
		At:                       args.At,
		Frames:                   args.Frames,
		Actions:                  args.Actions,
		Variants:                 args.Variants,
		ReferencePNG:             args.ReferencePNG,
		Audit:                    args.Audit,
		Assert:                   args.Assert,
		SpatialGraph:             args.SpatialGraph,
		ProfileGraph:             args.ProfileGraph,
		ImagePolicy:              args.ImagePolicy,
		ExportFormat:             args.ExportFormat,
		GalleryTile:              args.GalleryTile,
		AgentID:                  args.AgentID,
		Backend:                  args.Backend,
		IncludeAccessibilityTree: args.IncludeAccessibilityTree,
		IncludeViewHierarchy:     args.IncludeViewHierarchy,
		AccessibilityMode:        args.AccessibilityMode,
		IncludeAnnotations:       args.IncludeAnnotations,
		OutPath:                  args.OutPath,
		ShowWindow:               args.ShowWindow,
	})
	if err != nil {
		rollback()
		if args.RollbackOnError {
			return nil, RenderPreviewOutput{}, fmt.Errorf("%w (rolled back %s)", err, args.File)
		}
		return nil, RenderPreviewOutput{}, err
	}
	return res, out, nil
}

type renderParams struct {
	width                    float64
	height                   float64
	scale                    float64
	schemeName               string
	schemeAuto               bool
	scheme                   ui.ColorScheme
	renderer                 string
	captureMode              string
	includeWindowChrome      bool
	settle                   time.Duration
	disableAnimations        bool
	inactiveWindow           bool
	transparentBackground    bool
	fit                      bool
	colorSpace               string
	wait                     time.Duration
	frames                   []time.Duration
	actions                  []ui.PreviewAction
	workerActions            []workerActionReq
	exportFormat             string
	includeAccessibilityTree bool
	includeViewHierarchy     bool
	accessibilityMode        bool
	profileGraph             bool
}

type renderOutcome struct {
	width              float64
	height             float64
	fittingWidth       float64
	fittingHeight      float64
	requestedOffsetMS  int64
	actualOffsetMS     int64
	settled            bool
	colorSpace         string
	renderMS           int64
	accessibilityTree  string
	accessibilityNodes []ui.AccessibilityNode
	viewHierarchy      string
	graphProfile       *ui.GraphProfile
	framePaths         []string
	frames             []RenderedFrame
}

type renderDylibFrameWorkerResult struct {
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

type renderDylibWorkerResult struct {
	Width             float64                        `json:"width"`
	Height            float64                        `json:"height"`
	PixelWidth        int                            `json:"pixel_width"`
	PixelHeight       int                            `json:"pixel_height"`
	ColorSpace        string                         `json:"color_space"`
	AccessibilityTree string                         `json:"accessibility_tree,omitempty"`
	ViewHierarchy     string                         `json:"view_hierarchy,omitempty"`
	Frames            []renderDylibFrameWorkerResult `json:"frames,omitempty"`
}

func (st *state) renderEntry(ctx context.Context, dylibPath, outPath string, index int, previewName string, entry *preview.Entry, params renderParams) (renderOutcome, error) {
	start := time.Now()
	if st.worker != nil && dylibPath != "" {
		timeout := 30*time.Second + params.wait
		for _, off := range params.frames {
			if off > 0 {
				timeout += off
			}
		}
		for _, a := range params.actions {
			if a.Duration > 0 {
				timeout += a.Duration
			}
		}
		wCtx, cancel := context.WithTimeout(ctx, timeout)
		defer cancel()

		op := "render"
		var framesMS []int64
		switch {
		case params.exportFormat == "pdf":
			op = "pdf"
		case len(params.workerActions) > 0:
			op = "actions"
		case len(params.frames) > 0:
			op = "frames"
			framesMS = make([]int64, len(params.frames))
			for i, off := range params.frames {
				framesMS[i] = off.Milliseconds()
			}
		}

		resp, err := st.worker.Call(wCtx, workerReq{
			Op:                       op,
			DylibPath:                dylibPath,
			Index:                    index,
			OutPath:                  outPath,
			Width:                    params.width,
			Height:                   params.height,
			Scale:                    params.scale,
			Fit:                      params.fit,
			ColorScheme:              params.schemeName,
			Renderer:                 params.renderer,
			ColorSpace:               params.colorSpace,
			CaptureMode:              params.captureMode,
			IncludeWindowChrome:      params.includeWindowChrome,
			SettleMS:                 params.settle.Milliseconds(),
			DisableAnimations:        params.disableAnimations,
			InactiveWindow:           params.inactiveWindow,
			TransparentBackground:    params.transparentBackground,
			WaitMS:                   params.wait.Milliseconds(),
			FramesMS:                 framesMS,
			Actions:                  params.workerActions,
			IncludeAccessibilityTree: params.includeAccessibilityTree,
			IncludeViewHierarchy:     params.includeViewHierarchy,
			AccessibilityMode:        params.accessibilityMode,
			ProfileGraph:             params.profileGraph,
		})
		if err == nil {
			elapsedMS := time.Since(start).Milliseconds()
			outcome := renderOutcome{
				width:              params.width,
				height:             params.height,
				fittingWidth:       resp.FittingWidth,
				fittingHeight:      resp.FittingHeight,
				requestedOffsetMS:  resp.RequestedOffsetMS,
				actualOffsetMS:     resp.ActualOffsetMS,
				settled:            resp.Settled,
				colorSpace:         params.colorSpace,
				renderMS:           elapsedMS,
				accessibilityTree:  resp.AccessibilityTree,
				accessibilityNodes: resp.AccessibilityNodes,
				viewHierarchy:      resp.ViewHierarchy,
				graphProfile:       resp.GraphProfile,
			}
			if resp.Width > 0 {
				outcome.width = resp.Width
			}
			if resp.Height > 0 {
				outcome.height = resp.Height
			}
			if resp.ColorSpace != "" {
				outcome.colorSpace = resp.ColorSpace
			}
			if len(resp.Frames) > 0 {
				outcome.framePaths = make([]string, 0, len(resp.Frames))
				outcome.frames = make([]RenderedFrame, 0, len(resp.Frames))
				for _, fr := range resp.Frames {
					outcome.framePaths = append(outcome.framePaths, fr.PNGPath)
					reqMS := fr.RequestedOffsetMS
					if reqMS == 0 && fr.OffsetMS > 0 {
						reqMS = fr.OffsetMS
					}
					actMS := fr.ActualOffsetMS
					if actMS == 0 && fr.OffsetMS > 0 {
						actMS = fr.OffsetMS
					}
					outcome.frames = append(outcome.frames, RenderedFrame{
						PNGPath:           fr.PNGPath,
						RequestedOffsetMS: reqMS,
						ActualOffsetMS:    actMS,
						Settled:           fr.Settled,
						Width:             fr.Width,
						Height:            fr.Height,
						FittingWidth:      fr.FittingWidth,
						FittingHeight:     fr.FittingHeight,
					})
				}
			}
			return outcome, nil
		}
		if !errors.Is(err, errWorkerUnsupported) {
			return renderOutcome{renderMS: time.Since(start).Milliseconds()}, fmt.Errorf("render %q: %w", previewName, err)
		}
		// Fall through to legacy _render-dylib when running against an older or mock worker binary.
	}

	if st.opts.RenderWorkerExe != "" && dylibPath != "" && params.exportFormat != "pdf" && len(params.actions) == 0 {
		return st.renderEntryLegacyWorker(ctx, dylibPath, outPath, index, previewName, params, start)
	}

	if entry == nil {
		return renderOutcome{}, fmt.Errorf("render %q: preview bundle is not loaded in-process", previewName)
	}

	if params.renderer == "hosting" || params.exportFormat == "pdf" || len(params.actions) > 0 {
		renderOpts := ui.RenderOptions{
			Width:                    params.width,
			Height:                   params.height,
			Scale:                    params.scale,
			Fit:                      params.fit,
			ColorSpace:               params.colorSpace,
			CaptureMode:              params.captureMode,
			IncludeWindowChrome:      params.includeWindowChrome,
			Settle:                   params.settle,
			DisableAnimations:        params.disableAnimations,
			InactiveWindow:           params.inactiveWindow,
			TransparentBackground:    params.transparentBackground,
			Wait:                     params.wait,
			Dark:                     params.scheme == ui.ColorSchemeDark,
			IncludeAccessibilityTree: params.includeAccessibilityTree,
			IncludeViewHierarchy:     params.includeViewHierarchy,
			AccessibilityMode:        params.accessibilityMode,
			ProfileGraph:             params.profileGraph,
		}

		if params.exportFormat == "pdf" {
			var res ui.RenderResult
			var renderErr error
			st.runOnMain(func() {
				res, renderErr = ui.RenderHostingPDF(outPath, entry.View().ColorScheme(params.scheme), renderOpts)
			})
			elapsedMS := time.Since(start).Milliseconds()
			if renderErr != nil {
				return renderOutcome{renderMS: elapsedMS}, fmt.Errorf("render %q pdf: %w", previewName, renderErr)
			}
			return outcomeFromRenderResult(res, params, elapsedMS, nil), nil
		}

		if len(params.actions) > 0 {
			actions := make([]ui.PreviewAction, len(params.actions))
			var snapPaths []string
			snapIdx := 0
			for i, a := range params.actions {
				cp := a
				if cp.Kind == "snapshot" {
					if cp.OutPath == "" {
						cp.OutPath = frameOutputPath(outPath, snapIdx)
					}
					snapIdx++
					snapPaths = append(snapPaths, cp.OutPath)
				}
				actions[i] = cp
			}
			var aRes []ui.RenderResult
			var renderErr error
			st.runOnMain(func() {
				aRes, renderErr = ui.RenderHostingActions(entry.View().ColorScheme(params.scheme), renderOpts, actions)
			})
			elapsedMS := time.Since(start).Milliseconds()
			if renderErr != nil {
				return renderOutcome{renderMS: elapsedMS}, fmt.Errorf("render %q actions: %w", previewName, renderErr)
			}
			var first ui.RenderResult
			if len(aRes) > 0 {
				first = aRes[0]
			}
			return outcomeFromRenderResult(first, params, elapsedMS, snapPaths), nil
		}

		if len(params.frames) > 0 {
			framePaths := make([]string, len(params.frames))
			for fi := range params.frames {
				framePaths[fi] = frameOutputPath(outPath, fi)
			}
			var fRes []ui.RenderResult
			var renderErr error
			st.runOnMain(func() {
				fRes, renderErr = ui.RenderHostingFrames(entry.View().ColorScheme(params.scheme), renderOpts, params.frames, framePaths)
			})
			elapsedMS := time.Since(start).Milliseconds()
			if renderErr != nil {
				return renderOutcome{renderMS: elapsedMS}, fmt.Errorf("render %q frames: %w", previewName, renderErr)
			}
			var first ui.RenderResult
			if len(fRes) > 0 {
				first = fRes[0]
			}
			out := outcomeFromRenderResult(first, params, elapsedMS, framePaths)
			if len(fRes) > 0 {
				out.frames = make([]RenderedFrame, 0, len(fRes))
				for fi, r := range fRes {
					fp := ""
					if fi < len(framePaths) {
						fp = framePaths[fi]
					}
					out.frames = append(out.frames, RenderedFrame{
						PNGPath:           fp,
						RequestedOffsetMS: r.RequestedOffset.Milliseconds(),
						ActualOffsetMS:    r.ActualOffset.Milliseconds(),
						Settled:           r.Settled,
						Width:             r.Width,
						Height:            r.Height,
						FittingWidth:      r.FittingWidth,
						FittingHeight:     r.FittingHeight,
					})
				}
			}
			return out, nil
		}

		var res ui.RenderResult
		var renderErr error
		st.runOnMain(func() {
			res, renderErr = ui.RenderHostingPNG(outPath, entry.View().ColorScheme(params.scheme), renderOpts)
		})
		elapsedMS := time.Since(start).Milliseconds()
		if renderErr != nil {
			return renderOutcome{renderMS: elapsedMS}, fmt.Errorf("render %q: %w", previewName, renderErr)
		}
		return outcomeFromRenderResult(res, params, elapsedMS, nil), nil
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

func outcomeFromRenderResult(res ui.RenderResult, params renderParams, elapsedMS int64, framePaths []string) renderOutcome {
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
		width:              outW,
		height:             outH,
		fittingWidth:       res.FittingWidth,
		fittingHeight:      res.FittingHeight,
		requestedOffsetMS:  res.RequestedOffset.Milliseconds(),
		actualOffsetMS:     res.ActualOffset.Milliseconds(),
		settled:            res.Settled,
		colorSpace:         cs,
		renderMS:           elapsedMS,
		accessibilityTree:  res.AccessibilityTree,
		accessibilityNodes: res.AccessibilityNodes,
		viewHierarchy:      res.ViewHierarchy,
		graphProfile:       res.GraphProfile,
		framePaths:         framePaths,
	}
}

func (st *state) renderEntryLegacyWorker(ctx context.Context, dylibPath, outPath string, index int, previewName string, params renderParams, start time.Time) (renderOutcome, error) {
	timeout := 30*time.Second + params.wait
	for _, off := range params.frames {
		if off > 0 {
			timeout += off
		}
	}
	wCtx, cancel := context.WithTimeout(ctx, timeout)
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
	if params.includeAccessibilityTree {
		fullArgs = append(fullArgs, "-accessibility-tree")
	}
	if params.includeViewHierarchy {
		fullArgs = append(fullArgs, "-view-hierarchy")
	}
	if params.accessibilityMode {
		fullArgs = append(fullArgs, "-accessibility-mode")
	}
	if params.transparentBackground {
		fullArgs = append(fullArgs, "-transparent")
	}
	if len(params.frames) > 0 {
		parts := make([]string, len(params.frames))
		for i, off := range params.frames {
			parts[i] = off.String()
		}
		fullArgs = append(fullArgs, "-frames", strings.Join(parts, ","))
	}

	stdoutBuf, stderrBuf, err := runWorkerCmd(wCtx, st.opts.RenderWorkerExe, fullArgs)
	if err != nil && strings.Contains(stderrBuf, "flag provided but not defined") && len(params.frames) == 0 {
		stdoutBuf, stderrBuf, err = runWorkerCmd(wCtx, st.opts.RenderWorkerExe, baseArgs)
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
			outcome.accessibilityTree = parsed.AccessibilityTree
			outcome.viewHierarchy = parsed.ViewHierarchy
			if len(parsed.Frames) > 0 {
				outcome.framePaths = make([]string, 0, len(parsed.Frames))
				for _, fr := range parsed.Frames {
					outcome.framePaths = append(outcome.framePaths, fr.PNGPath)
				}
			}
		}
	}
	return outcome, nil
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

// filterTargetPreviews excludes #Preview blocks declared in dep_files or SPM
// sibling files unless includeDeps is true (A1) and renumbers visible entries
// 0..N-1 per target file while preserving each entry's BundleIndex (A2).
func filterTargetPreviews(all []PreviewInfo, targetFiles, depFiles []string, includeDeps bool) []PreviewInfo {
	if len(all) == 0 {
		return nil
	}
	if includeDeps || len(targetFiles) == 0 {
		out := make([]PreviewInfo, len(all))
		for i, p := range all {
			cp := p
			if cp.BundleIndex == 0 && i > 0 {
				cp.BundleIndex = i
			}
			cp.Index = i
			out[i] = cp
		}
		return out
	}

	targetBases := make(map[string]bool, len(targetFiles))
	for _, f := range targetFiles {
		targetBases[filepath.Base(f)] = true
	}
	depBases := make(map[string]bool, len(depFiles))
	for _, f := range depFiles {
		depBases[filepath.Base(f)] = true
	}

	var matched []PreviewInfo
	matchedAnyDep := false
	for i, p := range all {
		cp := p
		if cp.BundleIndex == 0 && i > 0 {
			cp.BundleIndex = i
		}
		base := filepath.Base(cp.FileID)
		if cp.FileID == "" || targetBases[base] {
			cp.Index = len(matched)
			matched = append(matched, cp)
		} else if depBases[base] {
			matchedAnyDep = true
		}
	}
	if len(matched) > 0 || matchedAnyDep {
		return matched
	}
	// If no entries matched targetFiles OR explicit depFiles (e.g. a mock worker
	// returning synthetic FileIDs), fall back to returning all entries rather
	// than hiding everything.
	out := make([]PreviewInfo, len(all))
	for i, p := range all {
		cp := p
		if cp.BundleIndex == 0 && i > 0 {
			cp.BundleIndex = i
		}
		cp.Index = i
		out[i] = cp
	}
	return out
}

// duplicatePreviewWarnings returns a warning for each #Preview display name
// that appears more than once in previews (A5).
func duplicatePreviewWarnings(previews []PreviewInfo) []string {
	indicesByName := make(map[string][]int)
	var order []string
	for _, p := range previews {
		if strings.TrimSpace(p.Name) == "" {
			continue
		}
		if _, exists := indicesByName[p.Name]; !exists {
			order = append(order, p.Name)
		}
		indicesByName[p.Name] = append(indicesByName[p.Name], p.Index)
	}
	var warnings []string
	for _, name := range order {
		idxs := indicesByName[name]
		if len(idxs) > 1 {
			parts := make([]string, len(idxs))
			for i, idx := range idxs {
				parts[i] = strconv.Itoa(idx)
			}
			warnings = append(warnings, fmt.Sprintf("duplicate #Preview name %q at indices %s", name, strings.Join(parts, ", ")))
		}
	}
	return warnings
}

func validateColorScheme(colorScheme string) (string, error) {
	s := strings.ToLower(strings.TrimSpace(colorScheme))
	switch s {
	case "", "auto":
		return "auto", nil
	case "dark":
		return "dark", nil
	case "light":
		return "light", nil
	default:
		return "", fmt.Errorf("invalid color_scheme %q: must be \"auto\", \"dark\", or \"light\"", colorScheme)
	}
}

// resolveColorScheme picks the concrete color scheme from the caller's request
// and the preview's PreferredColorScheme metadata (A9). When requested is ""
// or "auto", PreferredColorScheme is honored and empty falls back to "dark".
func resolveColorScheme(requested, preferred string) (string, ui.ColorScheme) {
	req := strings.ToLower(strings.TrimSpace(requested))
	if req == "light" {
		return "light", ui.ColorSchemeLight
	}
	if req == "dark" {
		return "dark", ui.ColorSchemeDark
	}
	switch strings.ToLower(strings.TrimSpace(preferred)) {
	case "light":
		return "light", ui.ColorSchemeLight
	case "dark":
		return "dark", ui.ColorSchemeDark
	default:
		return defaultColorScheme, ui.ColorSchemeDark
	}
}

// applyEntryLayoutDefaults applies #Preview(traits:) / PreviewProvider
// .previewLayout sizing when the caller did not pass explicit size or fit (A8).
func applyEntryLayoutDefaults(params *renderParams, info PreviewInfo, explicitSize, explicitFit bool) {
	if explicitSize || explicitFit {
		return
	}
	switch info.Layout {
	case "fixed":
		if info.FixedWidth > 0 && info.FixedHeight > 0 {
			params.width = info.FixedWidth
			params.height = info.FixedHeight
			params.fit = false
		}
	case "sizeThatFits":
		params.fit = true
	}
}

// selectPreviewInfo selects a preview by name (exact, case-insensitive, slug,
// or unique case-insensitive substring — A3) or by 0-based index.
func selectPreviewInfo(previews []PreviewInfo, name string, index int) (int, PreviewInfo, error) {
	if len(previews) == 0 {
		return 0, PreviewInfo{}, fmt.Errorf("no #Preview blocks found")
	}
	if name != "" {
		// 1. Exact match.
		for i, p := range previews {
			if p.Name == name {
				return i, p, nil
			}
		}
		// 2. Case-insensitive exact match.
		for i, p := range previews {
			if strings.EqualFold(p.Name, name) {
				return i, p, nil
			}
		}
		// 3. Slug match.
		wantSlug := sanitizeFilenamePortable(name)
		var slugMatches []int
		for i, p := range previews {
			if sanitizeFilenamePortable(p.Name) == wantSlug {
				slugMatches = append(slugMatches, i)
			}
		}
		if len(slugMatches) == 1 {
			i := slugMatches[0]
			return i, previews[i], nil
		}
		// 4. Unique case-insensitive substring match.
		needle := strings.ToLower(strings.TrimSpace(name))
		var subMatches []int
		for i, p := range previews {
			if needle != "" && strings.Contains(strings.ToLower(p.Name), needle) {
				subMatches = append(subMatches, i)
			}
		}
		if len(subMatches) == 1 {
			i := subMatches[0]
			return i, previews[i], nil
		}
		if len(subMatches) > 1 {
			ambig := make([]string, len(subMatches))
			for k, idx := range subMatches {
				ambig[k] = previews[idx].Name
			}
			return 0, PreviewInfo{}, fmt.Errorf("preview %q is ambiguous (matches: %s)", name, strings.Join(ambig, ", "))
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

func normalizeRenderParams(width, height, scale float64, colorScheme, renderer string, fit bool, colorSpace, at string, frames []string, includeAccessibilityTree, includeViewHierarchy, accessibilityMode, profileGraph bool, captureMode string, includeWindowChrome bool, settle string, disableAnimations, inactiveWindow, transparentBackground bool) (renderParams, error) {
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
	schemeKind, err := validateColorScheme(colorScheme)
	if err != nil {
		return renderParams{}, err
	}
	schemeAuto := schemeKind == "auto"
	schemeName, scheme := resolveColorScheme(schemeKind, "")

	rend := strings.ToLower(strings.TrimSpace(renderer))
	if rend == "" {
		rend = defaultRenderer
	}
	switch rend {
	case "hosting", "imagerenderer":
	default:
		return renderParams{}, fmt.Errorf("invalid renderer %q: must be \"hosting\" or \"imagerenderer\"", renderer)
	}

	cm := strings.ToLower(strings.TrimSpace(captureMode))
	switch cm {
	case "", "hosting", "layer", "window":
	default:
		return renderParams{}, fmt.Errorf("invalid capture_mode %q: must be \"hosting\", \"layer\", or \"window\"", captureMode)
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
		d, err := parseDurationString(at)
		if err != nil {
			return renderParams{}, fmt.Errorf("invalid at duration %q: %w", at, err)
		}
		wait = d
	}

	var settleDur time.Duration
	if strings.TrimSpace(settle) != "" {
		d, err := parseDurationString(settle)
		if err != nil {
			return renderParams{}, fmt.Errorf("invalid settle duration %q: %w", settle, err)
		}
		settleDur = d
	}

	var frameOffsets []time.Duration
	if len(frames) > 0 {
		if rend != "hosting" {
			return renderParams{}, fmt.Errorf("frames requires renderer \"hosting\"")
		}
		frameOffsets = make([]time.Duration, 0, len(frames))
		for _, f := range frames {
			d, err := parseDurationString(f)
			if err != nil {
				return renderParams{}, fmt.Errorf("invalid frame duration %q: %w", f, err)
			}
			frameOffsets = append(frameOffsets, d)
		}
	}

	return renderParams{
		width:                    w,
		height:                   h,
		scale:                    sc,
		schemeName:               schemeName,
		schemeAuto:               schemeAuto,
		scheme:                   scheme,
		renderer:                 rend,
		captureMode:              cm,
		includeWindowChrome:      includeWindowChrome,
		settle:                   settleDur,
		disableAnimations:        disableAnimations,
		inactiveWindow:           inactiveWindow,
		transparentBackground:    transparentBackground,
		fit:                      fit,
		colorSpace:               cs,
		wait:                     wait,
		frames:                   frameOffsets,
		includeAccessibilityTree: includeAccessibilityTree,
		includeViewHierarchy:     includeViewHierarchy,
		accessibilityMode:        accessibilityMode,
		profileGraph:             profileGraph,
	}, nil
}

func parseDurationString(s string) (time.Duration, error) {
	s = strings.TrimSpace(s)
	if s == "" {
		return 0, fmt.Errorf("empty duration")
	}
	if d, err := time.ParseDuration(s); err == nil {
		if d < 0 {
			return 0, fmt.Errorf("must be non-negative")
		}
		return d, nil
	}
	secs, err := strconv.ParseFloat(s, 64)
	if err != nil {
		return 0, err
	}
	if secs < 0 {
		return 0, fmt.Errorf("must be non-negative")
	}
	return time.Duration(secs * float64(time.Second)), nil
}

func frameOutputPath(outFile string, frameIndex int) string {
	ext := filepath.Ext(outFile)
	if ext == "" {
		ext = ".png"
	}
	base := strings.TrimSuffix(outFile, ext)
	return fmt.Sprintf("%s-f%02d%s", base, frameIndex, ext)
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

// Unused image import guard: image.Image is used indirectly by png.Decode in compare.go.
var _ image.Image
