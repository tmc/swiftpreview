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
	for _, res := range testResults {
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
			nonBg, bounds, err := verifyPNG(p.pngPath, int(renderWidth*renderScale), int(renderHeight*renderScale))
			if err != nil {
				t.Fatalf("verifyPNG(%q): %v", p.gotName, err)
			}
			if nonBg <= 2000 {
				t.Fatalf("%q: rendered PNG has only %d non-background pixels (want >2000), bounds=%v", p.gotName, nonBg, bounds)
			}
			totalPreviews++
			t.Logf("rendered %q -> %s (%dx%d, %d non-background pixels)", p.gotName, p.pngPath, bounds.Dx(), bounds.Dy(), nonBg)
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

func verifyPNG(path string, wantW, wantH int) (int, image.Rectangle, error) {
	f, err := os.Open(path)
	if err != nil {
		return 0, image.Rectangle{}, err
	}
	defer func() { _ = f.Close() }()

	img, err := png.Decode(f)
	if err != nil {
		return 0, image.Rectangle{}, fmt.Errorf("png decode: %w", err)
	}
	b := img.Bounds()
	if b.Dx() != wantW || b.Dy() != wantH {
		return 0, b, fmt.Errorf("got dimensions %dx%d, want %dx%d", b.Dx(), b.Dy(), wantW, wantH)
	}

	bg := color.NRGBAModel.Convert(img.At(b.Min.X, b.Min.Y)).(color.NRGBA)
	var nonBg int
	for y := b.Min.Y; y < b.Max.Y; y += 2 {
		for x := b.Min.X; x < b.Max.X; x += 2 {
			px := color.NRGBAModel.Convert(img.At(x, y)).(color.NRGBA)
			if px.A == 0 {
				continue
			}
			if absDiff(px.R, bg.R) > 10 || absDiff(px.G, bg.G) > 10 || absDiff(px.B, bg.B) > 10 {
				nonBg++
			}
		}
	}
	return nonBg, b, nil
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
