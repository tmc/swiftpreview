package mcpserver

import (
	"fmt"
	"image/png"
	"os"

	"github.com/tmc/swiftpreview/internal/visualoracle"
)

// VisualLintReport summarizes lightweight automated visual checks on a rendered PNG.
type VisualLintReport struct {
	BlankFrame        bool     `json:"blank_frame,omitempty"`
	PlaceholderPixels int      `json:"placeholder_pixels,omitempty"`
	LargeBlackRegion  bool     `json:"large_black_region,omitempty"`
	IntrinsicOverflow bool     `json:"intrinsic_overflow,omitempty"`
	Warnings          []string `json:"warnings,omitempty"`
}

// recordOverflow checks whether fittingW x fittingH exceeds renderW x renderH
// by more than 1pt and appends a warning to r.
func (r *VisualLintReport) recordOverflow(renderW, renderH, fittingW, fittingH float64) (string, bool) {
	if r == nil {
		return "", false
	}
	iss, ok := visualoracle.CheckOverflow(renderW, renderH, fittingW, fittingH)
	if !ok {
		return "", false
	}
	r.IntrinsicOverflow = true
	r.Warnings = append(r.Warnings, iss.Message)
	return iss.Message, true
}

// lintPNG decodes a rendered PNG and checks for completely uniform/blank frames
// and SwiftUI ImageRenderer placeholder-yellow (255, 204, 0) pixels.
func lintPNG(path string) *VisualLintReport {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer func() { _ = f.Close() }()

	img, err := png.Decode(f)
	if err != nil {
		return nil
	}

	bounds := img.Bounds()
	if bounds.Empty() {
		return &VisualLintReport{
			BlankFrame: true,
			Warnings:   []string{"rendered PNG has empty bounds"},
		}
	}

	var (
		minR, maxR uint8 = 255, 0
		minG, maxG uint8 = 255, 0
		minB, maxB uint8 = 255, 0
		minA, maxA uint8 = 255, 0
	)
	placeholderPixels := 0

	for y := bounds.Min.Y; y < bounds.Max.Y; y++ {
		for x := bounds.Min.X; x < bounds.Max.X; x++ {
			r16, g16, b16, a16 := img.At(x, y).RGBA()
			r, g, b, a := uint8(r16>>8), uint8(g16>>8), uint8(b16>>8), uint8(a16>>8)

			if r < minR {
				minR = r
			}
			if r > maxR {
				maxR = r
			}
			if g < minG {
				minG = g
			}
			if g > maxG {
				maxG = g
			}
			if b < minB {
				minB = b
			}
			if b > maxB {
				maxB = b
			}
			if a < minA {
				minA = a
			}
			if a > maxA {
				maxA = a
			}

			// Detect ImageRenderer unsupported-view placeholder yellow ~(255, 204, 0).
			if r >= 249 && g >= 196 && g <= 212 && b <= 10 && a >= 250 {
				placeholderPixels++
			}
		}
	}

	blank := (maxR-minR <= 1) && (maxG-minG <= 1) && (maxB-minB <= 1) && (maxA-minA <= 1)
	report := &VisualLintReport{
		BlankFrame:        blank,
		PlaceholderPixels: placeholderPixels,
	}
	if blank {
		report.Warnings = append(report.Warnings, "rendered frame is uniform/blank")
	}
	if placeholderPixels >= 16 {
		report.Warnings = append(report.Warnings, fmt.Sprintf("detected %d placeholder-yellow pixels (possible ImageRenderer unsupported view; use renderer=\"hosting\" or capture_mode=\"window\")", placeholderPixels))
	}
	if iss, ok := visualoracle.DetectLargeBlackRegion(img); ok {
		report.LargeBlackRegion = true
		report.Warnings = append(report.Warnings, iss.Message)
	}
	return report
}
