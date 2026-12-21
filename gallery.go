//go:build darwin && arm64

package main

import (
	"bufio"
	"encoding/binary"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"hash/fnv"
	"image"
	"image/png"
	"io"
	"log"
	"math"
	"os"
	"os/signal"
	"path/filepath"
	"runtime/pprof"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/tmc/swiftpreview/internal/annotation"

	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

const (
	defaultCursorTTL       = 15 * time.Second
	maxAgentIDLen          = 64
	maxPNGSizeCacheEntries = 512
	maxThumbCacheEntries   = 256
	maxGridThumbPx         = 768
)

// validateAgentID checks that an agent_id is safe and well-formed:
// 1..64 characters from [A-Za-z0-9._:-].
func validateAgentID(id string) error {
	id = strings.TrimSpace(id)
	if id == "" {
		return errors.New("agent_id is required")
	}
	if len(id) > maxAgentIDLen {
		return fmt.Errorf("agent_id %q exceeds %d characters", id, maxAgentIDLen)
	}
	for _, r := range id {
		ok := (r >= 'a' && r <= 'z') ||
			(r >= 'A' && r <= 'Z') ||
			(r >= '0' && r <= '9') ||
			r == '.' || r == '_' || r == '-' || r == ':'
		if !ok {
			return fmt.Errorf("invalid agent_id %q (allowed: letters, digits, '.', '_', '-', ':')", id)
		}
	}
	return nil
}

// GhostCursor represents a live multiplayer agent cursor overlaid on a gallery tile.
type GhostCursor struct {
	AgentID   string    `json:"agent_id"`
	TileID    string    `json:"tile_id"`
	X         float64   `json:"x"`                // normalized 0..1 within tile image
	Y         float64   `json:"y"`                // normalized 0..1 within tile image
	Action    string    `json:"action,omitempty"` // e.g. "compiling", "rendering", "clicking", "hovering", "auditing"
	Label     string    `json:"label,omitempty"`  // short status text
	ColorHex  string    `json:"color_hex,omitempty"`
	UpdatedAt time.Time `json:"updated_at"`
}

var ghostCursorPalette = []string{
	"#3B82F6", // vivid blue
	"#EC4899", // vivid pink
	"#10B981", // emerald
	"#F59E0B", // amber
	"#8B5CF6", // violet
	"#06B6D4", // cyan
	"#EF4444", // coral red
	"#F97316", // tangerine
}

func ghostCursorColor(agentID string) string {
	h := fnv.New32a()
	_, _ = h.Write([]byte(agentID))
	return ghostCursorPalette[h.Sum32()%uint32(len(ghostCursorPalette))]
}

func clampUnit(v float64) float64 {
	if math.IsNaN(v) || v < 0 {
		return 0
	}
	if v > 1 {
		return 1
	}
	return v
}

func parseHexColor(hex string) ui.Color {
	s := strings.TrimPrefix(strings.TrimSpace(hex), "#")
	if len(s) != 6 {
		return ui.ColorBlue
	}
	v, err := strconv.ParseUint(s, 16, 32)
	if err != nil {
		return ui.ColorBlue
	}
	r := float64((v>>16)&0xff) / 255.0
	g := float64((v>>8)&0xff) / 255.0
	b := float64(v&0xff) / 255.0
	return ui.ColorRGB(r, g, b)
}

func isActiveCursorAction(action string) bool {
	switch strings.ToLower(strings.TrimSpace(action)) {
	case "clicking", "compiling", "rendering", "auditing":
		return true
	default:
		return false
	}
}

// GalleryTile represents a single live preview card pushed by an agent or
// worker into the multi-agent gallery dashboard.
type GalleryTile struct {
	TileID           string    `json:"tile_id"`
	AgentID          string    `json:"agent_id,omitempty"`
	Component        string    `json:"component,omitempty"`
	File             string    `json:"file,omitempty"`
	PNGPath          string    `json:"png_path,omitempty"`
	DylibPath        string    `json:"dylib_path,omitempty"`
	PreviewIndex     int       `json:"preview_index,omitempty"`
	PreviewName      string    `json:"preview_name,omitempty"`
	CompileMS        int64     `json:"compile_ms,omitempty"`
	RenderMS         int64     `json:"render_ms,omitempty"`
	LintWarnings     []string  `json:"lint_warnings,omitempty"`
	AssertionsPassed int       `json:"assertions_passed,omitempty"`
	AssertionsFailed int       `json:"assertions_failed,omitempty"`
	ErrorSummary     string    `json:"error_summary,omitempty"`
	UpdatedAt        time.Time `json:"updated_at"`
}

func (t GalleryTile) hasError() bool {
	return strings.TrimSpace(t.ErrorSummary) != "" || t.AssertionsFailed > 0
}

func (t GalleryTile) hasWarning() bool {
	return !t.hasError() && len(t.LintWarnings) > 0
}

func (t GalleryTile) displayTitle() string {
	if s := strings.TrimSpace(t.Component); s != "" {
		return s
	}
	if s := strings.TrimSpace(t.File); s != "" {
		return filepath.Base(s)
	}
	return t.TileID
}

func cloneTile(t GalleryTile) GalleryTile {
	if len(t.LintWarnings) > 0 {
		w := make([]string, len(t.LintWarnings))
		copy(w, t.LintWarnings)
		t.LintWarnings = w
	}
	return t
}

// normalizeTileCounts computes pass/err assertion counts at publish time when
// the caller only populated ErrorSummary or a rendered PNG/dylib without
// explicit assertion counters.
func normalizeTileCounts(t *GalleryTile) {
	if strings.TrimSpace(t.ErrorSummary) != "" && t.AssertionsFailed == 0 {
		t.AssertionsFailed = 1
		return
	}
	if !t.hasError() && t.AssertionsPassed == 0 {
		if strings.TrimSpace(t.PNGPath) != "" || strings.TrimSpace(t.DylibPath) != "" || t.RenderMS > 0 {
			t.AssertionsPassed = 1
		}
	}
}

type galleryWindow struct {
	mu               sync.RWMutex
	tiles            map[string]GalleryTile
	order            []string
	changedTiles     map[string]time.Time
	cursors          map[string]GhostCursor
	cursorTTL        time.Duration
	annotations      *annotation.Store
	tilesPersistPath string
	lastImgRect      [4]float64
	refreshCh        chan struct{}
	refreshStop      chan struct{}
	refreshDone      chan struct{}
	bundles          map[string]*preview.Bundle
	bundleErrs       map[string]error
	bundleLoading    map[string]bool
	dylibLoader      func(string) (*preview.Bundle, error)

	thumbMu    sync.Mutex
	thumbDir   string
	thumbSeq   uint64
	thumbCache map[string]thumbCacheEntry

	// Cached snapshots read by ctlStatus() without hopping to the macOS main thread.
	snapFocused string
	snapDark    bool

	revision     *ui.State[int64]
	darkMode     *ui.State[bool]
	liveMode     *ui.State[bool]
	filter       *ui.State[string]
	agentFilter  *ui.State[string]
	focusedTile  *ui.State[string]
	annotateMode *ui.State[bool]
	showSidebar  *ui.State[bool]
	selRect      *ui.State[[4]float64]
	annotateNote *ui.State[string]
	status       *ui.State[string]
}

func newGalleryWindow(dark bool, persistPath string) *galleryWindow {
	if persistPath == "" {
		persistPath = annotation.DefaultPath()
	}
	return &galleryWindow{
		tiles:         make(map[string]GalleryTile),
		changedTiles:  make(map[string]time.Time),
		cursors:       make(map[string]GhostCursor),
		cursorTTL:     defaultCursorTTL,
		annotations:   annotation.New(persistPath),
		bundles:       make(map[string]*preview.Bundle),
		bundleErrs:    make(map[string]error),
		bundleLoading: make(map[string]bool),
		dylibLoader:   preview.LoadDylib,
		thumbCache:    make(map[string]thumbCacheEntry),
		snapDark:      dark,
		revision:      ui.NewState[int64](0),
		darkMode:      ui.NewState(dark),
		liveMode:      ui.NewState(true),
		filter:        ui.NewState("all"),
		agentFilter:   ui.NewState(""),
		focusedTile:   ui.NewState(""),
		annotateMode:  ui.NewState(false),
		showSidebar:   ui.NewState(true),
		selRect:       ui.NewState([4]float64{}),
		annotateNote:  ui.NewState(""),
		status:        ui.NewState(""),
	}
}

func (g *galleryWindow) setFocusedTile(id string) {
	g.mu.Lock()
	g.snapFocused = id
	if id != "" {
		delete(g.changedTiles, id)
	}
	g.mu.Unlock()
	g.focusedTile.Set(id)
}

func (g *galleryWindow) setDarkMode(dark bool) {
	g.mu.Lock()
	g.snapDark = dark
	g.mu.Unlock()
	g.darkMode.Set(dark)
}

func (g *galleryWindow) darkModeSnapshot() bool {
	g.mu.RLock()
	dark := g.snapDark
	g.mu.RUnlock()
	return dark
}

func (g *galleryWindow) isTileChanged(tileID string) bool {
	g.mu.RLock()
	_, ok := g.changedTiles[tileID]
	g.mu.RUnlock()
	return ok
}

// SetStateDir configures persistent storage for gallery tiles (tiles.json) and
// annotations in dir, and reloads any previously saved tiles.
func (g *galleryWindow) SetStateDir(dir string) error {
	dir = strings.TrimSpace(dir)
	if dir == "" {
		return nil
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("gallery: create state dir %s: %w", dir, err)
	}
	g.mu.Lock()
	g.tilesPersistPath = filepath.Join(dir, "tiles.json")
	g.mu.Unlock()
	return g.LoadPersistedTiles()
}

// LoadPersistedTiles reloads saved tiles from tilesPersistPath if present.
func (g *galleryWindow) LoadPersistedTiles() error {
	g.mu.RLock()
	path := g.tilesPersistPath
	g.mu.RUnlock()
	if path == "" {
		return nil
	}
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return fmt.Errorf("gallery: read state %s: %w", path, err)
	}
	var tiles []GalleryTile
	if err := json.Unmarshal(data, &tiles); err != nil {
		return fmt.Errorf("gallery: decode state %s: %w", path, err)
	}
	g.mu.Lock()
	for _, tile := range tiles {
		tile.TileID = strings.TrimSpace(tile.TileID)
		if tile.TileID == "" {
			continue
		}
		normalizeTileCounts(&tile)
		if _, exists := g.tiles[tile.TileID]; !exists {
			g.order = append(g.order, tile.TileID)
		}
		g.tiles[tile.TileID] = cloneTile(tile)
	}
	g.mu.Unlock()
	if len(tiles) > 0 {
		g.notifyRefresh()
	}
	return nil
}

func (g *galleryWindow) savePersistedTiles() error {
	g.mu.RLock()
	path := g.tilesPersistPath
	g.mu.RUnlock()
	if path == "" {
		return nil
	}
	tiles := g.Tiles()
	data, err := json.MarshalIndent(tiles, "", "  ")
	if err != nil {
		return fmt.Errorf("gallery: encode tiles state: %w", err)
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("gallery: mkdir state dir: %w", err)
	}
	tmp, err := os.CreateTemp(dir, "tiles-*.json.tmp")
	if err != nil {
		return fmt.Errorf("gallery: create temp state file: %w", err)
	}
	tmpPath := tmp.Name()
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		return fmt.Errorf("gallery: write temp state file: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpPath)
		return fmt.Errorf("gallery: sync temp state file: %w", err)
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpPath)
		return fmt.Errorf("gallery: close temp state file: %w", err)
	}
	if err := os.Rename(tmpPath, path); err != nil {
		_ = os.Remove(tmpPath)
		return fmt.Errorf("gallery: rename state file: %w", err)
	}
	return nil
}

// preloadDylibAsync loads a compiled preview dylib off the macOS main thread,
// caches it in g.bundles (or records the error in g.bundleErrs), and triggers
// a UI refresh once ready so mounting live tiles never stalls the UI.
func (g *galleryWindow) preloadDylibAsync(dylib string) {
	dylib = strings.TrimSpace(dylib)
	if dylib == "" {
		return
	}
	g.mu.Lock()
	if g.bundles == nil {
		g.bundles = make(map[string]*preview.Bundle)
	}
	if g.bundleErrs == nil {
		g.bundleErrs = make(map[string]error)
	}
	if g.bundleLoading == nil {
		g.bundleLoading = make(map[string]bool)
	}
	if _, ok := g.bundles[dylib]; ok {
		g.mu.Unlock()
		return
	}
	if _, failed := g.bundleErrs[dylib]; failed {
		g.mu.Unlock()
		return
	}
	if g.bundleLoading[dylib] {
		g.mu.Unlock()
		return
	}
	g.bundleLoading[dylib] = true
	loader := g.dylibLoader
	if loader == nil {
		loader = preview.LoadDylib
	}
	g.mu.Unlock()

	go func() {
		b, err := loader(dylib)
		g.mu.Lock()
		delete(g.bundleLoading, dylib)
		if err != nil {
			g.bundleErrs[dylib] = err
		} else {
			g.bundles[dylib] = b
		}
		g.mu.Unlock()
		g.notifyRefresh()
	}()
}

// loadLiveEntry returns the cached *preview.Entry for t.DylibPath without
// blocking the caller. If the dylib is not yet loaded, it starts an async
// background load and returns (nil, false) until the refresh fires.
func (g *galleryWindow) loadLiveEntry(t GalleryTile) (*preview.Entry, bool) {
	dylib := strings.TrimSpace(t.DylibPath)
	if dylib == "" {
		return nil, false
	}

	g.mu.RLock()
	bundle, ok := g.bundles[dylib]
	_, failed := g.bundleErrs[dylib]
	g.mu.RUnlock()

	if failed {
		return nil, false
	}
	if !ok {
		g.preloadDylibAsync(dylib)
		return nil, false
	}

	entries := bundle.Entries()
	if len(entries) == 0 {
		return nil, false
	}
	wantName := strings.TrimSpace(t.PreviewName)
	if wantName != "" {
		for _, e := range entries {
			if strings.EqualFold(strings.TrimSpace(e.Name), wantName) {
				return e, true
			}
		}
	}
	idx := t.PreviewIndex
	if idx < 0 || idx >= len(entries) {
		idx = 0
	}
	return entries[idx], true
}

func (g *galleryWindow) enableAsyncRefresh() {
	g.mu.Lock()
	if g.refreshCh != nil {
		g.mu.Unlock()
		return
	}
	ch := make(chan struct{}, 1)
	stop := make(chan struct{})
	done := make(chan struct{})
	g.refreshCh = ch
	g.refreshStop = stop
	g.refreshDone = done
	g.mu.Unlock()

	go func() {
		defer close(done)
		for {
			select {
			case <-stop:
				return
			case <-ch:
				g.revision.Update(func(v int64) int64 { return v + 1 })
			}
		}
	}()
}

// Close stops background refresh goroutines and deletes any generated grid
// thumbnail cache files owned by this gallery window. Close is idempotent.
func (g *galleryWindow) Close() {
	g.mu.Lock()
	stop := g.refreshStop
	done := g.refreshDone
	g.refreshStop = nil
	g.refreshDone = nil
	g.refreshCh = nil
	g.mu.Unlock()

	if stop != nil {
		close(stop)
		if done != nil {
			<-done
		}
	}
	g.clearThumbCache()
}

func (g *galleryWindow) notifyRefresh() {
	g.mu.RLock()
	ch := g.refreshCh
	g.mu.RUnlock()
	if ch == nil {
		g.revision.Update(func(v int64) int64 { return v + 1 })
		return
	}
	select {
	case ch <- struct{}{}:
	default:
	}
}

// pruneUnreferencedBundlesLocked deletes cached preview bundles and load errors
// whose dylib path is no longer referenced by any active tile. Caller must hold g.mu.
func (g *galleryWindow) pruneUnreferencedBundlesLocked() {
	if len(g.bundles) == 0 && len(g.bundleErrs) == 0 {
		return
	}
	referenced := make(map[string]struct{}, len(g.tiles))
	for _, t := range g.tiles {
		if d := strings.TrimSpace(t.DylibPath); d != "" {
			referenced[d] = struct{}{}
		}
	}
	for d := range g.bundles {
		if _, ok := referenced[d]; !ok && !g.bundleLoading[d] {
			delete(g.bundles, d)
		}
	}
	for d := range g.bundleErrs {
		if _, ok := referenced[d]; !ok && !g.bundleLoading[d] {
			delete(g.bundleErrs, d)
		}
	}
}

// pruneUnreferencedPNGs evicts cached thumbnails and PNG size metadata for any
// path in candidates that is no longer referenced by an active tile.
func (g *galleryWindow) pruneUnreferencedPNGs(candidates []string) {
	if len(candidates) == 0 {
		return
	}
	g.mu.RLock()
	referenced := make(map[string]struct{}, len(g.tiles))
	for _, t := range g.tiles {
		if p := strings.TrimSpace(t.PNGPath); p != "" {
			referenced[p] = struct{}{}
		}
	}
	g.mu.RUnlock()

	seen := make(map[string]struct{}, len(candidates))
	for _, p := range candidates {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		if _, dup := seen[p]; dup {
			continue
		}
		seen[p] = struct{}{}
		if _, stillUsed := referenced[p]; stillUsed {
			continue
		}
		g.evictThumbnail(p)
		evictPNGSizeCache(p)
	}
}

// UpdateCursor records or updates an agent's ghost cursor position and bumps the
// gallery revision so the overlay refreshes.
func (g *galleryWindow) UpdateCursor(c GhostCursor) error {
	c.AgentID = strings.TrimSpace(c.AgentID)
	if err := validateAgentID(c.AgentID); err != nil {
		return fmt.Errorf("gallery: %w", err)
	}
	c.TileID = strings.TrimSpace(c.TileID)
	c.Action = strings.TrimSpace(c.Action)
	c.Label = strings.TrimSpace(c.Label)
	c.ColorHex = strings.TrimSpace(c.ColorHex)
	c.X = clampUnit(c.X)
	c.Y = clampUnit(c.Y)
	if c.ColorHex == "" {
		c.ColorHex = ghostCursorColor(c.AgentID)
	}
	if c.UpdatedAt.IsZero() {
		c.UpdatedAt = time.Now().UTC()
	}

	g.mu.Lock()
	if c.TileID != "" && len(g.tiles) > 0 {
		if _, ok := g.tiles[c.TileID]; !ok {
			g.mu.Unlock()
			return fmt.Errorf("gallery: unknown tile_id %q", c.TileID)
		}
	}
	if g.cursors == nil {
		g.cursors = make(map[string]GhostCursor)
	}
	g.cursors[c.AgentID] = c
	g.mu.Unlock()

	g.notifyRefresh()
	return nil
}

// ClearCursors removes the ghost cursor for agentID, or all cursors if agentID
// is empty. It returns the number of cursors removed.
func (g *galleryWindow) ClearCursors(agentID string) int {
	agentID = strings.TrimSpace(agentID)
	g.mu.Lock()
	removed := 0
	if agentID == "" {
		removed = len(g.cursors)
		g.cursors = make(map[string]GhostCursor)
	} else if _, ok := g.cursors[agentID]; ok {
		delete(g.cursors, agentID)
		removed = 1
	}
	g.mu.Unlock()
	if removed > 0 {
		g.notifyRefresh()
	}
	return removed
}

func (g *galleryWindow) effectiveCursorTTL() time.Duration {
	if g.cursorTTL > 0 {
		return g.cursorTTL
	}
	return defaultCursorTTL
}

// pruneExpiredCursors deletes any ghost cursors older than cursorTTL as of now
// and returns how many entries were removed.
func (g *galleryWindow) pruneExpiredCursors(now time.Time) int {
	if now.IsZero() {
		now = time.Now().UTC()
	}
	ttl := g.effectiveCursorTTL()

	g.mu.Lock()
	defer g.mu.Unlock()

	pruned := 0
	for id, c := range g.cursors {
		if now.Sub(c.UpdatedAt) > ttl {
			delete(g.cursors, id)
			pruned++
		}
	}
	return pruned
}

// ActiveCursors returns non-expired ghost cursors for tileID (or all active
// cursors if tileID == ""), sorted deterministically by AgentID, while pruning
// expired entries.
func (g *galleryWindow) ActiveCursors(tileID string, now time.Time) []GhostCursor {
	if now.IsZero() {
		now = time.Now().UTC()
	}
	tileID = strings.TrimSpace(tileID)
	ttl := g.effectiveCursorTTL()

	g.mu.Lock()
	var out []GhostCursor
	for id, c := range g.cursors {
		if now.Sub(c.UpdatedAt) > ttl {
			delete(g.cursors, id)
			continue
		}
		if tileID == "" || c.TileID == tileID {
			out = append(out, c)
		}
	}
	g.mu.Unlock()

	sort.Slice(out, func(i, j int) bool {
		return out[i].AgentID < out[j].AgentID
	})
	return out
}

func (g *galleryWindow) upsertTile(tile GalleryTile) (string, error) {
	tile.TileID = strings.TrimSpace(tile.TileID)
	if tile.TileID == "" {
		return "", fmt.Errorf("gallery: tile_id is required")
	}
	tile.AgentID = strings.TrimSpace(tile.AgentID)
	if tile.AgentID != "" {
		if err := validateAgentID(tile.AgentID); err != nil {
			return "", fmt.Errorf("gallery: %w", err)
		}
	}
	if tile.UpdatedAt.IsZero() {
		tile.UpdatedAt = time.Now().UTC()
	}
	normalizeTileCounts(&tile)

	g.mu.Lock()
	action := "inserted"
	var oldPNGs []string
	if prev, exists := g.tiles[tile.TileID]; exists {
		action = "updated"
		if g.changedTiles == nil {
			g.changedTiles = make(map[string]time.Time)
		}
		g.changedTiles[tile.TileID] = tile.UpdatedAt
		if prev.PNGPath != "" && prev.PNGPath != tile.PNGPath {
			oldPNGs = append(oldPNGs, prev.PNGPath)
		}
	} else {
		g.order = append(g.order, tile.TileID)
	}
	g.tiles[tile.TileID] = cloneTile(tile)
	g.pruneUnreferencedBundlesLocked()
	g.mu.Unlock()

	g.pruneUnreferencedPNGs(oldPNGs)
	if err := g.savePersistedTiles(); err != nil {
		log.Printf("swiftpreview gallery: persist tiles: %v", err)
	}
	g.notifyRefresh()
	return action, nil
}

// UpsertTile inserts or updates a tile in the gallery and triggers a UI refresh.
func (g *galleryWindow) UpsertTile(tile GalleryTile) error {
	_, err := g.upsertTile(tile)
	return err
}

// UpsertTilesBatch inserts or updates multiple tiles in one batch, persisting
// once and triggering a single UI refresh.
func (g *galleryWindow) UpsertTilesBatch(tiles []GalleryTile) (int, error) {
	if len(tiles) == 0 {
		return 0, nil
	}
	now := time.Now().UTC()
	prepared := make([]GalleryTile, 0, len(tiles))
	for i, tile := range tiles {
		tile.TileID = strings.TrimSpace(tile.TileID)
		if tile.TileID == "" {
			return 0, fmt.Errorf("gallery: tile %d: tile_id is required", i)
		}
		tile.AgentID = strings.TrimSpace(tile.AgentID)
		if tile.AgentID != "" {
			if err := validateAgentID(tile.AgentID); err != nil {
				return 0, fmt.Errorf("gallery: tile %d: %w", i, err)
			}
		}
		if tile.UpdatedAt.IsZero() {
			tile.UpdatedAt = now
		}
		normalizeTileCounts(&tile)
		prepared = append(prepared, cloneTile(tile))
	}

	g.mu.Lock()
	if g.changedTiles == nil {
		g.changedTiles = make(map[string]time.Time)
	}
	var oldPNGs []string
	for _, tile := range prepared {
		if prev, exists := g.tiles[tile.TileID]; exists {
			g.changedTiles[tile.TileID] = tile.UpdatedAt
			if prev.PNGPath != "" && prev.PNGPath != tile.PNGPath {
				oldPNGs = append(oldPNGs, prev.PNGPath)
			}
		} else {
			g.order = append(g.order, tile.TileID)
		}
		g.tiles[tile.TileID] = tile
	}
	g.pruneUnreferencedBundlesLocked()
	g.mu.Unlock()

	g.pruneUnreferencedPNGs(oldPNGs)
	if err := g.savePersistedTiles(); err != nil {
		log.Printf("swiftpreview gallery: persist tiles: %v", err)
	}
	g.notifyRefresh()
	return len(prepared), nil
}

// RemoveTile deletes the tile with the given ID. It returns true if removed.
func (g *galleryWindow) RemoveTile(id string) bool {
	id = strings.TrimSpace(id)
	if id == "" {
		return false
	}
	g.mu.Lock()
	prev, exists := g.tiles[id]
	if !exists {
		g.mu.Unlock()
		return false
	}
	delete(g.tiles, id)
	delete(g.changedTiles, id)
	for i, oid := range g.order {
		if oid == id {
			g.order = append(g.order[:i], g.order[i+1:]...)
			break
		}
	}
	clearFocus := g.snapFocused == id
	if clearFocus {
		g.snapFocused = ""
	}
	g.pruneUnreferencedBundlesLocked()
	g.mu.Unlock()

	if prev.PNGPath != "" {
		g.pruneUnreferencedPNGs([]string{prev.PNGPath})
	}
	if clearFocus || g.focusedTile.Peek() == id {
		g.focusedTile.Set("")
	}
	if err := g.savePersistedTiles(); err != nil {
		log.Printf("swiftpreview gallery: persist tiles: %v", err)
	}
	g.notifyRefresh()
	return true
}

// RemoveTilesByPrefix deletes every tile whose TileID starts with prefix and
// returns the removed tile IDs in insertion order.
func (g *galleryWindow) RemoveTilesByPrefix(prefix string) []string {
	prefix = strings.TrimSpace(prefix)
	if prefix == "" {
		return nil
	}
	g.mu.Lock()
	var removed []string
	var oldPNGs []string
	kept := make([]string, 0, len(g.order))
	clearFocus := false
	for _, id := range g.order {
		if strings.HasPrefix(id, prefix) {
			if prev, ok := g.tiles[id]; ok && prev.PNGPath != "" {
				oldPNGs = append(oldPNGs, prev.PNGPath)
			}
			delete(g.tiles, id)
			delete(g.changedTiles, id)
			removed = append(removed, id)
			if g.snapFocused == id {
				g.snapFocused = ""
				clearFocus = true
			}
		} else {
			kept = append(kept, id)
		}
	}
	g.order = kept
	g.pruneUnreferencedBundlesLocked()
	g.mu.Unlock()

	if len(removed) == 0 {
		return nil
	}
	g.pruneUnreferencedPNGs(oldPNGs)
	if clearFocus || strings.HasPrefix(g.focusedTile.Peek(), prefix) {
		g.focusedTile.Set("")
	}
	if err := g.savePersistedTiles(); err != nil {
		log.Printf("swiftpreview gallery: persist tiles: %v", err)
	}
	g.notifyRefresh()
	return removed
}

// Tiles returns a snapshot of all tiles in insertion order.
func (g *galleryWindow) Tiles() []GalleryTile {
	g.mu.RLock()
	defer g.mu.RUnlock()

	out := make([]GalleryTile, 0, len(g.order))
	for _, id := range g.order {
		if t, ok := g.tiles[id]; ok {
			out = append(out, cloneTile(t))
		}
	}
	return out
}

// Tile returns a copy of the tile with the given ID, if present.
func (g *galleryWindow) Tile(id string) (GalleryTile, bool) {
	g.mu.RLock()
	defer g.mu.RUnlock()
	t, ok := g.tiles[id]
	if !ok {
		return GalleryTile{}, false
	}
	return cloneTile(t), true
}

func (t GalleryTile) hasPassingAssertions() bool {
	return !t.hasError() && t.AssertionsPassed > 0
}

func (g *galleryWindow) tileCounts(tiles []GalleryTile) (total, passing, issues int) {
	total = len(tiles)
	for _, t := range tiles {
		if t.hasError() {
			issues++
		} else if t.hasPassingAssertions() {
			passing++
		}
	}
	return total, passing, issues
}

func (g *galleryWindow) filterTiles(tiles []GalleryTile, mode string) []GalleryTile {
	switch mode {
	case "passing":
		out := make([]GalleryTile, 0, len(tiles))
		for _, t := range tiles {
			if t.hasPassingAssertions() {
				out = append(out, t)
			}
		}
		return out
	case "issues":
		out := make([]GalleryTile, 0, len(tiles))
		for _, t := range tiles {
			if t.hasError() || t.hasWarning() {
				out = append(out, t)
			}
		}
		return out
	case "changed":
		out := make([]GalleryTile, 0, len(tiles))
		for _, t := range tiles {
			if g.isTileChanged(t.TileID) {
				out = append(out, t)
			}
		}
		return out
	default:
		return tiles
	}
}

func (g *galleryWindow) filterTilesByAgent(tiles []GalleryTile, agent string) []GalleryTile {
	agent = strings.TrimSpace(agent)
	if agent == "" {
		return tiles
	}
	return filterGalleryTiles(tiles, tileFilter{Agent: agent})
}

func (g *galleryWindow) submitAnnotation() {
	note := strings.TrimSpace(g.annotateNote.Peek())
	rect := g.selRect.Peek()
	if note == "" && rect[2] <= 0 && rect[3] <= 0 {
		g.status.Set("Select a region or enter a note")
		return
	}

	tileID := g.focusedTile.Peek()
	ann := HumanAnnotation{
		TileID: tileID,
		Rect:   rect,
		Note:   note,
	}
	if tileID != "" {
		if tile, ok := g.Tile(tileID); ok {
			ann.PreviewName = tile.displayTitle()
			ann.File = tile.File
			if tile.PNGPath != "" && (rect[2] > 0 || rect[3] > 0) {
				cropRect, cropScale := g.mapSelectionToImage(tile.PNGPath, rect)
				ann.Rect = cropRect
				cropDir := filepath.Dir(g.annotations.Path)
				cropPath := filepath.Join(cropDir, fmt.Sprintf("swiftpreview-crop-%d.png", time.Now().UnixNano()))
				if err := annotation.Crop(tile.PNGPath, cropRect, cropScale, cropPath); err == nil {
					ann.CropPNGPath = cropPath
				}
			}
		}
	}
	if ann.PreviewName == "" {
		ann.PreviewName = "swiftpreview gallery"
	}

	if _, err := g.annotations.Add(ann); err != nil {
		if ann.CropPNGPath != "" {
			_ = os.Remove(ann.CropPNGPath)
		}
		g.status.Set(fmt.Sprintf("Annotation save failed: %v", err))
		return
	}
	g.annotateNote.Set("")
	g.status.Set("Annotation sent to agent")
}

func (g *galleryWindow) mapSelectionToImage(pngPath string, boxRect [4]float64) ([4]float64, float64) {
	g.mu.RLock()
	imgRect := g.lastImgRect
	g.mu.RUnlock()

	if imgRect[2] <= 0 || imgRect[3] <= 0 {
		return boxRect, 1.0
	}
	f, err := os.Open(pngPath)
	if err != nil {
		return boxRect, 1.0
	}
	cfg, cfgErr := png.DecodeConfig(f)
	_ = f.Close()
	if cfgErr != nil || cfg.Width <= 0 || cfg.Height <= 0 {
		return boxRect, 1.0
	}

	// Convert box-relative marquee rect into pixel-exact PNG coordinates.
	scaleX := float64(cfg.Width) / imgRect[2]
	scaleY := float64(cfg.Height) / imgRect[3]
	px := math.Max(0, (boxRect[0]-imgRect[0])*scaleX)
	py := math.Max(0, (boxRect[1]-imgRect[1])*scaleY)
	pw := math.Max(1, boxRect[2]*scaleX)
	ph := math.Max(1, boxRect[3]*scaleY)
	return [4]float64{px, py, pw, ph}, 1.0
}

func (g *galleryWindow) clearSelection() {
	g.selRect.Set([4]float64{})
	g.annotateNote.Set("")
}

// ctlTarget, ctlTileTarget, ctlBatchTileTarget, ctlAnnotationTarget, and ctlCursorTarget implementations.

func (g *galleryWindow) ctlStatus() ctlResponse {
	tiles := g.Tiles()
	g.mu.RLock()
	focused := g.snapFocused
	dark := g.snapDark
	g.mu.RUnlock()

	selIdx := -1
	seenFiles := make(map[string]bool)
	var files []string
	previews := make([]ctlPreviewInfo, 0, len(tiles))
	for i, t := range tiles {
		if t.TileID == focused {
			selIdx = i
		}
		if f := strings.TrimSpace(t.File); f != "" && !seenFiles[f] {
			seenFiles[f] = true
			files = append(files, f)
		}
		previews = append(previews, ctlPreviewInfo{
			Index:    i,
			Name:     t.displayTitle(),
			Location: t.File,
		})
	}
	return ctlResponse{
		PID:           os.Getpid(),
		SelectedIndex: selIdx,
		SelectedName:  focused,
		DarkMode:      dark,
		Files:         files,
		Previews:      previews,
		Tiles:         tiles,
		Annotations:   g.annotations.List(),
		Cursors:       g.ActiveCursors("", time.Now().UTC()),
	}
}

func (g *galleryWindow) ctlSelect(arg string) (ctlResponse, error) {
	arg = strings.TrimSpace(arg)
	if arg == "" || strings.EqualFold(arg, "all") || strings.EqualFold(arg, "grid") {
		g.setFocusedTile("")
		return g.ctlStatus(), nil
	}
	tiles := g.Tiles()
	if idx, err := strconv.Atoi(arg); err == nil {
		if idx < 0 || idx >= len(tiles) {
			return ctlResponse{}, fmt.Errorf("tile index %d out of range", idx)
		}
		g.setFocusedTile(tiles[idx].TileID)
		return g.ctlStatus(), nil
	}
	// Exact or case-insensitive match on TileID, Component, PreviewName, or displayTitle.
	for _, t := range tiles {
		if t.TileID == arg ||
			strings.EqualFold(t.TileID, arg) ||
			strings.EqualFold(t.Component, arg) ||
			strings.EqualFold(t.PreviewName, arg) ||
			strings.EqualFold(t.displayTitle(), arg) {
			g.setFocusedTile(t.TileID)
			return g.ctlStatus(), nil
		}
	}
	// Case-insensitive substring fallback.
	q := strings.ToLower(arg)
	for _, t := range tiles {
		if strings.Contains(strings.ToLower(t.TileID), q) ||
			strings.Contains(strings.ToLower(t.displayTitle()), q) {
			g.setFocusedTile(t.TileID)
			return g.ctlStatus(), nil
		}
	}
	return ctlResponse{}, fmt.Errorf("tile %q not found", arg)
}

func (g *galleryWindow) ctlScheme(arg string) (ctlResponse, error) {
	var dark bool
	switch strings.ToLower(strings.TrimSpace(arg)) {
	case "dark":
		dark = true
	case "light":
		dark = false
	default:
		return ctlResponse{}, fmt.Errorf("invalid scheme %q (must be dark or light)", arg)
	}
	g.setDarkMode(dark)
	applyAppAppearance(dark)
	resp := g.ctlStatus()
	resp.DarkMode = dark
	return resp, nil
}

func (g *galleryWindow) ctlReload() (ctlResponse, error) {
	g.notifyRefresh()
	return g.ctlStatus(), nil
}

func (g *galleryWindow) ctlScreenshot(outPath string) (ctlResponse, error) {
	outPath = strings.TrimSpace(outPath)
	if outPath == "" {
		return ctlResponse{}, fmt.Errorf("screenshot requires an output PNG path")
	}
	if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
		return ctlResponse{}, fmt.Errorf("create output dir: %w", err)
	}
	dark := g.darkModeSnapshot()
	var renderErr error
	if err := ui.RunOnMain(func() {
		_, renderErr = ui.RenderHostingPNG(outPath, g.view(), ui.RenderOptions{
			Width:  1160,
			Height: 760,
			Dark:   dark,
		})
	}); err != nil {
		return ctlResponse{}, fmt.Errorf("dispatch screenshot: %w", err)
	}
	if renderErr != nil {
		return ctlResponse{}, renderErr
	}
	resp := g.ctlStatus()
	resp.PNGPath = outPath
	return resp, nil
}

func (g *galleryWindow) ctlTileUpsert(tile GalleryTile) (ctlResponse, error) {
	action, err := g.upsertTile(tile)
	if err != nil {
		return ctlResponse{}, err
	}
	return ctlResponse{
		OK:         true,
		PID:        os.Getpid(),
		DarkMode:   g.darkModeSnapshot(),
		TileID:     strings.TrimSpace(tile.TileID),
		TileAction: action,
	}, nil
}

func (g *galleryWindow) ctlTileUpsertBatch(tiles []GalleryTile) (ctlResponse, error) {
	n, err := g.UpsertTilesBatch(tiles)
	if err != nil {
		return ctlResponse{}, err
	}
	return ctlResponse{
		OK:            true,
		PID:           os.Getpid(),
		DarkMode:      g.darkModeSnapshot(),
		UpsertedCount: n,
	}, nil
}

func (g *galleryWindow) ctlTileRemove(tileID string) (ctlResponse, error) {
	if !g.RemoveTile(tileID) {
		return ctlResponse{}, fmt.Errorf("tile %q not found", tileID)
	}
	return g.ctlStatus(), nil
}

func (g *galleryWindow) ctlTileRemovePrefix(prefix string) (ctlResponse, error) {
	removed := g.RemoveTilesByPrefix(prefix)
	resp := g.ctlStatus()
	resp.RemovedCount = len(removed)
	resp.RemovedIDs = removed
	return resp, nil
}

func (g *galleryWindow) ctlTiles() ctlResponse {
	return g.ctlStatus()
}

func (g *galleryWindow) ctlAnnotations() ctlResponse {
	resp := g.ctlStatus()
	resp.Annotations = g.annotations.List()
	return resp
}

func (g *galleryWindow) ctlAnnotate(ann HumanAnnotation) (ctlResponse, error) {
	if ann.TileID != "" {
		if tile, ok := g.Tile(ann.TileID); ok {
			if ann.PreviewName == "" {
				ann.PreviewName = tile.displayTitle()
			}
			if ann.File == "" {
				ann.File = tile.File
			}
			if ann.CropPNGPath == "" && tile.PNGPath != "" && (ann.Rect[2] > 0 || ann.Rect[3] > 0) {
				cropPath := filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-crop-%d.png", time.Now().UnixNano()))
				if err := annotation.Crop(tile.PNGPath, ann.Rect, 2.0, cropPath); err == nil {
					ann.CropPNGPath = cropPath
				}
			}
		}
	}
	if ann.PreviewName == "" {
		ann.PreviewName = "swiftpreview gallery"
	}
	if _, err := g.annotations.Add(ann); err != nil {
		if ann.CropPNGPath != "" {
			_ = os.Remove(ann.CropPNGPath)
		}
		return ctlResponse{}, err
	}
	return g.ctlAnnotations(), nil
}

func (g *galleryWindow) ctlClearAnnotations() (ctlResponse, error) {
	if err := g.annotations.Clear(); err != nil {
		return ctlResponse{}, err
	}
	return g.ctlAnnotations(), nil
}

func (g *galleryWindow) ctlCursorUpdate(c GhostCursor) (ctlResponse, error) {
	if err := g.UpdateCursor(c); err != nil {
		return ctlResponse{}, err
	}
	return ctlResponse{OK: true, PID: os.Getpid(), DarkMode: g.darkModeSnapshot()}, nil
}

func (g *galleryWindow) ctlCursorClear(agentID string) (ctlResponse, error) {
	removed := g.ClearCursors(agentID)
	resp := g.ctlStatus()
	resp.RemovedCount = removed
	return resp, nil
}

func (g *galleryWindow) ctlCursors() ctlResponse {
	resp := g.ctlStatus()
	resp.Cursors = g.ActiveCursors("", time.Now().UTC())
	return resp
}

// buildGhostCursorsOverlay renders Figma-style multiplayer agent pointers,
// optional action pulse rings, and floating agent badges within a boxW x boxH
// container, mapping normalized (0..1) cursor coordinates onto imgRect
// ([x, y, w, h] of the aspect-fitted image inside the container).
func buildGhostCursorsOverlay(cursors []GhostCursor, boxW, boxH float64, imgRect [4]float64) ui.View {
	if len(cursors) == 0 || boxW <= 0 || boxH <= 0 {
		return ui.Rectangle().
			ForegroundStyle(ui.ColorClear).
			FrameSize(boxW, boxH).
			AllowsHitTesting(false)
	}
	if imgRect[2] <= 0 || imgRect[3] <= 0 {
		imgRect = [4]float64{0, 0, boxW, boxH}
	}

	// Place a transparent boxW x boxH spacer first inside a top-leading ZStack
	// so every cursor Offset(px, py) is anchored strictly to (0, 0) rather than
	// the container center.
	markers := make([]ui.Viewable, 0, len(cursors)+1)
	markers = append(markers, ui.Rectangle().ForegroundStyle(ui.ColorClear).FrameSize(boxW, boxH))

	for _, c := range cursors {
		accent := parseHexColor(c.ColorHex)
		nx := clampUnit(c.X)
		ny := clampUnit(c.Y)
		px := imgRect[0] + nx*imgRect[2]
		py := imgRect[1] + ny*imgRect[3]

		pointer := ui.ImageSystem("cursorarrow").
			Font(ui.SystemFont(13)).
			FontWeight(ui.WeightBold).
			ForegroundStyle(accent).
			Shadow(ui.ColorWhite, 1.5, 0, 0).
			Shadow(ui.ColorBlack.Opacity(0.45), 2, 0, 1)

		var pointerView ui.Viewable = pointer
		if isActiveCursorAction(c.Action) {
			pulseRing := ui.Circle().
				Stroke(accent.Opacity(0.55), 2).
				BackgroundColor(accent.Opacity(0.14)).
				CornerRadius(11).
				FrameSize(22, 22).
				Offset(-4, -4)
			pointerView = ui.ZStack(pulseRing, pointer).Alignment(ui.AlignTopLeading)
		}

		badgeText := c.AgentID
		if c.Label != "" {
			badgeText = c.AgentID + " · " + c.Label
		} else if c.Action != "" {
			badgeText = c.AgentID + " · " + c.Action
		}

		pill := ui.Text(badgeText).
			Font(ui.FontCaption2).
			FontWeight(ui.WeightSemibold).
			ForegroundStyle(ui.ColorWhite).
			LineLimit(1).
			PaddingEdges(ui.EdgeHorizontal, 6).
			PaddingEdges(ui.EdgeVertical, 2).
			BackgroundRoundedRect(accent, 6).
			Shadow(ui.ColorBlack.Opacity(0.28), 3, 0, 1)

		var marker ui.View
		if nx > 0.60 {
			// Flip pill to the left of the pointer near the right edge so it never clips.
			pillW := float64(len(badgeText))*6.2 + 16
			shiftX := math.Max(0, px-pillW-6)
			marker = ui.HStack(pill, pointerView).
				Alignment(ui.VerticalTop).
				Spacing(4).
				Offset(shiftX, py)
		} else {
			marker = ui.HStack(pointerView, pill).
				Alignment(ui.VerticalTop).
				Spacing(3).
				Offset(px, py)
		}
		markers = append(markers, marker)
	}

	return ui.ZStack(markers...).
		Alignment(ui.AlignTopLeading).
		AllowsHitTesting(false)
}

type pngSizeCacheEntry struct {
	modTime time.Time
	size    int64
	pxW     int
	pxH     int
	ptW     float64
	ptH     float64
	usedSeq uint64
}

var (
	pngSizeCacheMu  sync.Mutex
	pngSizeCache    = make(map[string]pngSizeCacheEntry)
	pngSizeCacheSeq uint64
)

func evictPNGSizeCache(path string) {
	path = strings.TrimSpace(path)
	if path == "" {
		return
	}
	pngSizeCacheMu.Lock()
	delete(pngSizeCache, path)
	pngSizeCacheMu.Unlock()
}

func pngSizeCacheLen() int {
	pngSizeCacheMu.Lock()
	n := len(pngSizeCache)
	pngSizeCacheMu.Unlock()
	return n
}

// readPNGHeader parses only the PNG signature, IHDR dimensions, and optional
// pHYs DPI chunk from r, stopping before IDAT so pixel data is never read.
func readPNGHeader(r io.Reader) (pxW, pxH int, ptW, ptH float64, ok bool) {
	const pngSig = "\x89PNG\r\n\x1a\n"
	br := bufio.NewReaderSize(io.LimitReader(r, 4<<20), 4096)

	var sig [8]byte
	if _, err := io.ReadFull(br, sig[:]); err != nil || string(sig[:]) != pngSig {
		return 0, 0, 0, 0, false
	}

	scaleX, scaleY := 1.0, 1.0
	var hdr [8]byte
	var ihdr [13]byte
	var phys [9]byte
	var crc [4]byte

	for {
		if _, err := io.ReadFull(br, hdr[:]); err != nil {
			break
		}
		clen := int64(binary.BigEndian.Uint32(hdr[0:4]))
		ctype := string(hdr[4:8])
		if clen < 0 || clen > (4<<20) {
			break
		}
		switch ctype {
		case "IHDR":
			if clen != 13 {
				return 0, 0, 0, 0, false
			}
			if _, err := io.ReadFull(br, ihdr[:]); err != nil {
				return 0, 0, 0, 0, false
			}
			if _, err := io.ReadFull(br, crc[:]); err != nil {
				return 0, 0, 0, 0, false
			}
			pxW = int(binary.BigEndian.Uint32(ihdr[0:4]))
			pxH = int(binary.BigEndian.Uint32(ihdr[4:8]))
			if pxW <= 0 || pxH <= 0 {
				return 0, 0, 0, 0, false
			}
		case "pHYs":
			if clen == 9 {
				if _, err := io.ReadFull(br, phys[:]); err != nil {
					break
				}
				if _, err := io.ReadFull(br, crc[:]); err != nil {
					break
				}
				if phys[8] == 1 {
					ppuX := float64(binary.BigEndian.Uint32(phys[0:4]))
					ppuY := float64(binary.BigEndian.Uint32(phys[4:8]))
					if ppuX > 0 {
						if dpiX := ppuX * 0.0254; dpiX >= 72 {
							scaleX = dpiX / 72.0
						}
					}
					if ppuY > 0 {
						if dpiY := ppuY * 0.0254; dpiY >= 72 {
							scaleY = dpiY / 72.0
						}
					}
				}
			} else if _, err := io.CopyN(io.Discard, br, clen+4); err != nil {
				break
			}
		case "IDAT", "IEND":
			if pxW <= 0 || pxH <= 0 {
				return 0, 0, 0, 0, false
			}
			return pxW, pxH, float64(pxW) / scaleX, float64(pxH) / scaleY, true
		default:
			if _, err := io.CopyN(io.Discard, br, clen+4); err != nil {
				break
			}
		}
	}
	if pxW <= 0 || pxH <= 0 {
		return 0, 0, 0, 0, false
	}
	return pxW, pxH, float64(pxW) / scaleX, float64(pxH) / scaleY, true
}

func pngDimensions(pngPath string) (pxW, pxH int, ptW, ptH float64, ok bool) {
	fi, err := os.Stat(pngPath)
	if err != nil {
		return 0, 0, 0, 0, false
	}
	pngSizeCacheMu.Lock()
	if ent, hit := pngSizeCache[pngPath]; hit && ent.modTime.Equal(fi.ModTime()) && ent.size == fi.Size() {
		pngSizeCacheSeq++
		ent.usedSeq = pngSizeCacheSeq
		pngSizeCache[pngPath] = ent
		pngSizeCacheMu.Unlock()
		return ent.pxW, ent.pxH, ent.ptW, ent.ptH, true
	}
	pngSizeCacheMu.Unlock()

	f, err := os.Open(pngPath)
	if err != nil {
		return 0, 0, 0, 0, false
	}
	pxW, pxH, ptW, ptH, ok = readPNGHeader(f)
	_ = f.Close()
	if !ok {
		return 0, 0, 0, 0, false
	}

	pngSizeCacheMu.Lock()
	if _, exists := pngSizeCache[pngPath]; !exists && len(pngSizeCache) >= maxPNGSizeCacheEntries {
		var oldestKey string
		var oldestSeq uint64
		first := true
		for k, v := range pngSizeCache {
			if first || v.usedSeq < oldestSeq {
				oldestKey = k
				oldestSeq = v.usedSeq
				first = false
			}
		}
		if oldestKey != "" {
			delete(pngSizeCache, oldestKey)
		}
	}
	pngSizeCacheSeq++
	pngSizeCache[pngPath] = pngSizeCacheEntry{
		modTime: fi.ModTime(),
		size:    fi.Size(),
		pxW:     pxW,
		pxH:     pxH,
		ptW:     ptW,
		ptH:     ptH,
		usedSeq: pngSizeCacheSeq,
	}
	pngSizeCacheMu.Unlock()
	return pxW, pxH, ptW, ptH, true
}

// pngPointSize reads a PNG's IHDR dimensions and optional pHYs DPI chunk to
// match NSImage's intrinsic point size on macOS (72 pt/in), caching by
// (path, mtime, size) so SwiftUI redraws avoid repeated disk reads.
func pngPointSize(pngPath string) (ptW, ptH float64, ok bool) {
	_, _, ptW, ptH, ok = pngDimensions(pngPath)
	return ptW, ptH, ok
}

type thumbCacheEntry struct {
	modTime   time.Time
	size      int64
	thumbPath string
	owned     bool
	usedSeq   uint64
}

func (g *galleryWindow) ensureThumbDirLocked() (string, error) {
	if g.thumbDir != "" {
		return g.thumbDir, nil
	}
	dir, err := os.MkdirTemp("", "swiftpreview-thumbs-*")
	if err != nil {
		return "", err
	}
	g.thumbDir = dir
	return dir, nil
}

func (g *galleryWindow) evictThumbnail(srcPath string) {
	srcPath = strings.TrimSpace(srcPath)
	if srcPath == "" {
		return
	}
	g.thumbMu.Lock()
	ent, ok := g.thumbCache[srcPath]
	if ok {
		delete(g.thumbCache, srcPath)
	}
	g.thumbMu.Unlock()
	if ok && ent.owned && ent.thumbPath != "" {
		_ = os.Remove(ent.thumbPath)
		evictPNGSizeCache(ent.thumbPath)
	}
}

func (g *galleryWindow) clearThumbCache() {
	g.thumbMu.Lock()
	old := g.thumbCache
	dir := g.thumbDir
	g.thumbCache = make(map[string]thumbCacheEntry)
	g.thumbDir = ""
	g.thumbMu.Unlock()

	for _, ent := range old {
		if ent.owned && ent.thumbPath != "" {
			evictPNGSizeCache(ent.thumbPath)
		}
	}
	if dir != "" {
		_ = os.RemoveAll(dir)
	}
}

func (g *galleryWindow) thumbCacheLen() int {
	g.thumbMu.Lock()
	n := len(g.thumbCache)
	g.thumbMu.Unlock()
	return n
}

// thumbnailPath returns a downsampled thumbnail PNG path for grid cards keyed
// by (srcPath, mtime, size), avoiding full-resolution 2x Retina ImageIO
// allocations for every card in the gallery grid.
func (g *galleryWindow) thumbnailPath(srcPath string) string {
	srcPath = strings.TrimSpace(srcPath)
	if srcPath == "" {
		return ""
	}
	fi, err := os.Stat(srcPath)
	if err != nil {
		return srcPath
	}

	g.thumbMu.Lock()
	if g.thumbCache == nil {
		g.thumbCache = make(map[string]thumbCacheEntry)
	}
	if ent, hit := g.thumbCache[srcPath]; hit && ent.modTime.Equal(fi.ModTime()) && ent.size == fi.Size() {
		g.thumbSeq++
		ent.usedSeq = g.thumbSeq
		g.thumbCache[srcPath] = ent
		path := ent.thumbPath
		owned := ent.owned
		g.thumbMu.Unlock()
		if !owned {
			return path
		}
		if _, sErr := os.Stat(path); sErr == nil {
			return path
		}
		// Regenerate below if the cached temp file disappeared.
	} else {
		g.thumbMu.Unlock()
	}

	pxW, pxH, _, _, ok := pngDimensions(srcPath)
	if !ok || (pxW <= maxGridThumbPx && pxH <= maxGridThumbPx) {
		var oldOwned string
		g.thumbMu.Lock()
		if prev, exists := g.thumbCache[srcPath]; exists && prev.owned {
			oldOwned = prev.thumbPath
		}
		evicted := g.evictOldestThumbLocked(srcPath)
		g.thumbSeq++
		g.thumbCache[srcPath] = thumbCacheEntry{
			modTime:   fi.ModTime(),
			size:      fi.Size(),
			thumbPath: srcPath,
			owned:     false,
			usedSeq:   g.thumbSeq,
		}
		g.thumbMu.Unlock()
		if oldOwned != "" {
			_ = os.Remove(oldOwned)
			evictPNGSizeCache(oldOwned)
		}
		if evicted != "" {
			_ = os.Remove(evicted)
			evictPNGSizeCache(evicted)
		}
		return srcPath
	}

	g.thumbMu.Lock()
	dir, dirErr := g.ensureThumbDirLocked()
	g.thumbSeq++
	seq := g.thumbSeq
	g.thumbMu.Unlock()
	if dirErr != nil {
		return srcPath
	}

	outPath := filepath.Join(dir, fmt.Sprintf("thumb-%d.png", seq))
	if err := writeDownsampledPNG(srcPath, outPath, maxGridThumbPx); err != nil {
		_ = os.Remove(outPath)
		return srcPath
	}

	var oldOwned string
	g.thumbMu.Lock()
	if prev, exists := g.thumbCache[srcPath]; exists && prev.owned && prev.thumbPath != outPath {
		oldOwned = prev.thumbPath
	}
	evicted := g.evictOldestThumbLocked(srcPath)
	g.thumbSeq++
	g.thumbCache[srcPath] = thumbCacheEntry{
		modTime:   fi.ModTime(),
		size:      fi.Size(),
		thumbPath: outPath,
		owned:     true,
		usedSeq:   g.thumbSeq,
	}
	g.thumbMu.Unlock()

	if oldOwned != "" {
		_ = os.Remove(oldOwned)
		evictPNGSizeCache(oldOwned)
	}
	if evicted != "" {
		_ = os.Remove(evicted)
		evictPNGSizeCache(evicted)
	}
	return outPath
}

func (g *galleryWindow) evictOldestThumbLocked(incomingKey string) string {
	if _, exists := g.thumbCache[incomingKey]; exists || len(g.thumbCache) < maxThumbCacheEntries {
		return ""
	}
	var oldestKey string
	var oldestSeq uint64
	first := true
	for k, v := range g.thumbCache {
		if first || v.usedSeq < oldestSeq {
			oldestKey = k
			oldestSeq = v.usedSeq
			first = false
		}
	}
	if oldestKey == "" {
		return ""
	}
	ent := g.thumbCache[oldestKey]
	delete(g.thumbCache, oldestKey)
	if ent.owned {
		return ent.thumbPath
	}
	return ""
}

// writeDownsampledPNG decodes srcPath and writes an aspect-preserving box-filtered
// PNG whose longest dimension is at most maxEdge pixels.
func writeDownsampledPNG(srcPath, dstPath string, maxEdge int) error {
	f, err := os.Open(srcPath)
	if err != nil {
		return err
	}
	src, err := png.Decode(f)
	_ = f.Close()
	if err != nil {
		return err
	}

	b := src.Bounds()
	srcW, srcH := b.Dx(), b.Dy()
	if srcW <= 0 || srcH <= 0 {
		return errors.New("empty png")
	}

	dstW, dstH := srcW, srcH
	if srcW >= srcH && srcW > maxEdge {
		dstW = maxEdge
		dstH = max(1, int(math.Round(float64(srcH)*float64(maxEdge)/float64(srcW))))
	} else if srcH > maxEdge {
		dstH = maxEdge
		dstW = max(1, int(math.Round(float64(srcW)*float64(maxEdge)/float64(srcH))))
	}

	dst := image.NewRGBA(image.Rect(0, 0, dstW, dstH))
	srcRGBA, isRGBA := src.(*image.RGBA)
	srcNRGBA, isNRGBA := src.(*image.NRGBA)
	for y := 0; y < dstH; y++ {
		sy0 := b.Min.Y + y*srcH/dstH
		sy1 := b.Min.Y + (y+1)*srcH/dstH
		if sy1 <= sy0 {
			sy1 = min(b.Max.Y, sy0+1)
		}
		dstRowOff := y * dst.Stride
		for x := 0; x < dstW; x++ {
			sx0 := b.Min.X + x*srcW/dstW
			sx1 := b.Min.X + (x+1)*srcW/dstW
			if sx1 <= sx0 {
				sx1 = min(b.Max.X, sx0+1)
			}
			var rSum, gSum, bSum, aSum, count uint64
			switch {
			case isRGBA:
				for sy := sy0; sy < sy1; sy++ {
					rowOff := (sy - b.Min.Y) * srcRGBA.Stride
					for sx := sx0; sx < sx1; sx++ {
						off := rowOff + (sx-b.Min.X)*4
						rSum += uint64(srcRGBA.Pix[off])
						gSum += uint64(srcRGBA.Pix[off+1])
						bSum += uint64(srcRGBA.Pix[off+2])
						aSum += uint64(srcRGBA.Pix[off+3])
						count++
					}
				}
			case isNRGBA:
				for sy := sy0; sy < sy1; sy++ {
					rowOff := (sy - b.Min.Y) * srcNRGBA.Stride
					for sx := sx0; sx < sx1; sx++ {
						off := rowOff + (sx-b.Min.X)*4
						rSum += uint64(srcNRGBA.Pix[off])
						gSum += uint64(srcNRGBA.Pix[off+1])
						bSum += uint64(srcNRGBA.Pix[off+2])
						aSum += uint64(srcNRGBA.Pix[off+3])
						count++
					}
				}
			default:
				for sy := sy0; sy < sy1; sy++ {
					for sx := sx0; sx < sx1; sx++ {
						r, g, bl, a := src.At(sx, sy).RGBA()
						rSum += uint64(r >> 8)
						gSum += uint64(g >> 8)
						bSum += uint64(bl >> 8)
						aSum += uint64(a >> 8)
						count++
					}
				}
			}
			if count > 0 {
				off := dstRowOff + x*4
				dst.Pix[off] = uint8(rSum / count)
				dst.Pix[off+1] = uint8(gSum / count)
				dst.Pix[off+2] = uint8(bSum / count)
				dst.Pix[off+3] = uint8(aSum / count)
			}
		}
	}

	out, err := os.Create(dstPath)
	if err != nil {
		return err
	}
	enc := png.Encoder{CompressionLevel: png.BestSpeed}
	if err := enc.Encode(out, dst); err != nil {
		_ = out.Close()
		_ = os.Remove(dstPath)
		return err
	}
	return out.Close()
}

// scaledImageViewWithRect loads pngPath via ui.ImageFromFile and aspect-fits it
// crisply within maxW x maxH points, returning both the view and the displayed
// image rect [x, y, w, h] inside the maxW x maxH box.
func scaledImageViewWithRect(pngPath string, maxW, maxH float64, dark bool) (ui.View, [4]float64) {
	fullRect := [4]float64{0, 0, maxW, maxH}
	placeholderBg := ui.ColorGray.Opacity(0.10)
	if dark {
		placeholderBg = ui.ColorWhite.Opacity(0.05)
	}
	if pngPath == "" {
		return ui.VStack(
			ui.ImageSystem("photo").Font(ui.FontTitle2).ForegroundStyleNamed("secondary"),
			ui.Text("No preview image").Font(ui.FontCaption).ForegroundStyleNamed("secondary"),
		).Spacing(6).FrameSize(maxW, maxH).BackgroundRoundedRect(placeholderBg, 8), fullRect
	}

	ptW, ptH, ok := pngPointSize(pngPath)
	if !ok || ptW <= 0 || ptH <= 0 {
		return ui.VStack(
			ui.ImageSystem("exclamationmark.triangle").Font(ui.FontTitle2).ForegroundStyle(ui.ColorOrange),
			ui.Text("Image unavailable").Font(ui.FontCaption).ForegroundStyleNamed("secondary"),
		).Spacing(6).FrameSize(maxW, maxH).BackgroundRoundedRect(placeholderBg, 8), fullRect
	}

	scale := math.Min(maxW/ptW, maxH/ptH)
	if scale <= 0 {
		scale = 1.0
	}
	dispW := ptW * scale
	dispH := ptH * scale
	imgX := (maxW - dispW) / 2
	imgY := (maxH - dispH) / 2
	imgRect := [4]float64{imgX, imgY, dispW, dispH}

	v := ui.ImageFromFile(pngPath).
		ScaleEffect(scale).
		FrameSize(maxW, maxH).
		BackgroundRoundedRect(placeholderBg, 8).
		Clipped()
	return v, imgRect
}

func (g *galleryWindow) view() ui.View {
	_ = g.revision.Get()
	dark := g.darkMode.Get()
	liveOn := g.liveMode.Get()
	filterMode := g.filter.Get()
	agentFilterVal := g.agentFilter.Get()
	focusedID := g.focusedTile.Get()
	annotateOn := g.annotateMode.Get()
	sidebarOn := g.showSidebar.Get()
	rect := g.selRect.Get()
	statusText := g.status.Get()

	allTiles := g.Tiles()
	total, passing, issues := g.tileCounts(allTiles)
	visibleTiles := g.filterTilesByAgent(g.filterTiles(allTiles, filterMode), agentFilterVal)
	activeCursors := g.ActiveCursors("", time.Now().UTC())
	annotations := g.annotations.List()
	cursorsByTile := make(map[string][]GhostCursor, len(activeCursors))
	for _, c := range activeCursors {
		cursorsByTile[c.TileID] = append(cursorsByTile[c.TileID], c)
	}

	bg := ui.ColorRGB(0.95, 0.95, 0.97)
	cardBg := ui.ColorWhite
	cardBorder := ui.ColorGray.Opacity(0.20)
	scheme := ui.ColorSchemeLight
	schemeIcon := "sun.max.fill"
	if dark {
		bg = ui.ColorRGB(0.09, 0.09, 0.11)
		cardBg = ui.ColorRGB(0.14, 0.14, 0.17)
		cardBorder = ui.ColorWhite.Opacity(0.10)
		scheme = ui.ColorSchemeDark
		schemeIcon = "moon.fill"
	}

	summaryText := "Waiting for agent tiles…"
	if total > 0 {
		summaryText = fmt.Sprintf("%d active tiles · %d pass · %d err", total, passing, issues)
	}

	filterPill := func(label, key string) ui.View {
		active := filterMode == key
		pillBg := ui.ColorGray.Opacity(0.14)
		if active {
			pillBg = ui.ColorBlue.Opacity(0.24)
		}
		return ui.ButtonView(
			ui.Text(label).
				Font(ui.FontCaption).
				FontWeight(ui.WeightMedium).
				PaddingEdges(ui.EdgeHorizontal, 10).
				PaddingEdges(ui.EdgeVertical, 4).
				BackgroundRoundedRect(pillBg, 8),
			func() { g.filter.Set(key) },
		).ButtonStyle(ui.ButtonStylePlain)
	}

	annotateBg := ui.ColorGray.Opacity(0.14)
	annotateFg := ui.ColorGray
	if annotateOn {
		annotateBg = ui.ColorBlue.Opacity(0.24)
		annotateFg = ui.ColorBlue
	}
	annotateToggle := ui.ButtonView(
		ui.HStack(
			ui.ImageSystem("pencil.and.outline").Font(ui.FontCaption).ForegroundStyle(annotateFg),
			ui.Text("Annotate").Font(ui.FontCaption).FontWeight(ui.WeightMedium),
		).Spacing(5).
			PaddingEdges(ui.EdgeHorizontal, 9).
			PaddingEdges(ui.EdgeVertical, 4).
			BackgroundRoundedRect(annotateBg, 8),
		func() {
			animateWindowState(ui.EaseInOutAnimation(0.15), func() {
				ui.ToggleState(g.annotateMode)
			})
		},
	).ButtonStyle(ui.ButtonStylePlain).Help("Toggle click/drag annotation mode")

	toolbarItems := []ui.Viewable{
		ui.ImageSystem("square.grid.2x2.fill").ForegroundStyle(ui.ColorBlue),
		ui.Text("swiftpreview gallery").Font(ui.FontHeadline),
		ui.Text(summaryText).Font(ui.FontCaption).ForegroundStyleNamed("secondary").LineLimit(1),
	}
	if len(activeCursors) > 0 {
		agentsLabel := fmt.Sprintf("%d agents active", len(activeCursors))
		if len(activeCursors) == 1 {
			agentsLabel = "1 agent active"
		}
		toolbarItems = append(toolbarItems,
			ui.HStack(
				ui.Circle().ForegroundStyle(ui.ColorGreen).FrameSize(6, 6),
				ui.Text(agentsLabel).Font(ui.FontCaption).FontWeight(ui.WeightMedium).LineLimit(1),
			).Spacing(5).
				PaddingEdges(ui.EdgeHorizontal, 8).
				PaddingEdges(ui.EdgeVertical, 3).
				BackgroundRoundedRect(ui.ColorGreen.Opacity(0.16), 8),
		)
	}
	toolbarItems = append(toolbarItems, ui.Spacer())
	if statusText != "" {
		toolbarItems = append(toolbarItems,
			ui.Text(statusText).Font(ui.FontCaption).ForegroundStyle(ui.ColorGreen).LineLimit(1),
		)
	}
	sidebarBg := ui.ColorGray.Opacity(0.14)
	sidebarFg := ui.ColorGray
	if sidebarOn {
		sidebarBg = ui.ColorBlue.Opacity(0.24)
		sidebarFg = ui.ColorBlue
	}
	sidebarToggle := ui.ButtonView(
		ui.HStack(
			ui.ImageSystem("sidebar.right").Font(ui.FontCaption).ForegroundStyle(sidebarFg),
			ui.Text("Agents").Font(ui.FontCaption).FontWeight(ui.WeightMedium),
		).Spacing(5).
			PaddingEdges(ui.EdgeHorizontal, 9).
			PaddingEdges(ui.EdgeVertical, 4).
			BackgroundRoundedRect(sidebarBg, 8),
		func() {
			ui.ToggleState(g.showSidebar)
		},
	).ButtonStyle(ui.ButtonStylePlain).Help("Toggle Active Agents & Annotations sidebar")

	liveBg := ui.ColorGray.Opacity(0.14)
	liveFg := ui.ColorGray
	liveIcon := "photo"
	liveLabel := "Snapshot"
	if liveOn {
		liveBg = ui.ColorGreen.Opacity(0.20)
		liveFg = ui.ColorGreen
		liveIcon = "bolt.fill"
		liveLabel = "Live"
	}
	liveToggle := ui.ButtonView(
		ui.HStack(
			ui.ImageSystem(liveIcon).Font(ui.FontCaption).ForegroundStyle(liveFg),
			ui.Text(liveLabel).Font(ui.FontCaption).FontWeight(ui.WeightMedium),
		).Spacing(5).
			PaddingEdges(ui.EdgeHorizontal, 9).
			PaddingEdges(ui.EdgeVertical, 4).
			BackgroundRoundedRect(liveBg, 8),
		func() {
			ui.ToggleState(g.liveMode)
		},
	).ButtonStyle(ui.ButtonStylePlain).Help("Toggle Live SwiftUI rendering vs PNG snapshots")

	filterPills := []ui.Viewable{
		filterPill("All", "all"),
		filterPill("Passing", "passing"),
		filterPill("Issues", "issues"),
		filterPill("Changed", "changed"),
	}
	if agentFilterVal != "" {
		filterPills = append(filterPills,
			ui.ButtonView(
				ui.Text("Agent: "+agentFilterVal+" ×").
					Font(ui.FontCaption).
					FontWeight(ui.WeightMedium).
					ForegroundStyle(ui.ColorBlue).
					PaddingEdges(ui.EdgeHorizontal, 8).
					PaddingEdges(ui.EdgeVertical, 4).
					BackgroundRoundedRect(ui.ColorBlue.Opacity(0.18), 8),
				func() { g.agentFilter.Set("") },
			).ButtonStyle(ui.ButtonStylePlain).Help("Clear agent filter"),
		)
	}

	toolbarItems = append(toolbarItems,
		ui.HStack(filterPills...).Spacing(4),
		liveToggle,
		annotateToggle,
		sidebarToggle,
		ui.ButtonView(ui.ImageSystem(schemeIcon), func() {
			nextDark := !g.darkModeSnapshot()
			g.setDarkMode(nextDark)
			applyAppAppearance(nextDark)
		}).ButtonStyle(ui.ButtonStyleBorderless).Help("Toggle Light / Dark appearance"),
	)

	toolbar := ui.HStack(toolbarItems...).
		Spacing(10).
		PaddingEdges(ui.EdgeHorizontal, 16).
		PaddingEdges(ui.EdgeVertical, 10).
		Erased()

	var body ui.View
	if focusedID != "" {
		if tile, ok := g.Tile(focusedID); ok {
			body = g.focusedTileView(tile, dark, liveOn, annotateOn, rect, cursorsByTile[tile.TileID])
		}
	}
	if focusedID == "" {
		body = g.gridView(visibleTiles, dark, liveOn, cardBg, cardBorder, cursorsByTile)
	}
	// Type-erase each region so a change inside one (a new tile, a status
	// message, a cursor) does not change the root view's type. A root type
	// change rebuilds every ScrollView and resets its scroll offset.
	body = body.Erased()

	var content ui.View = body
	if sidebarOn {
		sidebar := g.agentsSidebarView(allTiles, activeCursors, annotations, dark, cardBg, cardBorder).Erased()
		content = ui.HStack(
			body.FillSize(),
			ui.Divider(),
			sidebar,
		).Spacing(0).FillSize()
	}

	return ui.VStack(
		toolbar,
		ui.Divider(),
		content,
	).Spacing(0).FillSize().BackgroundColor(bg).ColorScheme(scheme)
}

func (g *galleryWindow) gridView(tiles []GalleryTile, dark, liveOn bool, cardBg, cardBorder ui.Color, cursorsByTile map[string][]GhostCursor) ui.View {
	if len(tiles) == 0 {
		return ui.VStack(
			ui.Spacer(),
			ui.ImageSystem("square.grid.2x2").Font(ui.FontLargeTitle).ForegroundStyleNamed("secondary"),
			ui.Text("No agent tiles yet").Font(ui.FontHeadline),
			ui.Text("Push live previews with swiftpreview ctl tile_upsert or MCP tile_upsert.").
				Font(ui.FontCaption).
				ForegroundStyleNamed("secondary"),
			ui.Spacer(),
		).Spacing(8).FillSize()
	}

	return ui.GeometryReader(func(geo ui.GeometryProxy) ui.Viewable {
		availW := math.Max(360, geo.Size().Width-32)
		cols := int(availW / 380)
		if cols < 1 {
			cols = 1
		}
		if cols > 3 {
			cols = 3
		}
		if len(tiles) < cols {
			cols = len(tiles)
		}
		spacing := 14.0
		cardW := (availW - float64(cols-1)*spacing) / float64(cols)
		thumbW := math.Max(260, cardW-24)
		thumbH := math.Max(190, math.Min(280, thumbW*0.64))

		cards := make([]ui.Viewable, 0, len(tiles))
		for _, tile := range tiles {
			t := tile
			cards = append(cards, g.tileCardView(t, dark, liveOn, cardBg, cardBorder, cursorsByTile[t.TileID], thumbW, thumbH))
		}

		rows := make([]ui.Viewable, 0, (len(cards)+cols-1)/cols)
		for start := 0; start < len(cards); start += cols {
			end := min(start+cols, len(cards))
			rows = append(rows, ui.HStack(cards[start:end]...).Spacing(spacing))
		}
		// Use a non-lazy VStack keyed by structural grid shape inside
		// AnyView so ScrollView preserves scroll offset while avoiding
		// SwiftUI's LazyVStack(TupleView) ContiguousArray layout-cache
		// crash when tiles are added or reflowed.
		gridKey := fmt.Sprintf("grid-%d-%d", len(cards), cols)
		return ui.ScrollView(
			ui.VStack(rows...).Spacing(spacing).Padding(16).ID(gridKey).Erased(),
		).Axes(ui.AxisVertical).FillSize()
	}).FillSize()
}

func (g *galleryWindow) tileCardView(t GalleryTile, dark, liveOn bool, cardBg, cardBorder ui.Color, cursors []GhostCursor, thumbW, thumbH float64) ui.View {
	statusIcon := "circle.fill"
	statusColor := ui.ColorGray.Opacity(0.65)
	if t.hasError() {
		statusIcon = "xmark.circle.fill"
		statusColor = ui.ColorRed
	} else if t.hasWarning() {
		statusIcon = "exclamationmark.triangle.fill"
		statusColor = ui.ColorOrange
	} else if t.hasPassingAssertions() {
		statusIcon = "checkmark.circle.fill"
		statusColor = ui.ColorGreen
	}

	agentLabel := strings.TrimSpace(t.AgentID)
	if agentLabel == "" {
		agentLabel = t.TileID
	}

	// Grid cards always show the PNG snapshot. Only the focused inspector
	// mounts a live preview: with many TimelineView-driven previews mounted
	// at once the main thread stalled in CA::Transaction::push, and every
	// mounted dylib is one more chance to crash the gallery.
	isLive := liveOn && strings.TrimSpace(t.DylibPath) != ""

	headerItems := []ui.Viewable{
		ui.Text(agentLabel).
			Font(ui.FontCaption2).
			FontWeight(ui.WeightSemibold).
			ForegroundStyle(ui.ColorBlue).
			PaddingEdges(ui.EdgeHorizontal, 7).
			PaddingEdges(ui.EdgeVertical, 2).
			BackgroundRoundedRect(ui.ColorBlue.Opacity(0.14), 6).
			LineLimit(1),
		ui.Text(t.displayTitle()).
			Font(ui.FontSubheadline).
			FontWeight(ui.WeightSemibold).
			LineLimit(1),
		ui.Spacer(),
	}
	if g.isTileChanged(t.TileID) {
		headerItems = append(headerItems,
			ui.Text("CHANGED").
				Font(ui.FontCaption2).
				FontWeight(ui.WeightBold).
				ForegroundStyle(ui.ColorOrange).
				PaddingEdges(ui.EdgeHorizontal, 6).
				PaddingEdges(ui.EdgeVertical, 1).
				BackgroundRoundedRect(ui.ColorOrange.Opacity(0.16), 5).
				Help("Tile updated since last inspected"),
		)
	}
	if isLive {
		headerItems = append(headerItems,
			ui.Text("LIVE").
				Font(ui.FontCaption2).
				FontWeight(ui.WeightBold).
				ForegroundStyle(ui.ColorGreen).
				PaddingEdges(ui.EdgeHorizontal, 6).
				PaddingEdges(ui.EdgeVertical, 1).
				BackgroundRoundedRect(ui.ColorGreen.Opacity(0.16), 5).
				Help("Open this tile to interact with the live preview"),
		)
	}
	headerItems = append(headerItems,
		ui.ImageSystem(statusIcon).Font(ui.FontSubheadline).ForegroundStyle(statusColor),
	)
	header := ui.HStack(headerItems...).Spacing(6)

	var thumb ui.View
	var imgRect [4]float64
	thumbPath := g.thumbnailPath(t.PNGPath)
	thumb, imgRect = scaledImageViewWithRect(thumbPath, thumbW, thumbH, dark)
	if len(cursors) > 0 {
		thumb = thumb.OverlayAligned(buildGhostCursorsOverlay(cursors, thumbW, thumbH, imgRect), ui.AlignTopLeading)
	}

	var footerItems []ui.Viewable
	if t.CompileMS > 0 || t.RenderMS > 0 {
		timing := fmt.Sprintf("%dms compile · %dms render", t.CompileMS, t.RenderMS)
		footerItems = append(footerItems,
			ui.Text(timing).Font(ui.FontCaption2).ForegroundStyleNamed("secondary").LineLimit(1),
		)
	}
	footerItems = append(footerItems, ui.Spacer())
	if t.AssertionsPassed > 0 || t.AssertionsFailed > 0 {
		assertColor := ui.ColorGreen
		if t.AssertionsFailed > 0 {
			assertColor = ui.ColorRed
		}
		footerItems = append(footerItems,
			ui.Text(fmt.Sprintf("%d✓ %d✗", t.AssertionsPassed, t.AssertionsFailed)).
				Font(ui.FontCaption2).
				FontWeight(ui.WeightMedium).
				ForegroundStyle(assertColor).
				PaddingEdges(ui.EdgeHorizontal, 6).
				PaddingEdges(ui.EdgeVertical, 2).
				BackgroundRoundedRect(assertColor.Opacity(0.14), 5),
		)
	}
	if len(t.LintWarnings) > 0 {
		footerItems = append(footerItems,
			ui.Text(fmt.Sprintf("%d warn", len(t.LintWarnings))).
				Font(ui.FontCaption2).
				FontWeight(ui.WeightMedium).
				ForegroundStyle(ui.ColorOrange).
				PaddingEdges(ui.EdgeHorizontal, 6).
				PaddingEdges(ui.EdgeVertical, 2).
				BackgroundRoundedRect(ui.ColorOrange.Opacity(0.14), 5),
		)
	}

	cardRows := []ui.Viewable{
		header,
		thumb,
		ui.HStack(footerItems...).Spacing(6),
	}
	if t.ErrorSummary != "" {
		cardRows = append(cardRows,
			ui.Text(t.ErrorSummary).
				Font(ui.FontCaption2).
				ForegroundStyle(ui.ColorRed).
				LineLimit(2),
		)
	}

	card := ui.VStack(cardRows...).
		Alignment(ui.HorizontalLeading).
		Spacing(10).
		Padding(12).
		FillWidth().
		BackgroundRoundedRect(cardBg, 12).
		Overlay(ui.RoundedRectangle(12).Stroke(cardBorder, 1).AllowsHitTesting(false))

	// Opening a tile never starts annotating; Annotate is an explicit toggle.
	return ui.ButtonView(card, func() {
		g.setFocusedTile(t.TileID)
		g.selRect.Set([4]float64{})
	}).ButtonStyle(ui.ButtonStylePlain)
}

func (g *galleryWindow) focusedTileView(t GalleryTile, dark, liveOn, annotateOn bool, rect [4]float64, cursors []GhostCursor) ui.View {
	agentLabel := strings.TrimSpace(t.AgentID)
	if agentLabel == "" {
		agentLabel = t.TileID
	}
	var liveEntry *preview.Entry
	isLive := false
	if liveOn {
		liveEntry, isLive = g.loadLiveEntry(t)
	}

	subHeaderItems := []ui.Viewable{
		ui.ButtonView(
			ui.HStack(
				ui.ImageSystem("chevron.left").Font(ui.FontCaption),
				ui.Text("Back to Gallery").Font(ui.FontCaption).FontWeight(ui.WeightMedium),
			).Spacing(4),
			func() {
				g.setFocusedTile("")
				g.selRect.Set([4]float64{})
			},
		).ButtonStyle(ui.ButtonStyleBordered),
		ui.Text(agentLabel).
			Font(ui.FontCaption).
			FontWeight(ui.WeightSemibold).
			ForegroundStyle(ui.ColorBlue).
			PaddingEdges(ui.EdgeHorizontal, 8).
			PaddingEdges(ui.EdgeVertical, 3).
			BackgroundRoundedRect(ui.ColorBlue.Opacity(0.14), 6),
		ui.Text(t.displayTitle()).Font(ui.FontHeadline).LineLimit(1),
		ui.Text(t.File).Font(ui.FontCaption).ForegroundStyleNamed("secondary").LineLimit(1),
	}
	if isLive {
		subHeaderItems = append(subHeaderItems,
			ui.Text("LIVE SWIFTUI").
				Font(ui.FontCaption2).
				FontWeight(ui.WeightBold).
				ForegroundStyle(ui.ColorGreen).
				PaddingEdges(ui.EdgeHorizontal, 7).
				PaddingEdges(ui.EdgeVertical, 2).
				BackgroundRoundedRect(ui.ColorGreen.Opacity(0.16), 5),
		)
	}
	subHeaderItems = append(subHeaderItems, ui.Spacer())
	if t.CompileMS > 0 || t.RenderMS > 0 {
		subHeaderItems = append(subHeaderItems,
			ui.Text(fmt.Sprintf("%dms compile · %dms render", t.CompileMS, t.RenderMS)).
				Font(ui.FontCaption).
				ForegroundStyleNamed("secondary"),
		)
	}
	subHeader := ui.HStack(subHeaderItems...).Spacing(10).PaddingEdges(ui.EdgeHorizontal, 16).PaddingEdges(ui.EdgeVertical, 8)

	stage := ui.GeometryReader(func(geo ui.GeometryProxy) ui.Viewable {
		sz := geo.Size()
		imgW := math.Max(200, sz.Width-48)
		imgH := math.Max(180, sz.Height-96)
		var contentView ui.View
		var imgRect [4]float64
		if isLive {
			imgRect = [4]float64{0, 0, imgW, imgH}
			contentView = ui.VStack(
				ui.Spacer(),
				liveEntry.View(),
				ui.Spacer(),
			).FrameSize(imgW, imgH)
		} else {
			contentView, imgRect = scaledImageViewWithRect(t.PNGPath, imgW, imgH, dark)
		}
		g.mu.Lock()
		g.lastImgRect = imgRect
		g.mu.Unlock()
		if len(cursors) > 0 {
			contentView = contentView.OverlayAligned(buildGhostCursorsOverlay(cursors, imgW, imgH, imgRect), ui.AlignTopLeading)
		}
		overlay := annotation.Overlay(annotateOn, rect, func(r [4]float64) {
			g.selRect.Set(r)
		})
		contentView = contentView.OverlayAligned(overlay, ui.AlignTopLeading)
		return ui.VStack(
			ui.Spacer(),
			contentView,
			ui.Spacer(),
		).FillSize()
	}).FillSize()

	bar := annotation.Bar(annotateOn, dark, rect, g.annotateNote, g.submitAnnotation, g.clearSelection)
	stage = stage.OverlayAligned(bar, ui.AlignBottom)

	return ui.VStack(
		subHeader,
		ui.Divider(),
		stage,
	).Spacing(0).FillSize()
}

type agentSidebarEntry struct {
	AgentID     string
	ColorHex    string
	Active      bool
	Action      string
	Label       string
	TileID      string
	TileCount   int
	LastUpdated time.Time
}

func formatRelativeAge(t time.Time, now time.Time) string {
	if t.IsZero() {
		return ""
	}
	d := now.Sub(t)
	if d < 0 {
		d = 0
	}
	if d < 2*time.Second {
		return "just now"
	}
	if d < time.Minute {
		return fmt.Sprintf("%ds ago", int(d.Seconds()))
	}
	if d < time.Hour {
		return fmt.Sprintf("%dm ago", int(d.Minutes()))
	}
	return fmt.Sprintf("%dh ago", int(d.Hours()))
}

func (g *galleryWindow) agentsSidebarView(
	allTiles []GalleryTile,
	activeCursors []GhostCursor,
	annotations []HumanAnnotation,
	dark bool,
	cardBg, cardBorder ui.Color,
) ui.View {
	now := time.Now().UTC()

	byAgent := make(map[string]*agentSidebarEntry)
	tileByID := make(map[string]GalleryTile, len(allTiles))
	for _, t := range allTiles {
		tileByID[t.TileID] = t
		aid := strings.TrimSpace(t.AgentID)
		if aid == "" {
			continue
		}
		ent, ok := byAgent[aid]
		if !ok {
			ent = &agentSidebarEntry{
				AgentID:  aid,
				ColorHex: ghostCursorColor(aid),
				TileID:   t.TileID,
			}
			byAgent[aid] = ent
		}
		ent.TileCount++
		if t.UpdatedAt.After(ent.LastUpdated) {
			ent.LastUpdated = t.UpdatedAt
			ent.TileID = t.TileID
		}
	}
	for _, c := range activeCursors {
		ent, ok := byAgent[c.AgentID]
		if !ok {
			ent = &agentSidebarEntry{
				AgentID:  c.AgentID,
				ColorHex: c.ColorHex,
			}
			byAgent[c.AgentID] = ent
		}
		ent.Active = true
		if c.ColorHex != "" {
			ent.ColorHex = c.ColorHex
		}
		ent.Action = c.Action
		ent.Label = c.Label
		if c.TileID != "" {
			ent.TileID = c.TileID
		}
		if c.UpdatedAt.After(ent.LastUpdated) {
			ent.LastUpdated = c.UpdatedAt
		}
	}

	agents := make([]agentSidebarEntry, 0, len(byAgent))
	for _, ent := range byAgent {
		agents = append(agents, *ent)
	}
	sort.Slice(agents, func(i, j int) bool {
		if agents[i].Active != agents[j].Active {
			return agents[i].Active
		}
		if !agents[i].LastUpdated.Equal(agents[j].LastUpdated) {
			return agents[i].LastUpdated.After(agents[j].LastUpdated)
		}
		return agents[i].AgentID < agents[j].AgentID
	})

	sidebarBg := ui.ColorRGB(0.97, 0.97, 0.98)
	if dark {
		sidebarBg = ui.ColorRGB(0.11, 0.11, 0.14)
	}

	sections := []ui.Viewable{
		ui.HStack(
			ui.ImageSystem("person.2.fill").Font(ui.FontCaption).ForegroundStyle(ui.ColorBlue),
			ui.Text("ACTIVE AGENTS").Font(ui.FontCaption2).FontWeight(ui.WeightSemibold).ForegroundStyleNamed("secondary"),
			ui.Spacer(),
			ui.Text(fmt.Sprintf("%d", len(agents))).Font(ui.FontCaption2).ForegroundStyleNamed("secondary"),
		).Spacing(6),
	}

	if len(agents) == 0 {
		sections = append(sections,
			ui.Text("No agents connected yet.\nPush tiles or cursors with swiftpreview ctl.").
				Font(ui.FontCaption2).
				ForegroundStyleNamed("secondary"),
		)
	} else {
		for _, a := range agents {
			agent := a
			accent := parseHexColor(agent.ColorHex)
			dotColor := ui.ColorGray.Opacity(0.55)
			statusBadge := "idle"
			if agent.Active {
				dotColor = accent
				if agent.Action != "" {
					statusBadge = agent.Action
				} else {
					statusBadge = "working"
				}
			}
			age := formatRelativeAge(agent.LastUpdated, now)

			metaParts := []string{}
			if agent.TileID != "" {
				if tile, ok := tileByID[agent.TileID]; ok {
					metaParts = append(metaParts, tile.displayTitle())
				} else {
					metaParts = append(metaParts, agent.TileID)
				}
			}
			if agent.TileCount > 0 {
				if agent.TileCount == 1 {
					metaParts = append(metaParts, "1 tile")
				} else {
					metaParts = append(metaParts, fmt.Sprintf("%d tiles", agent.TileCount))
				}
			}
			if age != "" {
				metaParts = append(metaParts, age)
			}

			rowItems := []ui.Viewable{
				ui.HStack(
					ui.Circle().ForegroundStyle(dotColor).FrameSize(8, 8),
					ui.Text(agent.AgentID).Font(ui.FontCaption).FontWeight(ui.WeightSemibold).LineLimit(1),
					ui.Spacer(),
					ui.Text(statusBadge).
						Font(ui.FontCaption2).
						FontWeight(ui.WeightMedium).
						ForegroundStyle(dotColor).
						PaddingEdges(ui.EdgeHorizontal, 6).
						PaddingEdges(ui.EdgeVertical, 2).
						BackgroundRoundedRect(dotColor.Opacity(0.15), 5).
						LineLimit(1),
				).Spacing(6),
			}
			if agent.Label != "" {
				rowItems = append(rowItems,
					ui.Text(agent.Label).Font(ui.FontCaption2).LineLimit(2),
				)
			}
			if len(metaParts) > 0 {
				rowItems = append(rowItems,
					ui.Text(strings.Join(metaParts, " · ")).
						Font(ui.FontCaption2).
						ForegroundStyleNamed("secondary").
						LineLimit(1),
				)
			}

			row := ui.VStack(rowItems...).
				Alignment(ui.HorizontalLeading).
				Spacing(4).
				Padding(9).
				FillWidth().
				BackgroundRoundedRect(cardBg, 9).
				Overlay(ui.RoundedRectangle(9).Stroke(cardBorder, 1).AllowsHitTesting(false))

			if agent.TileID != "" {
				targetTile := agent.TileID
				targetAgent := agent.AgentID
				row = ui.ButtonView(row, func() {
					if g.agentFilter.Peek() == targetAgent {
						g.agentFilter.Set("")
					} else {
						g.agentFilter.Set(targetAgent)
					}
					g.setFocusedTile(targetTile)
					g.selRect.Set([4]float64{})
				}).ButtonStyle(ui.ButtonStylePlain)
			}
			sections = append(sections, row)
		}
	}

	sections = append(sections,
		ui.Divider(),
		ui.HStack(
			ui.ImageSystem("bubble.left.and.text.bubble.right.fill").Font(ui.FontCaption).ForegroundStyle(ui.ColorOrange),
			ui.Text("ANNOTATIONS").Font(ui.FontCaption2).FontWeight(ui.WeightSemibold).ForegroundStyleNamed("secondary"),
			ui.Spacer(),
			ui.Text(fmt.Sprintf("%d", len(annotations))).Font(ui.FontCaption2).ForegroundStyleNamed("secondary"),
		).Spacing(6),
	)

	if len(annotations) == 0 {
		sections = append(sections,
			ui.Text("Select a tile and drag a marquee to send feedback to agents.").
				Font(ui.FontCaption2).
				ForegroundStyleNamed("secondary"),
		)
	} else {
		// Show newest annotations first.
		for i := len(annotations) - 1; i >= 0; i-- {
			ann := annotations[i]
			statusLabel := "Pending"
			statusCol := ui.ColorOrange
			if tile, ok := tileByID[ann.TileID]; ok && tile.UpdatedAt.After(ann.CreatedAt) {
				statusLabel = "Updated"
				statusCol = ui.ColorGreen
			}
			noteText := strings.TrimSpace(ann.Note)
			if noteText == "" {
				noteText = "(region selected)"
			}
			annCard := ui.VStack(
				ui.HStack(
					ui.Text(ann.PreviewName).Font(ui.FontCaption2).FontWeight(ui.WeightSemibold).LineLimit(1),
					ui.Spacer(),
					ui.Text(statusLabel).
						Font(ui.FontCaption2).
						FontWeight(ui.WeightMedium).
						ForegroundStyle(statusCol).
						PaddingEdges(ui.EdgeHorizontal, 6).
						PaddingEdges(ui.EdgeVertical, 1).
						BackgroundRoundedRect(statusCol.Opacity(0.15), 5),
				).Spacing(4),
				ui.Text(noteText).Font(ui.FontCaption).LineLimit(3),
				ui.Text(formatRelativeAge(ann.CreatedAt, now)).
					Font(ui.FontCaption2).
					ForegroundStyleNamed("secondary"),
			).Alignment(ui.HorizontalLeading).
				Spacing(4).
				Padding(9).
				FillWidth().
				BackgroundRoundedRect(cardBg, 9).
				Overlay(ui.RoundedRectangle(9).Stroke(cardBorder, 1).AllowsHitTesting(false))

			if ann.TileID != "" {
				targetTile := ann.TileID
				annCard = ui.ButtonView(annCard, func() {
					g.setFocusedTile(targetTile)
					g.annotateMode.Set(true)
				}).ButtonStyle(ui.ButtonStylePlain)
			}
			sections = append(sections, annCard)
		}
	}

	return ui.ScrollView(
		ui.VStack(sections...).
			Alignment(ui.HorizontalLeading).
			Spacing(10).
			Padding(12).
			FillWidth(),
	).Axes(ui.AxisVertical).
		FrameWidth(270).
		BackgroundColor(sidebarBg)
}

func formatGalleryStartupLog(socketPath, name, stateDir string, cursorTTL time.Duration, ctlLog bool) string {
	nameDesc := name
	if strings.TrimSpace(nameDesc) == "" {
		nameDesc = "default (-name off)"
	}
	stateDesc := stateDir
	if strings.TrimSpace(stateDesc) == "" {
		stateDesc = "off (-state)"
	}
	ctlLogDesc := "off"
	if ctlLog {
		ctlLogDesc = "on"
	}
	return fmt.Sprintf("swiftpreview gallery: listening on %s (name=%s, state=%s, cursor-ttl=%s, ctl-log=%s)",
		socketPath, nameDesc, stateDesc, cursorTTL, ctlLogDesc)
}

// runGallery launches the native macOS multi-agent swarm gallery window and
// starts the ctl Unix socket server so agents can stream live tile updates.
func runGallery(args []string) error {
	fs := flag.NewFlagSet("gallery", flag.ContinueOnError)
	schemeName := fs.String("scheme", "dark", "initial color scheme: dark or light")
	ctlSocket := fs.String("ctl-socket", "", "Unix socket path for swiftpreview ctl IPC")
	name := fs.String("name", "", "named gallery (socket $TMPDIR/swiftpreview-gallery-<name>.sock)")
	stateDir := fs.String("state", "", "directory to persist gallery tiles and annotations across restarts")
	listOnly := fs.Bool("list", false, "list running gallery sockets and exit")
	ensure := fs.Bool("ensure", false, "exit 0 immediately if the target gallery socket is already responding")
	cursorTTL := fs.Duration("cursor-ttl", defaultCursorTTL, "ghost cursor expiry duration")
	ctlLog := fs.Bool("ctl-log", false, "log ctl requests to stderr (also enabled by SWIFTPREVIEW_CTL_LOG=1)")
	title := fs.String("title", "swiftpreview gallery", "gallery window title")
	width := fs.Float64("width", 1160, "initial window width in points")
	height := fs.Float64("height", 760, "initial window height in points")
	if err := fs.Parse(args); err != nil {
		return err
	}

	if *listOnly {
		live := listGallerySockets()
		if len(live) == 0 {
			fmt.Fprintln(stdout, "no running swiftpreview galleries")
			return nil
		}
		for _, g := range live {
			fmt.Fprintf(stdout, "%s\tpid=%d\t%s\n", g.Name, g.PID, g.Path)
		}
		return nil
	}

	explicitTitle := false
	fs.Visit(func(f *flag.Flag) {
		if f.Name == "title" {
			explicitTitle = true
		}
	})

	sockPath := strings.TrimSpace(*ctlSocket)
	galleryName := strings.TrimSpace(*name)
	if sockPath == "" && galleryName != "" {
		sockPath = gallerySocketForName(galleryName)
		if !explicitTitle {
			*title = "swiftpreview gallery · " + galleryName
		}
	}

	if *ensure {
		probePath := sockPath
		if probePath == "" {
			probePath = latestGallerySocketPath()
		}
		if resp, err := ctlPing(probePath, 300*time.Millisecond); err == nil && resp.OK {
			log.Printf("swiftpreview gallery: already running on %s (pid=%d)", probePath, resp.PID)
			return nil
		}
	}

	dark := strings.ToLower(strings.TrimSpace(*schemeName)) != "light"
	updateLatest := strings.TrimSpace(*ctlSocket) == ""
	var runErr error
	ui.Main(func() {
		preventAppNap("swiftpreview gallery serves ctl requests")
		applyAppAppearance(dark)
		annotationsPath := ""
		if strings.TrimSpace(*stateDir) != "" {
			annotationsPath = filepath.Join(strings.TrimSpace(*stateDir), "annotations.json")
		}
		win := newGalleryWindow(dark, annotationsPath)
		if *cursorTTL > 0 {
			win.cursorTTL = *cursorTTL
		}
		if strings.TrimSpace(*stateDir) != "" {
			if err := win.SetStateDir(*stateDir); err != nil {
				log.Printf("swiftpreview gallery: load state: %v", err)
			}
		}
		win.enableAsyncRefresh()
		defer win.Close()
		var ctlSrv *ctlServer
		if s, err := startCtlServer(sockPath, updateLatest, win); err != nil {
			log.Printf("swiftpreview gallery ctl server: %v", err)
		} else {
			if *ctlLog {
				s.SetLogger(log.Printf)
			}
			ctlSrv = s
			defer ctlSrv.Close()
			log.Print(formatGalleryStartupLog(s.socketPath, galleryName, *stateDir, win.effectiveCursorTTL(), *ctlLog || ctlLogEnabled()))
		}

		sigCh := make(chan os.Signal, 2)
		signal.Notify(sigCh, os.Interrupt, syscall.SIGTERM, syscall.SIGUSR1)
		defer signal.Stop(sigCh)
		go func() {
			for sig := range sigCh {
				if sig == syscall.SIGUSR1 {
					// kill -USR1 <pid> dumps every goroutine to stderr
					// without exiting; the Swift runtime can swallow SIGQUIT.
					log.Printf("swiftpreview gallery: SIGUSR1: goroutine dump follows")
					_ = pprof.Lookup("goroutine").WriteTo(os.Stderr, 2)
					continue
				}
				log.Printf("swiftpreview gallery: exiting on %v", sig)
				win.Close()
				if ctlSrv != nil {
					_ = ctlSrv.Close()
				}
				os.Exit(0)
			}
		}()

		stopExpiry := make(chan struct{})
		defer close(stopExpiry)
		go func() {
			ticker := time.NewTicker(1 * time.Second)
			defer ticker.Stop()
			for {
				select {
				case <-stopExpiry:
					return
				case now := <-ticker.C:
					if win.pruneExpiredCursors(now.UTC()) > 0 {
						win.notifyRefresh()
					}
				}
			}
		}()

		runErr = ui.Run(ui.App{
			StandardMenus: true,
			Windows: []ui.WindowConfig{{
				ID:     "swiftpreview-gallery",
				Title:  *title,
				Width:  *width,
				Height: *height,
				Render: func() ui.Viewable { return win.view() },
			}},
		})
		log.Printf("swiftpreview gallery: window closed (err=%v)", runErr)
	})
	return runErr
}
