//go:build darwin && arm64

package annotation

import (
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"sync"
	"testing"

	ui "github.com/tmc/swiftui"
)

func TestAnnotationStorePersistence(t *testing.T) {
	persistPath := filepath.Join(t.TempDir(), "swiftpreview-annotations.json")
	store := New(persistPath)

	if _, ok := store.Latest(); ok {
		t.Fatal("expected empty store to have no Latest")
	}

	first, err := store.Add(Annotation{
		PreviewName: "Weather Chart",
		TileID:      "agent-weather",
		File:        "Weather.swift",
		Rect:        [4]float64{20, 30, 120, 60},
		Note:        "tighten legend padding",
		HitNode: &ui.AccessibilityNode{
			Role:   "AXStaticText",
			Label:  "Legend",
			X:      24,
			Y:      34,
			Width:  80,
			Height: 20,
		},
	})
	if err != nil {
		t.Fatalf("Add first: %v", err)
	}
	if first.ID == "" || first.CreatedAt.IsZero() {
		t.Fatalf("expected generated ID and CreatedAt, got %+v", first)
	}

	second, err := store.Add(Annotation{
		PreviewName: "Stocks Card",
		Rect:        [4]float64{10, 10, 48, 48},
		Note:        "align sparkline",
	})
	if err != nil {
		t.Fatalf("Add second: %v", err)
	}

	list := store.List()
	if len(list) != 2 {
		t.Fatalf("List len = %d, want 2", len(list))
	}
	latest, ok := store.Latest()
	if !ok || latest.ID != second.ID || latest.Note != "align sparkline" {
		t.Fatalf("Latest = %+v, ok=%v; want %q", latest, ok, second.ID)
	}

	// Verify atomic file persistence is readable by external processes.
	onDisk, err := Read(persistPath)
	if err != nil {
		t.Fatalf("Read: %v", err)
	}
	if len(onDisk) != 2 || onDisk[0].Note != "tighten legend padding" || onDisk[1].Note != "align sparkline" {
		t.Fatalf("unexpected persisted annotations: %+v", onDisk)
	}
	if onDisk[0].HitNode == nil || onDisk[0].HitNode.Label != "Legend" {
		t.Fatalf("expected HitNode to persist, got %+v", onDisk[0].HitNode)
	}

	// Verify Clear empties both memory and disk.
	if err := store.Clear(); err != nil {
		t.Fatalf("Clear: %v", err)
	}
	if got := store.List(); len(got) != 0 {
		t.Fatalf("expected empty List after Clear, got %d", len(got))
	}
	onDisk, err = Read(persistPath)
	if err != nil {
		t.Fatalf("Read after Clear: %v", err)
	}
	if len(onDisk) != 0 {
		t.Fatalf("expected empty persisted file after Clear, got %d", len(onDisk))
	}
}

func TestAnnotationStoreConcurrent(t *testing.T) {
	persistPath := filepath.Join(t.TempDir(), "concurrent.json")
	store := New(persistPath)

	var wg sync.WaitGroup
	for i := 0; i < 16; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			if _, err := store.Add(Annotation{
				PreviewName: "Concurrent",
				Note:        "note",
				Rect:        [4]float64{float64(idx), 0, 20, 20},
			}); err != nil {
				t.Errorf("Add(%d): %v", idx, err)
			}
			_ = store.List()
			_, _ = store.Latest()
		}(i)
	}
	wg.Wait()

	if got := len(store.List()); got != 16 {
		t.Fatalf("len(List) = %d, want 16", got)
	}
}

func TestCropAnnotationPNG(t *testing.T) {
	dir := t.TempDir()
	srcPath := filepath.Join(dir, "src.png")
	outPath := filepath.Join(dir, "crop.png")

	// Create a 200x160 blue source image with a white rectangle at (40, 30, 40x20).
	src := image.NewRGBA(image.Rect(0, 0, 200, 160))
	blue := color.RGBA{R: 20, G: 60, B: 140, A: 255}
	white := color.RGBA{R: 255, G: 255, B: 255, A: 255}
	for y := 0; y < 160; y++ {
		for x := 0; x < 200; x++ {
			if x >= 40 && x < 80 && y >= 30 && y < 50 {
				src.SetRGBA(x, y, white)
			} else {
				src.SetRGBA(x, y, blue)
			}
		}
	}
	f, err := os.Create(srcPath)
	if err != nil {
		t.Fatalf("create src png: %v", err)
	}
	if err := png.Encode(f, src); err != nil {
		t.Fatalf("encode src png: %v", err)
	}
	_ = f.Close()

	// Rect in points at 2x scale: (20, 15, 20x10) -> pixels (40, 30, 40x20).
	if err := Crop(srcPath, [4]float64{20, 15, 20, 10}, 2.0, outPath); err != nil {
		t.Fatalf("Crop: %v", err)
	}

	cf, err := os.Open(outPath)
	if err != nil {
		t.Fatalf("open crop: %v", err)
	}
	defer cf.Close()
	cropped, err := png.Decode(cf)
	if err != nil {
		t.Fatalf("decode crop: %v", err)
	}

	b := cropped.Bounds()
	// padX=16, padY=16 -> cropRect is [24..96) x [14..66) = 72x52 -> 2x zoom = 144x104.
	if b.Dx() != 144 || b.Dy() != 104 {
		t.Fatalf("crop dimensions = %dx%d, want 144x104", b.Dx(), b.Dy())
	}

	// Verify outer top-left pixel is red border.
	r, g, bl, a := cropped.At(0, 0).RGBA()
	if r>>8 != 255 || g>>8 != 59 || bl>>8 != 48 || a>>8 != 255 {
		t.Fatalf("outer border pixel (0,0) = (%d,%d,%d,%d), want red (255,59,48,255)", r>>8, g>>8, bl>>8, a>>8)
	}

	// Verify inner highlight border at (16*2, 16*2) = (32, 32) is red.
	r, g, bl, a = cropped.At(32, 32).RGBA()
	if r>>8 != 255 || g>>8 != 59 || bl>>8 != 48 || a>>8 != 255 {
		t.Fatalf("inner border pixel (32,32) = (%d,%d,%d,%d), want red (255,59,48,255)", r>>8, g>>8, bl>>8, a>>8)
	}

	// Verify center of zoomed selection is white.
	r, g, bl, a = cropped.At(b.Dx()/2, b.Dy()/2).RGBA()
	if r>>8 != 255 || g>>8 != 255 || bl>>8 != 255 || a>>8 != 255 {
		t.Fatalf("center pixel = (%d,%d,%d,%d), want white", r>>8, g>>8, bl>>8, a>>8)
	}
}

func TestAnnotationStoreClearDeletesCropPNGs(t *testing.T) {
	dir := t.TempDir()
	persistPath := filepath.Join(dir, "annotations.json")
	store := New(persistPath)

	crop1 := filepath.Join(dir, "crop-1.png")
	crop2 := filepath.Join(dir, "crop-2.png")
	if err := os.WriteFile(crop1, []byte("fake-png-1"), 0o644); err != nil {
		t.Fatalf("write crop1: %v", err)
	}
	if err := os.WriteFile(crop2, []byte("fake-png-2"), 0o644); err != nil {
		t.Fatalf("write crop2: %v", err)
	}

	if _, err := store.Add(Annotation{PreviewName: "A", Note: "n1", CropPNGPath: crop1}); err != nil {
		t.Fatalf("Add 1: %v", err)
	}
	if _, err := store.Add(Annotation{PreviewName: "B", Note: "n2", CropPNGPath: crop2}); err != nil {
		t.Fatalf("Add 2: %v", err)
	}

	if err := store.Clear(); err != nil {
		t.Fatalf("Clear: %v", err)
	}
	for _, p := range []string{crop1, crop2} {
		if _, err := os.Stat(p); !os.IsNotExist(err) {
			t.Fatalf("expected crop %s to be deleted on Clear, stat err=%v", p, err)
		}
	}
}

func TestNormalizeSelectionAndHitTest(t *testing.T) {
	// Point click expands to 48x48 box.
	r := normalizeSelectionRect(ui.Point{X: 100, Y: 80}, ui.Point{X: 102, Y: 81})
	if r[2] != 48 || r[3] != 48 {
		t.Fatalf("click rect = %v, want 48x48", r)
	}

	// Reverse drag normalizes top-left origin.
	r2 := normalizeSelectionRect(ui.Point{X: 200, Y: 150}, ui.Point{X: 100, Y: 50})
	if r2 != [4]float64{100, 50, 100, 100} {
		t.Fatalf("drag rect = %v, want [100 50 100 100]", r2)
	}

	nodes := []ui.AccessibilityNode{
		{Role: "AXGroup", Label: "Root", X: 0, Y: 0, Width: 400, Height: 300},
		{Role: "AXButton", Label: "Submit", X: 120, Y: 70, Width: 60, Height: 30},
	}
	hit := HitTest(nodes, r2)
	if hit == nil || hit.Label != "Submit" {
		t.Fatalf("hitTest = %+v, want Submit", hit)
	}
}

func TestDefaultPathOverride(t *testing.T) {
	path := filepath.Join(t.TempDir(), "review.json")
	t.Setenv("SWIFTPREVIEW_ANNOTATIONS", path)
	if DefaultPath() != path {
		t.Fatal(DefaultPath())
	}
}

func TestFailedClear(t *testing.T) {
	dir := t.TempDir()
	store := New("")
	crop := filepath.Join(dir, "crop.png")
	if err := os.WriteFile(crop, nil, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := store.Add(Annotation{CropPNGPath: crop}); err != nil {
		t.Fatal(err)
	}
	store.Path = dir
	if err := store.Clear(); err == nil {
		t.Fatal("cleared to directory")
	}
	if _, err := os.Stat(crop); err != nil || len(store.List()) != 1 {
		t.Fatal("lost annotation or crop")
	}
}
