package mcpserver

import (
	"fmt"
	"math"
	"strings"
)

// renderOverrides describes active non-default render overrides for metadata
// reporting (applied_overrides) and override-tagged snapshot filenames
// (matching Xcode 27.3 176531615, e.g. Name-dark-600x400-ax.png).
type renderOverrides struct {
	ColorScheme       string
	Width             float64
	Height            float64
	ExplicitSize      bool
	Fit               bool
	Scale             float64
	ExplicitScale     bool
	ColorSpace        string
	AccessibilityMode bool
	Variant           string
}

func (o renderOverrides) tags() []string {
	var tags []string
	if v := strings.TrimSpace(o.Variant); v != "" {
		tags = append(tags, sanitizeFilenamePortable(v))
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

func overrideTaggedFilename(index int, previewName string, overrides renderOverrides, ext string) string {
	if ext == "" {
		ext = ".png"
	}
	if !strings.HasPrefix(ext, ".") {
		ext = "." + ext
	}
	base := sanitizeFilenamePortable(previewName)
	if index >= 0 {
		base = fmt.Sprintf("%02d-%s", index, base)
	}
	if tags := overrides.tags(); len(tags) > 0 {
		base += "-" + strings.Join(tags, "-")
	}
	return base + ext
}

func sanitizeFilenamePortable(name string) string {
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
