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
