package previewtest

import (
	"bytes"
	"fmt"
	"image"
	"image/png"
	"os"
	"testing"

	"github.com/tmc/swiftpreview/capture"

	"github.com/tmc/swiftpreview/internal/visualoracle"
)

// Options configures Render. OutDir defaults to t.TempDir().
type Options = capture.Options

// Preview describes a rendered preview.
type Preview = capture.Preview

// Result contains the preview receipts and PNG paths.
type Result = capture.Result

// Render runs swiftpreview and fails t on a build or capture error.
func Render(t testing.TB, file string, opts Options) Result {
	t.Helper()
	if opts.OutDir == "" {
		opts.OutDir = t.TempDir()
	}
	res, err := capture.Render(t.Context(), file, opts)
	if err != nil {
		t.Fatalf("swiftpreview render %s: %v", file, err)
	}
	return res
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
