//go:build darwin && arm64

package main

import (
	"fmt"
	"math"
	"strings"

	"github.com/tmc/swiftui/preview"
)

// renderOverrides captures explicit preview render overrides for metadata
// reporting (applied_overrides) and override-tagged snapshot filenames
// (matching Xcode 27.3 176531615, e.g. Name-dark-600x400-ax.png).
type renderOverrides struct {
	ColorScheme       string // non-empty when explicitly overridden
	Width             float64
	Height            float64
	ExplicitSize      bool
	Fit               bool
	Scale             float64
	ExplicitScale     bool
	ColorSpace        string // non-empty when explicitly overridden to non-default (e.g. "srgb")
	AccessibilityMode bool
	Variant           string
}

// tags returns deterministic short tags for each active override.
func (o renderOverrides) tags() []string {
	var tags []string
	if v := strings.TrimSpace(o.Variant); v != "" {
		tags = append(tags, sanitizeName(v))
	}
	if cs := strings.ToLower(strings.TrimSpace(o.ColorScheme)); cs == "dark" || cs == "light" {
		tags = append(tags, cs)
	}
	if o.Fit {
		tags = append(tags, "fit")
	} else if o.ExplicitSize && o.Width > 0 && o.Height > 0 {
		tags = append(tags, fmt.Sprintf("%dx%d", int(math.Round(o.Width)), int(math.Round(o.Height))))
	}
	if o.ExplicitScale && o.Scale > 0 && math.Abs(o.Scale-2) > 1e-6 {
		if math.Abs(o.Scale-math.Round(o.Scale)) < 1e-6 {
			tags = append(tags, fmt.Sprintf("%dx", int(math.Round(o.Scale))))
		} else {
			tags = append(tags, fmt.Sprintf("%.1fx", o.Scale))
		}
	}
	if cs := strings.ToLower(strings.TrimSpace(o.ColorSpace)); cs == "srgb" {
		tags = append(tags, "srgb")
	}
	if o.AccessibilityMode {
		tags = append(tags, "ax")
	}
	return tags
}

// appliedOverrides returns human-readable key=value or tag descriptions of
// active render overrides for JSON metadata output.
func (o renderOverrides) appliedOverrides() []string {
	var out []string
	if v := strings.TrimSpace(o.Variant); v != "" {
		out = append(out, "variant="+v)
	}
	if cs := strings.ToLower(strings.TrimSpace(o.ColorScheme)); cs == "dark" || cs == "light" {
		out = append(out, "color_scheme="+cs)
	}
	if o.Fit {
		out = append(out, "fit=true")
	} else if o.ExplicitSize && o.Width > 0 && o.Height > 0 {
		out = append(out, fmt.Sprintf("size=%dx%d", int(math.Round(o.Width)), int(math.Round(o.Height))))
	}
	if o.ExplicitScale && o.Scale > 0 && math.Abs(o.Scale-2) > 1e-6 {
		out = append(out, fmt.Sprintf("scale=%g", o.Scale))
	}
	if cs := strings.ToLower(strings.TrimSpace(o.ColorSpace)); cs == "srgb" {
		out = append(out, "color_space=srgb")
	}
	if o.AccessibilityMode {
		out = append(out, "accessibility_mode=true")
	}
	return out
}

// overrideTaggedFilename builds a deterministic snapshot filename incorporating
// any active override tags (for example "00-card-dark-600x400-ax.png").
// If index < 0, the numeric prefix is omitted ("card-dark-600x400-ax.png").
func overrideTaggedFilename(index int, previewName string, overrides renderOverrides, ext string) string {
	if ext == "" {
		ext = ".png"
	}
	if !strings.HasPrefix(ext, ".") {
		ext = "." + ext
	}
	base := sanitizeName(previewName)
	if index >= 0 {
		base = fmt.Sprintf("%02d-%s", index, base)
	}
	if tags := overrides.tags(); len(tags) > 0 {
		base += "-" + strings.Join(tags, "-")
	}
	return base + ext
}

// formatCompileError enriches swiftc errors with parsed diagnostic hints when
// preview.ParseDiagnostics recognizes structured compiler diagnostics.
func formatCompileError(err error) error {
	if err == nil {
		return nil
	}
	diags := preview.ParseDiagnostics(err.Error())
	if len(diags) == 0 {
		return err
	}
	var hints []string
	seen := make(map[string]bool)
	for _, d := range diags {
		if d.Hint != "" && !seen[d.Hint] {
			seen[d.Hint] = true
			hints = append(hints, d.Hint)
		}
	}
	if len(hints) == 0 {
		return err
	}
	return fmt.Errorf("%w\nHints:\n  - %s", err, strings.Join(hints, "\n  - "))
}
