package previewtest

import (
	"fmt"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type spyTB struct {
	testing.TB
	errors []string
	fatals []string
}

func (s *spyTB) Helper() {}

func (s *spyTB) Errorf(format string, args ...any) {
	s.errors = append(s.errors, fmt.Sprintf(format, args...))
}

func (s *spyTB) Fatalf(format string, args ...any) {
	s.fatals = append(s.fatals, fmt.Sprintf(format, args...))
}

func writePNG(t *testing.T, dir, name string, img image.Image) string {
	t.Helper()
	p := filepath.Join(dir, name)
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

func makeRectImage(w, h int, bg, fg color.NRGBA, fgRect image.Rectangle) *image.NRGBA {
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			if image.Pt(x, y).In(fgRect) {
				img.SetNRGBA(x, y, fg)
			} else {
				img.SetNRGBA(x, y, bg)
			}
		}
	}
	return img
}

func TestRender(t *testing.T) {
	dir := t.TempDir()
	fakePNG := writePNG(t, dir, "00-card.png", makeRectImage(
		120, 80,
		color.NRGBA{R: 30, G: 30, B: 30, A: 255},
		color.NRGBA{R: 60, G: 130, B: 230, A: 255},
		image.Rect(20, 20, 100, 60),
	))

	// Fake swiftpreview executable that validates arguments and outputs render JSON.
	fakeBin := filepath.Join(dir, "swiftpreview-fake")
	script := fmt.Sprintf(`#!/bin/sh
printf '{"compile_ms":42,"out_dir":"%s","renderer":"hosting","color_space":"display-p3","previews":[{"index":0,"name":"Card","location":"Card.swift:10","png_path":"%s","width":120,"height":80,"pixel_width":240,"pixel_height":160,"color_space":"display-p3","renderer":"hosting","render_ms":15}]}\n'
`, dir, fakePNG)
	if err := os.WriteFile(fakeBin, []byte(script), 0o755); err != nil {
		t.Fatalf("write fake bin: %v", err)
	}

	res := Render(t, "Card.swift", Options{
		Binary:   fakeBin,
		Name:     "Card",
		Scheme:   "dark",
		Fit:      true,
		Deps:     []string{"Tokens.swift"},
		OutDir:   dir,
		Renderer: "hosting",
	})
	if res.PNGPath != fakePNG {
		t.Fatalf("PNGPath = %q, want %q", res.PNGPath, fakePNG)
	}
	if res.CompileMS != 42 || len(res.Previews) != 1 || res.Previews[0].Name != "Card" {
		t.Fatalf("unexpected result: %+v", res)
	}
	AssertNotBlank(t, res.PNGPath)
	AssertNoPlaceholders(t, res.PNGPath)
	AssertNoBlackBars(t, res.PNGPath)
}

func TestAssertions(t *testing.T) {
	dir := t.TempDir()

	clean := writePNG(t, dir, "clean.png", makeRectImage(
		200, 120,
		color.NRGBA{R: 30, G: 30, B: 30, A: 255},
		color.NRGBA{R: 60, G: 130, B: 230, A: 255},
		image.Rect(30, 20, 170, 100),
	))
	blank := writePNG(t, dir, "blank.png", makeRectImage(
		100, 100,
		color.NRGBA{R: 255, G: 255, B: 255, A: 255},
		color.NRGBA{R: 255, G: 255, B: 255, A: 255},
		image.Rect(0, 0, 0, 0),
	))
	placeholder := writePNG(t, dir, "placeholder.png", makeRectImage(
		120, 120,
		color.NRGBA{R: 26, G: 26, B: 28, A: 255},
		color.NRGBA{R: 255, G: 204, B: 0, A: 255},
		image.Rect(30, 30, 60, 60),
	))
	blackBar := writePNG(t, dir, "blackbar.png", makeRectImage(
		200, 120,
		color.NRGBA{R: 30, G: 30, B: 30, A: 255},
		color.NRGBA{R: 0, G: 0, B: 0, A: 255},
		image.Rect(10, 40, 190, 68),
	))
	recolored := writePNG(t, dir, "recolored.png", makeRectImage(
		200, 120,
		color.NRGBA{R: 30, G: 30, B: 30, A: 255},
		color.NRGBA{R: 245, G: 230, B: 60, A: 255},
		image.Rect(30, 20, 170, 100),
	))

	tests := []struct {
		name     string
		run      func(tb testing.TB)
		wantFail bool
		wantSub  string
	}{
		{"not_blank_pass", func(tb testing.TB) { AssertNotBlank(tb, clean) }, false, ""},
		{"not_blank_fail", func(tb testing.TB) { AssertNotBlank(tb, blank) }, true, "blank"},
		{"no_placeholders_pass", func(tb testing.TB) { AssertNoPlaceholders(tb, clean) }, false, ""},
		{"no_placeholders_fail", func(tb testing.TB) { AssertNoPlaceholders(tb, placeholder) }, true, "placeholder-yellow"},
		{"no_black_bars_pass", func(tb testing.TB) { AssertNoBlackBars(tb, clean) }, false, ""},
		{"no_black_bars_fail", func(tb testing.TB) { AssertNoBlackBars(tb, blackBar) }, true, "pure-black"},
		{"golden_exact_pass", func(tb testing.TB) { AssertMatchesGolden(tb, clean, clean, 0.5) }, false, ""},
		{"golden_diff_fail", func(tb testing.TB) { AssertMatchesGolden(tb, recolored, clean, 1.0) }, true, "deltaE"},
		{"golden_size_mismatch_fail", func(tb testing.TB) { AssertMatchesGolden(tb, blank, clean, 1.0) }, true, "size"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			spy := &spyTB{TB: t}
			tt.run(spy)
			gotFail := len(spy.errors) > 0 || len(spy.fatals) > 0
			if gotFail != tt.wantFail {
				t.Fatalf("failed=%v (errors=%v, fatals=%v), want %v",
					gotFail, spy.errors, spy.fatals, tt.wantFail)
			}
			if tt.wantSub != "" && (len(spy.errors) == 0 || !strings.Contains(spy.errors[0], tt.wantSub)) {
				t.Fatalf("expected error containing %q, got %v", tt.wantSub, spy.errors)
			}
		})
	}
}
