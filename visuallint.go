//go:build darwin && arm64

package main

import (
	"fmt"
	"image/png"
	"os"

	"github.com/tmc/swiftpreview/internal/visualoracle"
)

// VisualLintReport summarizes lightweight visual-lint checks run on a rendered PNG.
type VisualLintReport struct {
	Blank                   bool     `json:"blank"`
	PlaceholderYellowPixels int      `json:"placeholder_yellow_pixels"`
	ColoredPixels           int      `json:"colored_pixels"`
	LargeBlackRegion        bool     `json:"large_black_region,omitempty"`
	Overflow                bool     `json:"overflow,omitempty"`
	Warnings                []string `json:"warnings,omitempty"`
}

// CheckOverflow reports whether a view's intrinsic fitting size exceeds the
// rendered frame size by more than 1pt along either axis.
func CheckOverflow(renderW, renderH, fittingW, fittingH float64) (string, bool) {
	iss, ok := visualoracle.CheckOverflow(renderW, renderH, fittingW, fittingH)
	if !ok {
		return "", false
	}
	return iss.Message, true
}

// RecordOverflow checks whether fittingW x fittingH exceeds renderW x renderH
// by more than 1pt and, when it does, marks Overflow and appends a warning.
func (r *VisualLintReport) RecordOverflow(renderW, renderH, fittingW, fittingH float64) bool {
	msg, ok := CheckOverflow(renderW, renderH, fittingW, fittingH)
	if !ok {
		return false
	}
	r.Overflow = true
	r.Warnings = append(r.Warnings, msg)
	return true
}

// LintPNG decodes the PNG at path and checks for AppKit/ImageRenderer
// placeholder-yellow pixels, blank or near-empty frames, and large uniform
// pure-black region artifacts.
func LintPNG(path string) (VisualLintReport, error) {
	f, err := os.Open(path)
	if err != nil {
		return VisualLintReport{}, fmt.Errorf("open png: %w", err)
	}
	defer f.Close()

	img, err := png.Decode(f)
	if err != nil {
		return VisualLintReport{}, fmt.Errorf("decode png: %w", err)
	}

	bounds := img.Bounds()
	var report VisualLintReport
	if bounds.Empty() {
		report.Blank = true
		report.Warnings = append(report.Warnings, "frame appears blank or near-empty (0 non-background pixels)")
		return report, nil
	}

	bgR16, bgG16, bgB16, bgA16 := img.At(bounds.Min.X, bounds.Min.Y).RGBA()
	bgR, bgG, bgB, bgA := uint8(bgR16>>8), uint8(bgG16>>8), uint8(bgB16>>8), uint8(bgA16>>8)

	for y := bounds.Min.Y; y < bounds.Max.Y; y++ {
		for x := bounds.Min.X; x < bounds.Max.X; x++ {
			r16, g16, b16, a16 := img.At(x, y).RGBA()
			r, g, b, a := uint8(r16>>8), uint8(g16>>8), uint8(b16>>8), uint8(a16>>8)

			if a > 200 && r >= 240 && g >= 190 && g <= 220 && b <= 30 {
				report.PlaceholderYellowPixels++
			}
			if absDiffU8(r, bgR) > 6 || absDiffU8(g, bgG) > 6 || absDiffU8(b, bgB) > 6 || absDiffU8(a, bgA) > 6 {
				report.ColoredPixels++
			}
		}
	}

	if report.PlaceholderYellowPixels > 40 {
		report.Warnings = append(report.Warnings, fmt.Sprintf(
			"detected %d placeholder-yellow pixels (possible ImageRenderer unsupported view); try -renderer hosting",
			report.PlaceholderYellowPixels,
		))
	}
	if report.ColoredPixels < 100 {
		report.Blank = true
		report.Warnings = append(report.Warnings, fmt.Sprintf(
			"frame appears blank or near-empty (%d non-background pixels)",
			report.ColoredPixels,
		))
	}
	if iss, ok := visualoracle.DetectLargeBlackRegion(img); ok {
		report.LargeBlackRegion = true
		report.Warnings = append(report.Warnings, iss.Message)
	}

	return report, nil
}

func absDiffU8(a, b uint8) uint8 {
	if a > b {
		return a - b
	}
	return b - a
}
