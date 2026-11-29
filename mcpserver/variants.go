//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"fmt"
	"image/png"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/tmc/swiftpreview/internal/visualoracle"
	ui "github.com/tmc/swiftui"
)

// PreviewActionInput describes one step in a headless interaction reel passed
// to render_preview or edit_and_render.
type PreviewActionInput struct {
	Kind     string  `json:"kind" jsonschema:"Action kind: snapshot, click, drag, or wait"`
	Label    string  `json:"label,omitempty" jsonschema:"Accessibility element label/title/value for click actions"`
	X        float64 `json:"x,omitempty" jsonschema:"Top-left root-relative X point for click or drag start"`
	Y        float64 `json:"y,omitempty" jsonschema:"Top-left root-relative Y point for click or drag start"`
	ToX      float64 `json:"to_x,omitempty" jsonschema:"Top-left root-relative X point for drag end"`
	ToY      float64 `json:"to_y,omitempty" jsonschema:"Top-left root-relative Y point for drag end"`
	Duration string  `json:"duration,omitempty" jsonschema:"Runloop pump duration for wait or drag (e.g. 200ms or 0.5s)"`
	OutPath  string  `json:"out_path,omitempty" jsonschema:"Optional output PNG path for snapshot actions"`
}

func parseActionsInput(in []PreviewActionInput) ([]ui.PreviewAction, []workerActionReq, error) {
	if len(in) == 0 {
		return nil, nil, nil
	}
	uiActs := make([]ui.PreviewAction, 0, len(in))
	wActs := make([]workerActionReq, 0, len(in))
	for i, a := range in {
		kind := strings.ToLower(strings.TrimSpace(a.Kind))
		switch kind {
		case "snapshot", "click", "drag", "wait":
		default:
			return nil, nil, fmt.Errorf("actions[%d]: invalid kind %q (must be snapshot, click, drag, or wait)", i, a.Kind)
		}
		var dur time.Duration
		if strings.TrimSpace(a.Duration) != "" {
			d, err := parseDurationString(a.Duration)
			if err != nil {
				return nil, nil, fmt.Errorf("actions[%d]: invalid duration %q: %w", i, a.Duration, err)
			}
			dur = d
		}
		uiActs = append(uiActs, ui.PreviewAction{
			Kind:     kind,
			Label:    a.Label,
			X:        a.X,
			Y:        a.Y,
			ToX:      a.ToX,
			ToY:      a.ToY,
			Duration: dur,
			OutPath:  a.OutPath,
		})
		wActs = append(wActs, workerActionReq{
			Kind:       kind,
			Label:      a.Label,
			X:          a.X,
			Y:          a.Y,
			ToX:        a.ToX,
			ToY:        a.ToY,
			DurationMS: dur.Milliseconds(),
			OutPath:    a.OutPath,
		})
	}
	return uiActs, wActs, nil
}

// applyVariantSpec clones base params and applies a variant token such as
// "light", "dark", "compact", "large", "ax", "fit", "320x240", or combinations
// like "dark-ax" or "light-800x600".
func applyVariantSpec(base renderParams, spec string) (renderParams, string, error) {
	p := base
	trimmed := strings.TrimSpace(spec)
	if trimmed == "" {
		return p, "", fmt.Errorf("empty variant name")
	}
	parts := strings.FieldsFunc(strings.ToLower(trimmed), func(r rune) bool {
		return r == '+' || r == '-' || r == ',' || r == ' '
	})
	for _, tok := range parts {
		switch tok {
		case "light":
			p.schemeName = "light"
			p.scheme = ui.ColorSchemeLight
		case "dark":
			p.schemeName = "dark"
			p.scheme = ui.ColorSchemeDark
		case "compact", "small":
			p.width = 320
			p.height = 240
			p.fit = false
		case "large", "wide":
			p.width = 960
			p.height = 640
			p.fit = false
		case "ax", "accessibility", "hc", "highcontrast":
			p.accessibilityMode = true
			p.includeAccessibilityTree = true
		case "high", "contrast":
			// Allow "high-contrast" split on '-'
			p.accessibilityMode = true
			p.includeAccessibilityTree = true
		case "fit":
			p.fit = true
		case "srgb":
			p.colorSpace = "srgb"
		case "p3":
			p.colorSpace = "p3"
		default:
			if w, h, ok := parseWxH(tok); ok {
				p.width = w
				p.height = h
				p.fit = false
			} else {
				return p, "", fmt.Errorf("unknown variant %q", spec)
			}
		}
	}
	return p, trimmed, nil
}

func parseWxH(s string) (float64, float64, bool) {
	wStr, hStr, ok := strings.Cut(s, "x")
	if !ok {
		return 0, 0, false
	}
	w, err1 := strconv.ParseFloat(wStr, 64)
	h, err2 := strconv.ParseFloat(hStr, 64)
	if err1 != nil || err2 != nil || w <= 0 || h <= 0 {
		return 0, 0, false
	}
	return w, h, true
}

func normalizeExportFormat(s string) (string, error) {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "", "png":
		return "png", nil
	case "pdf":
		return "pdf", nil
	case "apng":
		return "apng", nil
	default:
		return "", fmt.Errorf("invalid export_format %q: must be \"png\", \"pdf\", or \"apng\"", s)
	}
}

func normalizeBackend(s string) (string, error) {
	switch strings.ToLower(strings.TrimSpace(s)) {
	case "", "direct":
		return "direct", nil
	case "xcode":
		return "xcode", nil
	default:
		return "", fmt.Errorf("invalid backend %q: must be \"direct\" or \"xcode\"", s)
	}
}

func writeContactSheetPNG(outPath string, panels []visualoracle.SheetPanel) (string, []byte, error) {
	cols := len(panels)
	if cols > 3 {
		cols = 3
	}
	if cols < 1 {
		cols = 1
	}
	sheet := visualoracle.StitchContactSheet(panels, cols)
	var buf bytes.Buffer
	if err := png.Encode(&buf, sheet); err != nil {
		return "", nil, fmt.Errorf("encode contact sheet: %w", err)
	}
	data := buf.Bytes()
	if outPath == "" {
		f, err := os.CreateTemp("", "swiftpreview-sheet-*.png")
		if err != nil {
			return "", nil, fmt.Errorf("create temp contact sheet: %w", err)
		}
		outPath = f.Name()
		_ = f.Close()
	} else if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
		return "", nil, fmt.Errorf("create contact sheet dir: %w", err)
	}
	if err := os.WriteFile(outPath, data, 0o644); err != nil {
		return "", nil, fmt.Errorf("write contact sheet: %w", err)
	}
	return outPath, data, nil
}
