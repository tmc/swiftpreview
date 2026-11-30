package previewtest

import (
	"bytes"
	"encoding/json"
	"fmt"
	"image"
	"image/png"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"testing"

	"github.com/tmc/swiftpreview/internal/visualoracle"
)

// Options configures a [Render] invocation of "swiftpreview render -json".
// The zero value is usable and renders into a per-test temporary directory.
type Options struct {
	// Binary is the path to the swiftpreview executable. If empty, Render checks
	// the SWIFTPREVIEW_BIN environment variable and falls back to "swiftpreview"
	// on PATH.
	Binary string

	// Name selects a single #Preview by name (-name).
	Name string

	// OutDir is the directory for rendered PNGs (-out). Defaults to t.TempDir().
	OutDir string

	// Width and Height override the render size in points (-width, -height).
	Width  float64
	Height float64

	// Scale overrides the backing scale factor (-scale).
	Scale float64

	// Fit renders at the view's intrinsic fitting size (-fit).
	Fit bool

	// Scheme selects the color scheme, e.g. "light" or "dark" (-scheme).
	Scheme string

	// Renderer selects the rendering backend, e.g. "hosting" or "imagerenderer" (-renderer).
	Renderer string

	// Deps lists additional Swift dependency files passed via repeatable -dep flags.
	Deps []string

	// ExtraArgs appends arbitrary additional flags before the Swift file path.
	ExtraArgs []string
}

// Preview describes a single rendered #Preview entry from "swiftpreview render -json".
type Preview struct {
	Index       int     `json:"index"`
	Name        string  `json:"name"`
	Location    string  `json:"location"`
	PNGPath     string  `json:"png_path"`
	Width       float64 `json:"width"`
	Height      float64 `json:"height"`
	PixelWidth  int     `json:"pixel_width,omitempty"`
	PixelHeight int     `json:"pixel_height,omitempty"`
	ColorSpace  string  `json:"color_space,omitempty"`
	Renderer    string  `json:"renderer,omitempty"`
	RenderMS    int64   `json:"render_ms"`
	Error       string  `json:"error,omitempty"`
}

// Result is the parsed output of [Render].
type Result struct {
	CompileMS  int64     `json:"compile_ms"`
	OutDir     string    `json:"out_dir,omitempty"`
	Renderer   string    `json:"renderer,omitempty"`
	ColorSpace string    `json:"color_space,omitempty"`
	Previews   []Preview `json:"previews"`

	// PNGPath is a convenience copy of Previews[0].PNGPath when at least one
	// preview was rendered.
	PNGPath string `json:"-"`
}

// Render invokes "swiftpreview render -json" on file and returns the parsed
// metadata and rendered PNG paths. It fails the test immediately if the
// command exits non-zero, returns invalid JSON, or reports a preview error.
func Render(t testing.TB, file string, opts Options) Result {
	t.Helper()

	bin := opts.Binary
	if bin == "" {
		bin = os.Getenv("SWIFTPREVIEW_BIN")
	}
	if bin == "" {
		bin = "swiftpreview"
	}

	outDir := opts.OutDir
	if outDir == "" {
		outDir = t.TempDir()
	}

	args := buildRenderArgs(file, outDir, opts)
	cmd := exec.Command(bin, args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr

	if err := cmd.Run(); err != nil {
		t.Fatalf("swiftpreview render %s failed: %v\nstderr: %s",
			file, err, strings.TrimSpace(stderr.String()))
	}

	var res Result
	if err := json.Unmarshal(stdout.Bytes(), &res); err != nil {
		t.Fatalf("decode swiftpreview render json: %v\nstdout: %s\nstderr: %s",
			err, strings.TrimSpace(stdout.String()), strings.TrimSpace(stderr.String()))
	}
	if len(res.Previews) == 0 {
		t.Fatalf("swiftpreview render %s returned 0 previews", file)
	}
	for _, p := range res.Previews {
		if p.Error != "" {
			t.Fatalf("preview %q failed: %s", p.Name, p.Error)
		}
	}
	res.PNGPath = res.Previews[0].PNGPath
	return res
}

func buildRenderArgs(file, outDir string, opts Options) []string {
	args := []string{"render", "-json", "-out", outDir}
	if opts.Name != "" {
		args = append(args, "-name", opts.Name)
	}
	if opts.Width > 0 {
		args = append(args, "-width", strconv.FormatFloat(opts.Width, 'f', -1, 64))
	}
	if opts.Height > 0 {
		args = append(args, "-height", strconv.FormatFloat(opts.Height, 'f', -1, 64))
	}
	if opts.Scale > 0 {
		args = append(args, "-scale", strconv.FormatFloat(opts.Scale, 'f', -1, 64))
	}
	if opts.Fit {
		args = append(args, "-fit")
	}
	if opts.Scheme != "" {
		args = append(args, "-scheme", opts.Scheme)
	}
	if opts.Renderer != "" {
		args = append(args, "-renderer", opts.Renderer)
	}
	for _, dep := range opts.Deps {
		if dep != "" {
			args = append(args, "-dep", dep)
		}
	}
	args = append(args, opts.ExtraArgs...)
	args = append(args, file)
	return args
}

// AssertNotBlank fails t if the PNG at pngPath is blank or near-empty.
func AssertNotBlank(t testing.TB, pngPath string) {
	t.Helper()
	img, raw, err := readPNG(pngPath)
	if err != nil {
		t.Errorf("read png %s: %v", pngPath, err)
		return
	}
	rep := visualoracle.Audit(img, raw, nil, 1.0, "basic")
	if rep.Blank {
		t.Errorf("%s appears blank (%d colored pixels)", pngPath, rep.ColoredPixels)
	}
}

// AssertNoPlaceholders fails t if the PNG at pngPath contains AppKit/ImageRenderer
// placeholder-yellow pixels.
func AssertNoPlaceholders(t testing.TB, pngPath string) {
	t.Helper()
	img, raw, err := readPNG(pngPath)
	if err != nil {
		t.Errorf("read png %s: %v", pngPath, err)
		return
	}
	rep := visualoracle.Audit(img, raw, nil, 1.0, "basic")
	if rep.PlaceholderYellowPixels > 40 {
		t.Errorf("%s contains %d placeholder-yellow pixels (possible unsupported view)",
			pngPath, rep.PlaceholderYellowPixels)
	}
}

// AssertNoBlackBars fails t if the PNG at pngPath contains a large uniform
// pure-black bar or region artifact.
func AssertNoBlackBars(t testing.TB, pngPath string) {
	t.Helper()
	img, _, err := readPNG(pngPath)
	if err != nil {
		t.Errorf("read png %s: %v", pngPath, err)
		return
	}
	if iss, ok := visualoracle.DetectLargeBlackRegion(img); ok {
		t.Errorf("%s: %s", pngPath, iss.Message)
	}
}

// AssertMatchesGolden compares pngPath against goldenPath using CIELAB ΔE2000
// and fails t if the mean perceptual delta exceeds maxDeltaE or the dimensions
// differ.
func AssertMatchesGolden(t testing.TB, pngPath, goldenPath string, maxDeltaE float64) {
	t.Helper()
	if maxDeltaE < 0 {
		maxDeltaE = 0
	}
	cand, _, err := readPNG(pngPath)
	if err != nil {
		t.Errorf("read candidate png %s: %v", pngPath, err)
		return
	}
	golden, _, err := readPNG(goldenPath)
	if err != nil {
		t.Errorf("read golden png %s: %v", goldenPath, err)
		return
	}
	if cand.Bounds().Size() != golden.Bounds().Size() {
		t.Errorf("%s size %v does not match golden %s size %v",
			pngPath, cand.Bounds().Size(), goldenPath, golden.Bounds().Size())
		return
	}
	diff := visualoracle.CompareImages(golden, cand, nil, 1.0, 2, 100.0)
	if diff.MeanDeltaE > maxDeltaE {
		t.Errorf("%s differs from golden %s: mean deltaE %.2f > %.2f (changed %.2f%%, ssim %.4f)",
			pngPath, goldenPath, diff.MeanDeltaE, maxDeltaE, diff.ChangedPct, diff.SSIM)
	}
}

func readPNG(path string) (image.Image, []byte, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, nil, fmt.Errorf("open: %w", err)
	}
	img, err := png.Decode(bytes.NewReader(raw))
	if err != nil {
		return nil, nil, fmt.Errorf("decode: %w", err)
	}
	return img, raw, nil
}
