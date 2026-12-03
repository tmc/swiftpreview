//go:build darwin && arm64

package notebooklm

import (
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

func init() { runtime.LockOSThread() }

// models is compiled as a dependency of every other file. It has no
// previews.
const models = "Models.swift"

const (
	renderScale = 2
	renderWait  = 1500 * time.Millisecond
	// Preview roots range from a 240-point sidebar to a 1200x780 window.
	minSide, maxWidth, maxHeight = 120, 1200, 800
)

type renderedPreview struct {
	file    string
	name    string
	pngPath string
	result  swiftui.RenderResult
	err     error
}

var (
	files []string
	// names and perFile cover every preview, rendered or not.
	names    []string
	perFile  = map[string]int{}
	rendered []renderedPreview
	setupErr error
)

// TestMain compiles every file into one module and renders every preview
// on the locked main thread, before the tests run on other goroutines.
// It renders only the previews whose subtests -run selects.
// Set SWIFTPREVIEW_NOTEBOOKLM_OUT to keep the PNGs.
func TestMain(m *testing.M) {
	flag.Parse()
	tmpDir, err := os.MkdirTemp("", "swiftpreview-notebooklm-test-")
	if err != nil {
		setupErr = err
		os.Exit(m.Run())
	}
	outDir := os.Getenv("SWIFTPREVIEW_NOTEBOOKLM_OUT")
	if outDir == "" {
		outDir = filepath.Join(tmpDir, "png")
	}
	setupErr = renderAll(filepath.Join(tmpDir, "cache"), outDir)
	code := m.Run()
	_ = os.RemoveAll(tmpDir)
	os.Exit(code)
}

func renderAll(cacheDir, outDir string) error {
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		return err
	}
	all, err := filepath.Glob("*.swift")
	if err != nil {
		return err
	}
	for _, f := range all {
		if f != models {
			files = append(files, f)
		}
	}
	bundle, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir: cacheDir,
		DepFiles: []string{models},
	}, files...)
	if err != nil {
		return fmt.Errorf("compile: %w", err)
	}
	entries := bundle.Entries()
	slices.SortFunc(entries, func(a, b *preview.Entry) int {
		if c := strings.Compare(filepath.Base(a.FileID), filepath.Base(b.FileID)); c != 0 {
			return c
		}
		return a.Line - b.Line
	})
	for i, e := range entries {
		names = append(names, e.Name)
		perFile[filepath.Base(e.FileID)]++
		if !selected("TestPreviews", slug(e.Name)) {
			continue
		}
		p := renderedPreview{
			file:    filepath.Base(e.FileID),
			name:    e.Name,
			pngPath: filepath.Join(outDir, fmt.Sprintf("%03d-%s.png", i, slug(e.Name))),
		}
		// Light only: NavigationSplitView ignores the dark appearance
		// offscreen (GAPS.md).
		p.result, p.err = swiftui.RenderHostingPNG(p.pngPath, e.View(), swiftui.RenderOptions{
			Scale: renderScale,
			Fit:   true,
			Wait:  renderWait,
		})
		rendered = append(rendered, p)
	}
	return nil
}

// selected reports whether the -run pattern selects subtest sub of test.
func selected(test, sub string) bool {
	parts := strings.Split(flag.Lookup("test.run").Value.String(), "/")
	for i, name := range []string{test, sub} {
		if i >= len(parts) || parts[i] == "" {
			continue
		}
		if re, err := regexp.Compile(parts[i]); err == nil && !re.MatchString(name) {
			return false
		}
	}
	return true
}

func slug(name string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(name) {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
		case b.Len() > 0 && !strings.HasSuffix(b.String(), "-"):
			b.WriteByte('-')
		}
	}
	return strings.TrimSuffix(b.String(), "-")
}

func TestPreviews(t *testing.T) {
	if setupErr != nil {
		t.Fatalf("setup: %v", setupErr)
	}
	seen := map[string]bool{}
	for _, name := range names {
		if seen[name] {
			t.Errorf("duplicate preview name %q", name)
		}
		seen[name] = true
	}
	for _, f := range files {
		if perFile[f] == 0 {
			t.Errorf("%s has no previews", f)
		}
	}
	for _, p := range rendered {
		t.Run(slug(p.name), func(t *testing.T) { checkPreview(t, p) })
	}
	t.Logf("rendered %d of %d previews in %d files", len(rendered), len(names), len(files))
}

func checkPreview(t *testing.T, p renderedPreview) {
	if p.err != nil {
		t.Fatalf("%s %q: render: %v", p.file, p.name, p.err)
	}
	if w, h := p.result.Width, p.result.Height; w < minSide || h < minSide || w > maxWidth || h > maxHeight {
		t.Errorf("%q: size %gx%g, want %d to %dx%d", p.name, w, h, minSide, maxWidth, maxHeight)
	}
	st, err := scanPNG(p.pngPath)
	if err != nil {
		t.Fatal(err)
	}
	switch {
	case st.placeholder >= minPlaceholder:
		t.Errorf("%q: draws the unavailable placeholder (%d pixels): %s", p.name, st.placeholder, p.pngPath)
	case st.nonBackground < minContent:
		t.Errorf("%q: nearly blank (%d non-background pixels, want >= %d): %s", p.name, st.nonBackground, minContent, p.pngPath)
	}
}

// pixelStats counts sampled pixels (every second row and column).
type pixelStats struct {
	// nonBackground differ from the top-left pixel.
	nonBackground int
	// placeholder match the yellow of the placeholder SwiftUI draws for
	// views it cannot render offscreen.
	placeholder int
}

const (
	minContent     = 2000
	minPlaceholder = 500
)

// placeholderYellow is the fill of SwiftUI's "unavailable" placeholder.
var placeholderYellow = color.NRGBA{255, 204, 0, 255}

func scanPNG(path string) (pixelStats, error) {
	var st pixelStats
	f, err := os.Open(path)
	if err != nil {
		return st, err
	}
	defer f.Close()
	img, err := png.Decode(f)
	if err != nil {
		return st, fmt.Errorf("decode %s: %w", path, err)
	}
	b := img.Bounds()
	bg := nrgba(img, b.Min)
	for y := b.Min.Y; y < b.Max.Y; y += 2 {
		for x := b.Min.X; x < b.Max.X; x += 2 {
			px := nrgba(img, image.Pt(x, y))
			if px.A == 0 {
				continue
			}
			if absDiff(px.R, bg.R) > 10 || absDiff(px.G, bg.G) > 10 || absDiff(px.B, bg.B) > 10 {
				st.nonBackground++
			}
			if px == placeholderYellow {
				st.placeholder++
			}
		}
	}
	return st, nil
}

func nrgba(img image.Image, p image.Point) color.NRGBA {
	return color.NRGBAModel.Convert(img.At(p.X, p.Y)).(color.NRGBA)
}

func absDiff(a, b uint8) uint8 {
	if a > b {
		return a - b
	}
	return b - a
}
