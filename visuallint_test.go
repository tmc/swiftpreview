//go:build darwin && arm64

package main

import (
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writeTestPNG(t *testing.T, img image.Image) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "test.png")
	f, err := os.Create(p)
	if err != nil {
		t.Fatalf("create png: %v", err)
	}
	if err := png.Encode(f, img); err != nil {
		f.Close()
		t.Fatalf("encode png: %v", err)
	}
	if err := f.Close(); err != nil {
		t.Fatalf("close png: %v", err)
	}
	return p
}

func TestLintPNG_CleanCard(t *testing.T) {
	img := image.NewNRGBA(image.Rect(0, 0, 100, 100))
	bg := color.NRGBA{R: 26, G: 26, B: 28, A: 255}
	card := color.NRGBA{R: 50, G: 120, B: 220, A: 255}
	for y := 0; y < 100; y++ {
		for x := 0; x < 100; x++ {
			if x >= 20 && x < 80 && y >= 20 && y < 80 {
				img.SetNRGBA(x, y, card)
			} else {
				img.SetNRGBA(x, y, bg)
			}
		}
	}

	report, err := LintPNG(writeTestPNG(t, img))
	if err != nil {
		t.Fatalf("LintPNG: %v", err)
	}
	if report.Blank {
		t.Fatalf("expected Blank=false, got true")
	}
	if report.PlaceholderYellowPixels != 0 {
		t.Fatalf("expected 0 placeholder pixels, got %d", report.PlaceholderYellowPixels)
	}
	if report.ColoredPixels != 3600 {
		t.Fatalf("expected 3600 colored pixels, got %d", report.ColoredPixels)
	}
	if len(report.Warnings) != 0 {
		t.Fatalf("expected no warnings, got %v", report.Warnings)
	}
}

func TestLintPNG_BlankImage(t *testing.T) {
	img := image.NewNRGBA(image.Rect(0, 0, 80, 80))
	bg := color.NRGBA{R: 255, G: 255, B: 255, A: 255}
	for y := 0; y < 80; y++ {
		for x := 0; x < 80; x++ {
			img.SetNRGBA(x, y, bg)
		}
	}

	report, err := LintPNG(writeTestPNG(t, img))
	if err != nil {
		t.Fatalf("LintPNG: %v", err)
	}
	if !report.Blank {
		t.Fatalf("expected Blank=true, got false")
	}
	if report.ColoredPixels != 0 {
		t.Fatalf("expected 0 colored pixels, got %d", report.ColoredPixels)
	}
	if len(report.Warnings) == 0 || !strings.Contains(report.Warnings[0], "blank") {
		t.Fatalf("expected blank warning, got %v", report.Warnings)
	}
}

func TestLintPNG_PlaceholderYellow(t *testing.T) {
	img := image.NewNRGBA(image.Rect(0, 0, 100, 100))
	bg := color.NRGBA{R: 26, G: 26, B: 28, A: 255}
	yellow := color.NRGBA{R: 255, G: 204, B: 0, A: 255}
	for y := 0; y < 100; y++ {
		for x := 0; x < 100; x++ {
			if x >= 30 && x < 50 && y >= 30 && y < 50 {
				img.SetNRGBA(x, y, yellow)
			} else {
				img.SetNRGBA(x, y, bg)
			}
		}
	}

	report, err := LintPNG(writeTestPNG(t, img))
	if err != nil {
		t.Fatalf("LintPNG: %v", err)
	}
	if report.Blank {
		t.Fatalf("expected Blank=false, got true")
	}
	if report.PlaceholderYellowPixels != 400 {
		t.Fatalf("expected 400 placeholder pixels, got %d", report.PlaceholderYellowPixels)
	}
	if len(report.Warnings) == 0 || !strings.Contains(report.Warnings[0], "placeholder-yellow") {
		t.Fatalf("expected placeholder-yellow warning, got %v", report.Warnings)
	}
}

func TestCheckOverflow(t *testing.T) {
	tests := []struct {
		name                         string
		renderW, renderH, fitW, fitH float64
		wantOverflow                 bool
	}{
		{"exact_fit", 320, 240, 320, 240, false},
		{"within_1pt_tolerance", 320, 240, 321, 241, false},
		{"smaller_intrinsic", 640, 480, 300, 200, false},
		{"width_overflow", 320, 240, 360, 240, true},
		{"height_overflow", 320, 240, 320, 300, true},
		{"both_overflow", 320, 240, 400, 320, true},
		{"zero_fitting_ignored", 320, 240, 0, 0, false},
		{"zero_render_ignored", 0, 0, 320, 240, false},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			msg, got := CheckOverflow(tt.renderW, tt.renderH, tt.fitW, tt.fitH)
			if got != tt.wantOverflow {
				t.Fatalf("CheckOverflow(%v,%v,%v,%v) = %v (%q), want %v",
					tt.renderW, tt.renderH, tt.fitW, tt.fitH, got, msg, tt.wantOverflow)
			}
			var rep VisualLintReport
			rec := rep.RecordOverflow(tt.renderW, tt.renderH, tt.fitW, tt.fitH)
			if rec != tt.wantOverflow || rep.Overflow != tt.wantOverflow {
				t.Fatalf("RecordOverflow = %v (Overflow=%v), want %v", rec, rep.Overflow, tt.wantOverflow)
			}
			if tt.wantOverflow && (len(rep.Warnings) == 0 || !strings.Contains(rep.Warnings[0], "overflow")) {
				t.Fatalf("expected overflow warning, got %v", rep.Warnings)
			}
		})
	}
}

func TestLintPNG_LargeBlackRegion(t *testing.T) {
	tests := []struct {
		name      string
		build     func() *image.NRGBA
		wantBlack bool
	}{
		{
			name: "dark_mode_selection_black_bar",
			build: func() *image.NRGBA {
				img := image.NewNRGBA(image.Rect(0, 0, 200, 120))
				bg := color.NRGBA{R: 30, G: 30, B: 30, A: 255} // #1E1E1E
				bar := color.NRGBA{R: 0, G: 0, B: 0, A: 255}
				for y := 0; y < 120; y++ {
					for x := 0; x < 200; x++ {
						if x >= 10 && x < 190 && y >= 40 && y < 68 {
							img.SetNRGBA(x, y, bar)
						} else {
							img.SetNRGBA(x, y, bg)
						}
					}
				}
				return img
			},
			wantBlack: true,
		},
		{
			name: "light_mode_segmented_picker_black_row",
			build: func() *image.NRGBA {
				img := image.NewNRGBA(image.Rect(0, 0, 200, 120))
				bg := color.NRGBA{R: 245, G: 245, B: 247, A: 255}
				bar := color.NRGBA{R: 2, G: 2, B: 2, A: 255}
				for y := 0; y < 120; y++ {
					for x := 0; x < 200; x++ {
						if x >= 20 && x < 180 && y >= 20 && y < 44 {
							img.SetNRGBA(x, y, bar)
						} else {
							img.SetNRGBA(x, y, bg)
						}
					}
				}
				return img
			},
			wantBlack: true,
		},
		{
			name: "normal_dark_mode_card_no_false_positive",
			build: func() *image.NRGBA {
				img := image.NewNRGBA(image.Rect(0, 0, 200, 120))
				bg := color.NRGBA{R: 30, G: 30, B: 30, A: 255}
				card := color.NRGBA{R: 44, G: 44, B: 46, A: 255}
				divider := color.NRGBA{R: 0, G: 0, B: 0, A: 255}
				for y := 0; y < 120; y++ {
					for x := 0; x < 200; x++ {
						switch {
						case y == 60 || y == 61: // 2px hairline divider (< 18px)
							img.SetNRGBA(x, y, divider)
						case x >= 20 && x < 180 && y >= 16 && y < 104:
							img.SetNRGBA(x, y, card)
						default:
							img.SetNRGBA(x, y, bg)
						}
					}
				}
				return img
			},
			wantBlack: false,
		},
		{
			name: "intentional_pure_black_oled_canvas",
			build: func() *image.NRGBA {
				img := image.NewNRGBA(image.Rect(0, 0, 200, 120))
				bg := color.NRGBA{R: 0, G: 0, B: 0, A: 255}
				fg := color.NRGBA{R: 240, G: 240, B: 245, A: 255}
				for y := 0; y < 120; y++ {
					for x := 0; x < 200; x++ {
						if x >= 40 && x < 160 && y >= 40 && y < 80 {
							img.SetNRGBA(x, y, fg)
						} else {
							img.SetNRGBA(x, y, bg)
						}
					}
				}
				return img
			},
			wantBlack: false,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			report, err := LintPNG(writeTestPNG(t, tt.build()))
			if err != nil {
				t.Fatalf("LintPNG: %v", err)
			}
			if report.LargeBlackRegion != tt.wantBlack {
				t.Fatalf("LargeBlackRegion = %v, want %v (warnings=%v)",
					report.LargeBlackRegion, tt.wantBlack, report.Warnings)
			}
		})
	}
}
