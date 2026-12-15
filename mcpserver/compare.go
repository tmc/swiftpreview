//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"os"
	"path/filepath"
	"strings"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/internal/visualoracle"
	ui "github.com/tmc/swiftui"
)

// ComparePreviewInput is the input schema for compare_preview.
type ComparePreviewInput struct {
	ReferencePNG   string            `json:"reference_png" jsonschema:"Path to the reference (baseline) PNG image"`
	CandidatePNG   string            `json:"candidate_png,omitempty" jsonschema:"Optional path to an existing candidate PNG image (if omitted, files are compiled and rendered)"`
	Files          []string          `json:"files,omitempty" jsonschema:"Paths to .swift source files to render when candidate_png is omitted"`
	DepFiles       []string          `json:"dep_files,omitempty" jsonschema:"Optional shared .swift dependency files"`
	MetalFiles     []string          `json:"metal_files,omitempty" jsonschema:"Optional .metal shader source files compiled into default.metallib"`
	VirtualFiles   map[string]string `json:"virtual_files,omitempty" jsonschema:"Optional unsaved in-memory Swift source overlays keyed by file path"`
	AutoSPM        *bool             `json:"auto_spm,omitempty" jsonschema:"Enable zero-config SwiftPM discovery (default true)"`
	Jobs           int               `json:"jobs,omitempty" jsonschema:"Optional max swift-frontend compilation threads"`
	Name           string            `json:"name,omitempty" jsonschema:"Optional #Preview display name to render"`
	Index          int               `json:"index,omitempty" jsonschema:"0-based index of #Preview to render (default 0)"`
	Width          float64           `json:"width,omitempty" jsonschema:"Render width in points (default 640)"`
	Height         float64           `json:"height,omitempty" jsonschema:"Render height in points (default 480)"`
	Scale          float64           `json:"scale,omitempty" jsonschema:"Display scale factor (default 2)"`
	ColorScheme           string            `json:"color_scheme,omitempty" jsonschema:"Appearance: dark or light (default dark)"`
	Fit                   bool              `json:"fit,omitempty" jsonschema:"Auto-fit output dimensions to the view's intrinsic fittingSize"`
	TransparentBackground bool              `json:"transparent_background,omitempty" jsonschema:"Render with a transparent background (alpha=0 outside SwiftUI content bounds)"`
	PixelTolerance        int               `json:"pixel_tolerance,omitempty" jsonschema:"Per-channel RGB tolerance 0..255 (default 2)"`
	MaxChangedPct  float64           `json:"max_changed_pct,omitempty" jsonschema:"Maximum allowed changed pixel percentage for pass (default 0.5)"`
	Assert         []string          `json:"assert,omitempty" jsonschema:"Optional visualoracle assertion expressions (e.g. 'ssim >= 0.98', 'delta_e <= 2.0')"`
	HeatmapPath    string            `json:"heatmap_path,omitempty" jsonschema:"Optional output path for the diff heatmap PNG"`
	IncludeHeatmap *bool             `json:"include_heatmap,omitempty" jsonschema:"Generate and attach a visual diff heatmap PNG (default true)"`
	ImagePolicy    string            `json:"image_policy,omitempty" jsonschema:"Image return policy: always (default), on_fail, or never"`
}

// ComparePreviewOutput is the structured output of compare_preview.
type ComparePreviewOutput struct {
	ReferencePNG string                         `json:"reference_png"`
	CandidatePNG string                         `json:"candidate_png"`
	HeatmapPath  string                         `json:"heatmap_path,omitempty"`
	Passed       bool                           `json:"passed"`
	ChangedPct   float64                        `json:"changed_pct"`
	SSIM         float64                        `json:"ssim"`
	DeltaE       float64                        `json:"delta_e"`
	Hotspots     []visualoracle.Hotspot         `json:"hotspots,omitempty"`
	Diff         visualoracle.DiffReport        `json:"diff"`
	Assertions   []visualoracle.AssertionResult `json:"assertions,omitempty"`
}

func (st *state) registerCompareTool(s *mcp.Server) {
	mcp.AddTool(s, &mcp.Tool{
		Name:        "compare_preview",
		Title:       "Compare Preview",
		Description: "Compare two PNGs or render a #Preview against a reference PNG using perceptual ΔE/SSIM diffing, hotspot mapping, visual assertions, and an optional diff heatmap.",
		Meta:        alwaysLoadMeta,
	}, func(ctx context.Context, _ *mcp.CallToolRequest, args ComparePreviewInput) (*mcp.CallToolResult, ComparePreviewOutput, error) {
		return st.handleComparePreview(ctx, args)
	})
}

func (st *state) handleComparePreview(ctx context.Context, args ComparePreviewInput) (*mcp.CallToolResult, ComparePreviewOutput, error) {
	if strings.TrimSpace(args.ReferencePNG) == "" {
		return nil, ComparePreviewOutput{}, fmt.Errorf("reference_png is required")
	}
	policy, err := normalizeImagePolicy(args.ImagePolicy)
	if err != nil {
		return nil, ComparePreviewOutput{}, err
	}

	candPath := strings.TrimSpace(args.CandidatePNG)
	scale := args.Scale
	if scale <= 0 {
		scale = defaultScale
	}
	var axNodes []visualoracle.Node

	if candPath == "" {
		if len(args.Files) == 0 {
			return nil, ComparePreviewOutput{}, fmt.Errorf("either candidate_png or files is required")
		}
		_, rOut, nodes, err := st.renderPreviewCore(ctx, nil, RenderPreviewInput{
			Files:                    args.Files,
			DepFiles:                 args.DepFiles,
			MetalFiles:               args.MetalFiles,
			VirtualFiles:             args.VirtualFiles,
			AutoSPM:                  args.AutoSPM,
			Jobs:                     args.Jobs,
			Name:                     args.Name,
			Index:                    args.Index,
			Width:                    args.Width,
			Height:                   args.Height,
			Scale:                    scale,
			ColorScheme:              args.ColorScheme,
			Fit:                      args.Fit,
			TransparentBackground:    args.TransparentBackground,
			IncludeAccessibilityTree: true,
			ImagePolicy:              "never",
		})
		if err != nil {
			return nil, ComparePreviewOutput{}, err
		}
		candPath = rOut.PNGPath
		axNodes = convertAccessibilityNodes(nodes)
	}

	refImg, refBytes, err := decodePNGFile(args.ReferencePNG)
	if err != nil {
		return nil, ComparePreviewOutput{}, fmt.Errorf("read reference_png: %w", err)
	}
	candImg, candBytes, err := decodePNGFile(candPath)
	if err != nil {
		return nil, ComparePreviewOutput{}, fmt.Errorf("read candidate_png: %w", err)
	}

	tol := uint8(2)
	if args.PixelTolerance > 0 {
		if args.PixelTolerance > 255 {
			tol = 255
		} else {
			tol = uint8(args.PixelTolerance)
		}
	}
	maxChanged := args.MaxChangedPct
	if maxChanged <= 0 {
		maxChanged = 0.5
	}

	diff := visualoracle.CompareImages(refImg, candImg, axNodes, scale, tol, maxChanged)
	if visualoracle.DetectColorSpace(refBytes) != visualoracle.DetectColorSpace(candBytes) {
		diff.ColorSpaceMismatch = true
	}

	var assertions []visualoracle.AssertionResult
	passed := diff.Passed
	if len(args.Assert) > 0 {
		audit := visualoracle.Audit(candImg, candBytes, axNodes, scale, "AA")
		assertions = visualoracle.EvaluateAssertions(args.Assert, audit, &diff, axNodes, scale)
		for _, a := range assertions {
			if !a.Passed {
				passed = false
			}
		}
	}

	includeHeatmap := true
	if args.IncludeHeatmap != nil {
		includeHeatmap = *args.IncludeHeatmap
	}
	var heatmapPath string
	var heatmapBytes []byte
	if includeHeatmap || args.HeatmapPath != "" {
		hm := visualoracle.RenderDiffHeatmap(refImg, candImg)
		var buf bytes.Buffer
		if err := png.Encode(&buf, hm); err != nil {
			return nil, ComparePreviewOutput{}, fmt.Errorf("encode diff heatmap: %w", err)
		}
		heatmapBytes = buf.Bytes()
		heatmapPath = args.HeatmapPath
		if heatmapPath == "" {
			f, err := os.CreateTemp("", "swiftpreview-heatmap-*.png")
			if err != nil {
				return nil, ComparePreviewOutput{}, fmt.Errorf("create temp heatmap path: %w", err)
			}
			heatmapPath = f.Name()
			_ = f.Close()
		} else if err := os.MkdirAll(filepath.Dir(heatmapPath), 0o755); err != nil {
			return nil, ComparePreviewOutput{}, fmt.Errorf("create heatmap dir: %w", err)
		}
		if err := os.WriteFile(heatmapPath, heatmapBytes, 0o644); err != nil {
			return nil, ComparePreviewOutput{}, fmt.Errorf("write diff heatmap: %w", err)
		}
	}

	out := ComparePreviewOutput{
		ReferencePNG: args.ReferencePNG,
		CandidatePNG: candPath,
		HeatmapPath:  heatmapPath,
		Passed:       passed,
		ChangedPct:   diff.ChangedPct,
		SSIM:         diff.SSIM,
		DeltaE:       diff.MeanDeltaE,
		Hotspots:     diff.Hotspots,
		Diff:         diff,
		Assertions:   assertions,
	}

	metaJSON, err := json.Marshal(out)
	if err != nil {
		return nil, ComparePreviewOutput{}, err
	}
	content := []mcp.Content{&mcp.TextContent{Text: string(metaJSON)}}
	shouldAttach := policy == "always" || (policy == "on_fail" && !passed)
	if shouldAttach && len(heatmapBytes) > 0 {
		content = append(content, &mcp.ImageContent{Data: heatmapBytes, MIMEType: "image/png"})
	}
	return &mcp.CallToolResult{Content: content}, out, nil
}

func decodePNGFile(path string) (image.Image, []byte, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, nil, err
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, nil, fmt.Errorf("decode png %q: %w", path, err)
	}
	return img, data, nil
}

func convertAccessibilityNodes(nodes []ui.AccessibilityNode) []visualoracle.Node {
	if len(nodes) == 0 {
		return nil
	}
	out := make([]visualoracle.Node, len(nodes))
	for i, n := range nodes {
		out[i] = visualoracle.Node{
			Role:   n.Role,
			Label:  n.Label,
			Title:  n.Title,
			Value:  n.Value,
			X:      n.X,
			Y:      n.Y,
			Width:  n.Width,
			Height: n.Height,
			Depth:  n.Depth,
		}
	}
	return out
}

func normalizeImagePolicy(s string) (string, error) {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "", "always":
		return "always", nil
	case "on_fail", "on-fail", "onfail":
		return "on_fail", nil
	case "never":
		return "never", nil
	default:
		return "", fmt.Errorf("invalid image_policy %q: must be \"always\", \"on_fail\", or \"never\"", s)
	}
}
