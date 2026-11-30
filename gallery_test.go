//go:build darwin && arm64

package main

import (
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/tmc/swiftui/preview"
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

func TestGalleryGhostCursorUpdateAndClamping(t *testing.T) {
	g := newGalleryWindow(true, filepath.Join(t.TempDir(), "annotations.json"))
	rev0 := g.revision.Peek()

	if err := g.UpdateCursor(GhostCursor{TileID: "tile-a", X: 0.5, Y: 0.5}); err == nil {
		t.Fatal("expected error for empty AgentID")
	}

	now := time.Date(2026, 11, 29, 22, 0, 0, 0, time.UTC)
	if err := g.UpdateCursor(GhostCursor{
		AgentID:   "zebra-agent",
		TileID:    "tile-a",
		X:         -0.25,
		Y:         1.75,
		Action:    "compiling",
		Label:     "Weather.swift",
		UpdatedAt: now,
	}); err != nil {
		t.Fatalf("UpdateCursor(zebra): %v", err)
	}
	if err := g.UpdateCursor(GhostCursor{
		AgentID:   "alpha-agent",
		TileID:    "tile-b",
		X:         math.NaN(),
		Y:         0.42,
		Action:    "auditing",
		ColorHex:  "#123456",
		UpdatedAt: now,
	}); err != nil {
		t.Fatalf("UpdateCursor(alpha): %v", err)
	}

	if got := g.revision.Peek(); got <= rev0 {
		t.Fatalf("expected revision to increment after UpdateCursor: before=%d after=%d", rev0, got)
	}

	// Deterministic color assignment from curated palette.
	wantZebraColor := ghostCursorColor("zebra-agent")
	if wantZebraColor == "" || ghostCursorColor("zebra-agent") != wantZebraColor {
		t.Fatalf("expected deterministic non-empty color for zebra-agent, got %q", wantZebraColor)
	}
	inPalette := false
	for _, c := range ghostCursorPalette {
		if c == wantZebraColor {
			inPalette = true
			break
		}
	}
	if !inPalette {
		t.Fatalf("color %q not in ghostCursorPalette", wantZebraColor)
	}

	// All active cursors sorted deterministically by AgentID.
	all := g.ActiveCursors("", now.Add(time.Second))
	if len(all) != 2 {
		t.Fatalf("ActiveCursors('') len = %d, want 2", len(all))
	}
	if all[0].AgentID != "alpha-agent" || all[1].AgentID != "zebra-agent" {
		t.Fatalf("expected sorted cursors [alpha-agent, zebra-agent], got [%s, %s]", all[0].AgentID, all[1].AgentID)
	}
	if all[0].X != 0 || all[0].Y != 0.42 || all[0].ColorHex != "#123456" {
		t.Fatalf("unexpected alpha-agent cursor: %+v", all[0])
	}
	if all[1].X != 0 || all[1].Y != 1 || all[1].ColorHex != wantZebraColor {
		t.Fatalf("unexpected zebra-agent cursor: %+v", all[1])
	}

	// Filter by tileID.
	tileA := g.ActiveCursors("tile-a", now.Add(time.Second))
	if len(tileA) != 1 || tileA[0].AgentID != "zebra-agent" {
		t.Fatalf("ActiveCursors(tile-a) = %+v, want only zebra-agent", tileA)
	}

	// Auto-populated UpdatedAt when zero.
	if err := g.UpdateCursor(GhostCursor{AgentID: "beta-agent", TileID: "tile-a", X: 0.3, Y: 0.7}); err != nil {
		t.Fatalf("UpdateCursor(beta): %v", err)
	}
	betaList := g.ActiveCursors("tile-a", time.Now().UTC())
	foundBeta := false
	for _, c := range betaList {
		if c.AgentID == "beta-agent" {
			foundBeta = true
			if c.UpdatedAt.IsZero() {
				t.Fatal("expected UpdatedAt to be auto-populated")
			}
		}
	}
	if !foundBeta {
		t.Fatalf("expected beta-agent in active cursors, got %+v", betaList)
	}
}

func TestGalleryGhostCursorTTLExpiryAndPruning(t *testing.T) {
	g := newGalleryWindow(true, filepath.Join(t.TempDir(), "annotations.json"))
	g.cursorTTL = 5 * time.Second

	t0 := time.Date(2026, 11, 29, 22, 10, 0, 0, time.UTC)
	if err := g.UpdateCursor(GhostCursor{
		AgentID:   "stale-agent",
		TileID:    "tile-1",
		X:         0.2,
		Y:         0.3,
		UpdatedAt: t0,
	}); err != nil {
		t.Fatalf("UpdateCursor(stale): %v", err)
	}
	if err := g.UpdateCursor(GhostCursor{
		AgentID:   "fresh-agent",
		TileID:    "tile-1",
		X:         0.8,
		Y:         0.7,
		UpdatedAt: t0.Add(4 * time.Second),
	}); err != nil {
		t.Fatalf("UpdateCursor(fresh): %v", err)
	}

	// At t0+4s, nothing is expired.
	if pruned := g.pruneExpiredCursors(t0.Add(4 * time.Second)); pruned != 0 {
		t.Fatalf("pruneExpiredCursors at t0+4s = %d, want 0", pruned)
	}

	// At t0+6s, stale-agent (age 6s > 5s) expires, fresh-agent (age 2s <= 5s) remains.
	if pruned := g.pruneExpiredCursors(t0.Add(6 * time.Second)); pruned != 1 {
		t.Fatalf("pruneExpiredCursors at t0+6s = %d, want 1", pruned)
	}
	active := g.ActiveCursors("", t0.Add(6*time.Second))
	if len(active) != 1 || active[0].AgentID != "fresh-agent" {
		t.Fatalf("ActiveCursors at t0+6s = %+v, want only fresh-agent", active)
	}

	// At t0+12s, ActiveCursors itself prunes fresh-agent.
	active = g.ActiveCursors("", t0.Add(12*time.Second))
	if len(active) != 0 {
		t.Fatalf("ActiveCursors at t0+12s = %+v, want empty", active)
	}
	// Second prune reports 0 (no idle churn).
	if pruned := g.pruneExpiredCursors(t0.Add(12 * time.Second)); pruned != 0 {
		t.Fatalf("second pruneExpiredCursors = %d, want 0", pruned)
	}
}

func TestGalleryConcurrentCursorsAndTiles(t *testing.T) {
	g := newGalleryWindow(true, filepath.Join(t.TempDir(), "annotations.json"))
	g.cursorTTL = 2 * time.Second

	var wg sync.WaitGroup
	for i := 0; i < 16; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			tileID := fmt.Sprintf("tile-%d", idx%4)
			agentID := fmt.Sprintf("agent-%d", idx)
			for step := 0; step < 10; step++ {
				_ = g.UpsertTile(GalleryTile{
					TileID:    tileID,
					AgentID:   agentID,
					Component: fmt.Sprintf("View %d", idx%4),
				})
				_ = g.UpdateCursor(GhostCursor{
					AgentID: agentID,
					TileID:  tileID,
					X:       float64(step) / 10.0,
					Y:       float64(idx) / 16.0,
					Action:  "rendering",
					Label:   fmt.Sprintf("pass %d", step),
				})
				_ = g.ActiveCursors(tileID, time.Now().UTC())
				_ = g.pruneExpiredCursors(time.Now().UTC())
				_ = g.Tiles()
			}
		}(i)
	}
	wg.Wait()

	if got := len(g.Tiles()); got != 4 {
		t.Fatalf("len(Tiles) = %d, want 4", got)
	}
	if got := len(g.ActiveCursors("", time.Now().UTC())); got != 16 {
		t.Fatalf("len(ActiveCursors) = %d, want 16", got)
	}
}

func TestGalleryStatePersistenceAndReload(t *testing.T) {
	stateDir := filepath.Join(t.TempDir(), "state")

	g1 := newGalleryWindow(true, filepath.Join(stateDir, "annotations.json"))
	if err := g1.SetStateDir(stateDir); err != nil {
		t.Fatalf("SetStateDir(1): %v", err)
	}
	if err := g1.UpsertTile(GalleryTile{
		TileID:    "t-1",
		AgentID:   "worker-a",
		Component: "First Card",
		PNGPath:   "/tmp/first.png",
		RenderMS:  18,
	}); err != nil {
		t.Fatalf("UpsertTile(t-1): %v", err)
	}
	if err := g1.UpsertTile(GalleryTile{
		TileID:    "t-2",
		AgentID:   "worker-b",
		Component: "Second Card",
		PNGPath:   "/tmp/second.png",
		RenderMS:  24,
	}); err != nil {
		t.Fatalf("UpsertTile(t-2): %v", err)
	}
	if err := g1.UpsertTile(GalleryTile{
		TileID:       "t-3",
		AgentID:      "worker-b",
		Component:    "Broken Card",
		ErrorSummary: "compile failed",
	}); err != nil {
		t.Fatalf("UpsertTile(t-3): %v", err)
	}
	if !g1.RemoveTile("t-2") {
		t.Fatal("RemoveTile(t-2) = false, want true")
	}

	if _, err := os.Stat(filepath.Join(stateDir, "tiles.json")); err != nil {
		t.Fatalf("expected tiles.json in state dir: %v", err)
	}

	// Reload into a fresh galleryWindow and verify exact state & counts.
	g2 := newGalleryWindow(true, filepath.Join(stateDir, "annotations.json"))
	if err := g2.SetStateDir(stateDir); err != nil {
		t.Fatalf("SetStateDir(2): %v", err)
	}
	reloaded := g2.Tiles()
	if len(reloaded) != 2 || reloaded[0].TileID != "t-1" || reloaded[1].TileID != "t-3" {
		t.Fatalf("unexpected reloaded tiles: %+v", reloaded)
	}
	total, passing, issues := g2.tileCounts(reloaded)
	if total != 2 || passing != 1 || issues != 1 {
		t.Fatalf("reloaded tileCounts = (%d,%d,%d), want (2,1,1)", total, passing, issues)
	}
}

func TestGalleryPublishTimeCountsValidationAndChangedBadge(t *testing.T) {
	g := newGalleryWindow(true, filepath.Join(t.TempDir(), "ann.json"))

	// D3: publish-time pass/err computation even when caller leaves assertion counts at 0.
	if err := g.UpsertTile(GalleryTile{
		TileID:    "clean-render",
		AgentID:   "render-bot",
		Component: "CleanView",
		PNGPath:   "/tmp/clean.png",
	}); err != nil {
		t.Fatalf("UpsertTile(clean): %v", err)
	}
	if err := g.UpsertTile(GalleryTile{
		TileID:       "err-render",
		AgentID:      "render-bot",
		Component:    "BrokenView",
		ErrorSummary: "syntax error",
	}); err != nil {
		t.Fatalf("UpsertTile(err): %v", err)
	}

	total, passing, issues := g.tileCounts(g.Tiles())
	if total != 2 || passing != 1 || issues != 1 {
		t.Fatalf("tileCounts = (%d,%d,%d), want (2,1,1)", total, passing, issues)
	}

	// E15: validateAgentID table-driven tests.
	agentCases := []struct {
		id      string
		wantErr bool
	}{
		{"worker-1", false},
		{"agent_a.2:main", false},
		{"", true},
		{"has space", true},
		{"bad/slash", true},
		{strings.Repeat("a", maxAgentIDLen+1), true},
	}
	for _, tc := range agentCases {
		err := validateAgentID(tc.id)
		if (err != nil) != tc.wantErr {
			t.Errorf("validateAgentID(%q) err=%v, wantErr=%v", tc.id, err, tc.wantErr)
		}
	}
	if err := g.UpsertTile(GalleryTile{TileID: "bad-agent-tile", AgentID: "bad agent"}); err == nil {
		t.Fatal("expected UpsertTile to reject invalid agent_id")
	}

	// E16: Changed badge tracks updates and clears on focus.
	if g.isTileChanged("clean-render") {
		t.Fatal("newly inserted tile should not be marked changed")
	}
	if err := g.UpsertTile(GalleryTile{TileID: "clean-render", AgentID: "render-bot", PNGPath: "/tmp/clean2.png"}); err != nil {
		t.Fatalf("re-upsert clean-render: %v", err)
	}
	if !g.isTileChanged("clean-render") {
		t.Fatal("updated tile should be marked changed")
	}
	if got := len(g.filterTiles(g.Tiles(), "changed")); got != 1 {
		t.Fatalf("filterTiles(changed) = %d, want 1", got)
	}
	g.setFocusedTile("clean-render")
	if g.isTileChanged("clean-render") {
		t.Fatal("focusing tile should clear changed badge")
	}

	// E14: startup log mentions default-off modes.
	msg := formatGalleryStartupLog("/tmp/g.sock", "", "", defaultCursorTTL, false)
	for _, want := range []string{"-name off", "off (-state)", "ctl-log=off"} {
		if !strings.Contains(msg, want) {
			t.Errorf("startup log %q missing %q", msg, want)
		}
	}
}

func TestGalleryAsyncDylibLoadOffMainThread(t *testing.T) {
	g := newGalleryWindow(true, filepath.Join(t.TempDir(), "ann.json"))
	rev0 := g.revision.Peek()

	started := make(chan struct{}, 1)
	release := make(chan struct{})
	var calls atomic.Int32

	g.dylibLoader = func(path string) (*preview.Bundle, error) {
		calls.Add(1)
		select {
		case started <- struct{}{}:
		default:
		}
		<-release
		return nil, errors.New("simulated load complete")
	}

	tile := GalleryTile{
		TileID:    "live-1",
		DylibPath: "/tmp/fake-live.dylib",
	}

	// loadLiveEntry MUST return immediately without blocking on dylibLoader.
	start := time.Now()
	if _, ok := g.loadLiveEntry(tile); ok {
		t.Fatal("expected initial loadLiveEntry to return false while loading asynchronously")
	}
	if elapsed := time.Since(start); elapsed > 100*time.Millisecond {
		t.Fatalf("loadLiveEntry blocked caller for %v", elapsed)
	}

	// Wait for background goroutine to start; second call must deduplicate.
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("background dylibLoader did not start")
	}
	_, _ = g.loadLiveEntry(tile)
	if calls.Load() != 1 {
		t.Fatalf("expected 1 deduplicated loader call, got %d", calls.Load())
	}

	close(release)

	// Wait for background load to finish and bump revision.
	deadline := time.Now().Add(time.Second)
	for time.Now().Before(deadline) {
		if g.revision.Peek() > rev0 {
			break
		}
		time.Sleep(5 * time.Millisecond)
	}
	if g.revision.Peek() <= rev0 {
		t.Fatal("expected async dylib load completion to bump revision via notifyRefresh")
	}
	g.mu.RLock()
	_, hasErr := g.bundleErrs[tile.DylibPath]
	loading := g.bundleLoading[tile.DylibPath]
	g.mu.RUnlock()
	if !hasErr || loading {
		t.Fatalf("unexpected bundle state after load: hasErr=%v loading=%v", hasErr, loading)
	}
}
