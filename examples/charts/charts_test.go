//go:build darwin && arm64

package charts_test

import (
	"fmt"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

func init() { runtime.LockOSThread() }

type chartFileSpec struct {
	file string
	want []string
	// gaps maps a preview name to why it does not render offscreen.
	// RenderPNG draws such previews as the "unavailable" placeholder or
	// without marks, though they work in the live window. The test fails
	// if a listed preview starts rendering, so the entry can be removed.
	gaps map[string]string
	// monochrome lists previews drawn without color, which skip the
	// check that marks rendered.
	monochrome map[string]bool
}

var chartFileSpecs = []chartFileSpec{
	{
		file: "WeatherAndStocksCharts.swift",
		want: []string{
			"Apple Weather 7-Day Range",
			"Apple Stocks Intraday",
		},
	},
	{
		file: "HealthAndStorageCharts.swift",
		want: []string{
			"Apple Health Heart Rate",
			"macOS Storage Donut",
		},
	},
	{
		file: "MetricsDashboardCharts.swift",
		want: []string{
			"API Latency Percentiles",
			"Weekly Revenue Breakdown",
		},
	},
	{
		file: "InteractiveCharts.swift",
		want: []string{
			"Stock Scrubbing",
			"Timeframe Switcher",
		},
	},
	{
		file: "LimitsCharts.swift",
		want: []string{
			"Function Plot Singularities",
			"100k Vectorized Points",
			"Log-Scale Latency Heatmap",
			"Scrollable Decade",
			"Long-Tail Donut",
			"Annotation Overflow",
			"Surface Plot 3D",
		},
		gaps: map[string]string{
			"100k Vectorized Points": "segmented Picker renders as the placeholder",
			"Scrollable Decade":      "chartScrollableAxes renders no marks",
			"Surface Plot 3D":        "Chart3D renders as the placeholder",
		},
	},
	{
		file: "GenerativeCharts.swift",
		want: []string{
			"Fourier Epicycles",
			"Game of Life",
			"Mandelbrot Zoom",
			"Lorenz Attractor 3D",
			"Clifford Attractor",
			"Op-Art Sectors",
		},
		gaps: map[string]string{
			"Fourier Epicycles":   "segmented Picker renders as the placeholder",
			"Lorenz Attractor 3D": "Chart3D renders as the placeholder",
		},
		monochrome: map[string]bool{"Op-Art Sectors": true},
	},
	{
		file: "SimulationCharts.swift",
		want: []string{
			"Harmonograph",
			"Double Pendulum",
			"Live Spectrogram",
			"Sorting Race",
		},
	},
}

type renderedPreview struct {
	file      string
	index     int
	wantName  string
	gotName   string
	pngPath   string
	renderErr error
}

type compiledFileResult struct {
	file       string
	wantCount  int
	gotCount   int
	compileErr error
	previews   []renderedPreview
}

const (
	renderWidth  = 640
	renderHeight = 420
	renderScale  = 2
)

var (
	testResults  []compiledFileResult
	testSetupErr error
)

func TestMain(m *testing.M) {
	tmpDir, err := os.MkdirTemp("", "swiftpreview-charts-test-")
	if err != nil {
		testSetupErr = err
		os.Exit(m.Run())
	}

	cacheDir := filepath.Join(tmpDir, "cache")
	outDir := os.Getenv("SWIFTPREVIEW_CHART_OUT")
	cleanupOut := false
	if outDir == "" {
		outDir = filepath.Join(tmpDir, "png")
		cleanupOut = true
	}
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		testSetupErr = fmt.Errorf("mkdir %s: %w", outDir, err)
		code := m.Run()
		_ = os.RemoveAll(tmpDir)
		os.Exit(code)
	}

	var seq int
	for _, spec := range chartFileSpecs {
		res := compiledFileResult{
			file:      spec.file,
			wantCount: len(spec.want),
		}
		bundle, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
			CacheDir: cacheDir,
		}, spec.file)
		if err != nil {
			res.compileErr = err
			testResults = append(testResults, res)
			continue
		}

		entries := bundle.Entries()
		res.gotCount = len(entries)
		for i, entry := range entries {
			seq++
			wantName := ""
			if i < len(spec.want) {
				wantName = spec.want[i]
			}
			pngName := fmt.Sprintf("%02d-%s.png", seq, slugify(entry.Name))
			pngPath := filepath.Join(outDir, pngName)
			view := entry.View().ColorScheme(swiftui.ColorSchemeDark)
			renderErr := swiftui.RenderPNG(pngPath, view, renderWidth, renderHeight, renderScale)
			res.previews = append(res.previews, renderedPreview{
				file:      spec.file,
				index:     i,
				wantName:  wantName,
				gotName:   entry.Name,
				pngPath:   pngPath,
				renderErr: renderErr,
			})
		}
		testResults = append(testResults, res)
	}

	code := m.Run()
	if cleanupOut {
		_ = os.RemoveAll(tmpDir)
	} else {
		_ = os.RemoveAll(cacheDir)
	}
	os.Exit(code)
}

func TestChartsCompileAndRender(t *testing.T) {
	if testSetupErr != nil {
		t.Fatalf("setup: %v", testSetupErr)
	}
	if len(testResults) != len(chartFileSpecs) {
		t.Fatalf("got %d file results, want %d", len(testResults), len(chartFileSpecs))
	}

	var totalPreviews int
	for i, res := range testResults {
		if res.compileErr != nil {
			t.Fatalf("CompileAndLoadWithOptions(%s): %v", res.file, res.compileErr)
		}
		if res.gotCount != res.wantCount {
			t.Fatalf("%s: discovered %d #Preview entries, want %d", res.file, res.gotCount, res.wantCount)
		}
		for _, p := range res.previews {
			if p.gotName != p.wantName {
				t.Errorf("%s[%d].Name = %q, want %q", p.file, p.index, p.gotName, p.wantName)
			}
			if p.renderErr != nil {
				t.Fatalf("RenderPNG(%q): %v", p.gotName, p.renderErr)
			}
			st, bounds, err := verifyPNG(p.pngPath, int(renderWidth*renderScale), int(renderHeight*renderScale))
			if err != nil {
				t.Fatalf("verifyPNG(%q): %v", p.gotName, err)
			}
			if st.nonBackground <= 2000 {
				t.Fatalf("%q: rendered PNG has only %d non-background pixels (want >2000), bounds=%v", p.gotName, st.nonBackground, bounds)
			}
			totalPreviews++
			t.Logf("rendered %q -> %s (%dx%d, %+v)", p.gotName, p.pngPath, bounds.Dx(), bounds.Dy(), st)

			var problem string
			switch {
			case st.placeholder >= minPlaceholder:
				problem = fmt.Sprintf("draws the unavailable placeholder (%d pixels)", st.placeholder)
			case st.colored < minColored && !chartFileSpecs[i].monochrome[p.gotName]:
				problem = fmt.Sprintf("has only %d colored pixels (want >= %d); marks are missing", st.colored, minColored)
			}
			gap, known := chartFileSpecs[i].gaps[p.gotName]
			switch {
			case problem != "" && !known:
				t.Errorf("%q: rendered PNG %s: %s", p.gotName, problem, p.pngPath)
			case problem == "" && known:
				t.Errorf("%q: listed as an offscreen gap (%s) but now renders; remove it from gaps", p.gotName, gap)
			case known:
				t.Logf("%q: known offscreen gap: %s", p.gotName, gap)
			}
		}
	}

	var wantPreviews int
	for _, spec := range chartFileSpecs {
		wantPreviews += len(spec.want)
	}
	if totalPreviews != wantPreviews {
		t.Fatalf("verified %d previews, want %d", totalPreviews, wantPreviews)
	}
}

// pixelStats counts sampled pixels (every second row and column) of a
// rendered preview.
type pixelStats struct {
	// nonBackground differ from the top-left pixel.
	nonBackground int
	// colored have a chroma (max-min channel) above 60, as chart marks do
	// and the gray card, text, axes, and gridlines do not.
	colored int
	// placeholder match the yellow of the placeholder SwiftUI draws for
	// views it cannot render offscreen.
	placeholder int
}

const (
	minColored     = 500
	minPlaceholder = 500
)

// placeholderYellow is the fill of SwiftUI's "unavailable" placeholder:
// a yellow rectangle with a red prohibition sign.
var placeholderYellow = color.NRGBA{255, 204, 0, 255}

func verifyPNG(path string, wantW, wantH int) (pixelStats, image.Rectangle, error) {
	var st pixelStats
	f, err := os.Open(path)
	if err != nil {
		return st, image.Rectangle{}, err
	}
	defer func() { _ = f.Close() }()

	img, err := png.Decode(f)
	if err != nil {
		return st, image.Rectangle{}, fmt.Errorf("png decode: %w", err)
	}
	b := img.Bounds()
	if b.Dx() != wantW || b.Dy() != wantH {
		return st, b, fmt.Errorf("got dimensions %dx%d, want %dx%d", b.Dx(), b.Dy(), wantW, wantH)
	}

	bg := color.NRGBAModel.Convert(img.At(b.Min.X, b.Min.Y)).(color.NRGBA)
	for y := b.Min.Y; y < b.Max.Y; y += 2 {
		for x := b.Min.X; x < b.Max.X; x += 2 {
			px := color.NRGBAModel.Convert(img.At(x, y)).(color.NRGBA)
			if px.A == 0 {
				continue
			}
			if absDiff(px.R, bg.R) > 10 || absDiff(px.G, bg.G) > 10 || absDiff(px.B, bg.B) > 10 {
				st.nonBackground++
			}
			if int(max(px.R, px.G, px.B))-int(min(px.R, px.G, px.B)) > 60 {
				st.colored++
			}
			if px == placeholderYellow {
				st.placeholder++
			}
		}
	}
	return st, b, nil
}

func absDiff(a, b uint8) uint8 {
	if a > b {
		return a - b
	}
	return b - a
}

func slugify(s string) string {
	var b strings.Builder
	lastDash := false
	for _, r := range strings.ToLower(s) {
		switch {
		case (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9'):
			b.WriteRune(r)
			lastDash = false
		case !lastDash && b.Len() > 0:
			b.WriteByte('-')
			lastDash = true
		}
	}
	return strings.TrimRight(b.String(), "-")
}
