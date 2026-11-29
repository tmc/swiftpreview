//go:build darwin && arm64

package main

import (
	"fmt"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"sync"
	"testing"
)

func writeGalleryTestPNG(t *testing.T, path string, w, h int) {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	bg := color.RGBA{R: 30, G: 40, B: 60, A: 255}
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.SetRGBA(x, y, bg)
		}
	}
	f, err := os.Create(path)
	if err != nil {
		t.Fatalf("create %s: %v", path, err)
	}
	if err := png.Encode(f, img); err != nil {
		_ = f.Close()
		t.Fatalf("encode %s: %v", path, err)
	}
	if err := f.Close(); err != nil {
		t.Fatalf("close %s: %v", path, err)
	}
}

func TestGalleryTileStoreAndFiltering(t *testing.T) {
	dir := t.TempDir()
	g := newGalleryWindow(true, filepath.Join(dir, "annotations.json"))

	if err := g.UpsertTile(GalleryTile{}); err == nil {
		t.Fatal("expected error for empty TileID")
	}

	tiles := []GalleryTile{
		{
			TileID:           "agent-weather",
			AgentID:          "weather-author",
			Component:        "Apple Weather 7-Day",
			File:             "Weather.swift",
			CompileMS:        420,
			RenderMS:         35,
			AssertionsPassed: 4,
		},
		{
			TileID:           "agent-charts",
			AgentID:          "charts-author",
			Component:        "Stock Sparkline",
			File:             "Charts.swift",
			CompileMS:        380,
			RenderMS:         28,
			LintWarnings:     []string{"low contrast axis label"},
			AssertionsPassed: 2,
		},
		{
			TileID:           "agent-settings",
			AgentID:          "settings-author",
			Component:        "Settings Pane",
			File:             "Settings.swift",
			ErrorSummary:     "type 'SettingsView' does not conform to 'View'",
			AssertionsFailed: 1,
		},
	}

	for _, tile := range tiles {
		if err := g.UpsertTile(tile); err != nil {
			t.Fatalf("UpsertTile(%s): %v", tile.TileID, err)
		}
	}

	got := g.Tiles()
	if len(got) != 3 {
		t.Fatalf("Tiles len = %d, want 3", len(got))
	}
	if got[0].TileID != "agent-weather" || got[1].TileID != "agent-charts" || got[2].TileID != "agent-settings" {
		t.Fatalf("unexpected tile order: %+v", got)
	}

	total, passing, issues := g.tileCounts(got)
	if total != 3 || passing != 2 || issues != 1 {
		t.Fatalf("tileCounts = (%d,%d,%d), want (3,2,1)", total, passing, issues)
	}

	if len(g.filterTiles(got, "all")) != 3 {
		t.Fatalf("filter all != 3")
	}
	if len(g.filterTiles(got, "passing")) != 2 {
		t.Fatalf("filter passing != 2")
	}
	// issues filter includes both errors and lint warnings
	if len(g.filterTiles(got, "issues")) != 2 {
		t.Fatalf("filter issues != 2")
	}

	// Update existing tile preserves order.
	if err := g.UpsertTile(GalleryTile{
		TileID:    "agent-weather",
		AgentID:   "weather-author",
		Component: "Apple Weather 10-Day",
		CompileMS: 310,
	}); err != nil {
		t.Fatalf("update tile: %v", err)
	}
	got = g.Tiles()
	if len(got) != 3 || got[0].Component != "Apple Weather 10-Day" || got[0].CompileMS != 310 {
		t.Fatalf("unexpected updated tile: %+v", got[0])
	}

	// Focusing and then removing a tile clears focus.
	g.focusedTile.Set("agent-charts")
	if !g.RemoveTile("agent-charts") {
		t.Fatal("expected RemoveTile(agent-charts) to return true")
	}
	if g.focusedTile.Peek() != "" {
		t.Fatalf("expected focusedTile to clear after removal, got %q", g.focusedTile.Peek())
	}
	if g.RemoveTile("does-not-exist") {
		t.Fatal("expected RemoveTile(does-not-exist) to return false")
	}
}

func TestGallerySubmitAnnotationCreatesCrop(t *testing.T) {
	dir := t.TempDir()
	pngPath := filepath.Join(dir, "weather.png")
	writeGalleryTestPNG(t, pngPath, 320, 240)

	persistPath := filepath.Join(dir, "swiftpreview-annotations.json")
	g := newGalleryWindow(true, persistPath)

	if err := g.UpsertTile(GalleryTile{
		TileID:    "agent-weather",
		AgentID:   "weather-author",
		Component: "Apple Weather 7-Day",
		File:      "Weather.swift",
		PNGPath:   pngPath,
	}); err != nil {
		t.Fatalf("UpsertTile: %v", err)
	}

	g.focusedTile.Set("agent-weather")
	g.selRect.Set([4]float64{20, 20, 40, 30})
	g.annotateNote.Set("increase row spacing")
	g.submitAnnotation()

	anns := g.annotations.List()
	if len(anns) != 1 {
		t.Fatalf("annotations len = %d, want 1", len(anns))
	}
	ann := anns[0]
	if ann.TileID != "agent-weather" || ann.PreviewName != "Apple Weather 7-Day" || ann.Note != "increase row spacing" {
		t.Fatalf("unexpected annotation: %+v", ann)
	}
	if ann.CropPNGPath == "" {
		t.Fatal("expected CropPNGPath to be generated")
	}
	defer os.Remove(ann.CropPNGPath)
	if _, err := os.Stat(ann.CropPNGPath); err != nil {
		t.Fatalf("CropPNGPath %s missing: %v", ann.CropPNGPath, err)
	}
	if g.status.Peek() != "Annotation sent to agent" {
		t.Fatalf("status = %q, want %q", g.status.Peek(), "Annotation sent to agent")
	}
}

func TestGalleryConcurrentUpsert(t *testing.T) {
	g := newGalleryWindow(true, filepath.Join(t.TempDir(), "annotations.json"))

	var wg sync.WaitGroup
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			id := fmt.Sprintf("tile-%d", idx)
			_ = g.UpsertTile(GalleryTile{
				TileID:    id,
				AgentID:   fmt.Sprintf("worker-%d", idx%4),
				Component: fmt.Sprintf("Card %d", idx),
			})
			_ = g.Tiles()
		}(i)
	}
	wg.Wait()

	if got := len(g.Tiles()); got != 20 {
		t.Fatalf("len(Tiles) = %d, want 20", got)
	}
}
