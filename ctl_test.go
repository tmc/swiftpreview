//go:build darwin && arm64

package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
)

type fakeCtlTarget struct {
	mu          sync.Mutex
	selected    int
	darkMode    bool
	reloadCount int
	previews    []ctlPreviewInfo
}

func (f *fakeCtlTarget) statusLocked() ctlResponse {
	name := ""
	if f.selected >= 0 && f.selected < len(f.previews) {
		name = f.previews[f.selected].Name
	}
	out := make([]ctlPreviewInfo, len(f.previews))
	copy(out, f.previews)
	return ctlResponse{
		PID:           os.Getpid(),
		SelectedIndex: f.selected,
		SelectedName:  name,
		DarkMode:      f.darkMode,
		Previews:      out,
	}
}

func (f *fakeCtlTarget) ctlStatus() ctlResponse {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.statusLocked()
}

func (f *fakeCtlTarget) ctlSelect(arg string) (ctlResponse, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if idx, err := strconv.Atoi(arg); err == nil {
		if idx < 0 || idx >= len(f.previews) {
			return ctlResponse{}, fmt.Errorf("index %d out of range", idx)
		}
		f.selected = idx
		return f.statusLocked(), nil
	}
	for i, p := range f.previews {
		if strings.EqualFold(p.Name, arg) {
			f.selected = i
			return f.statusLocked(), nil
		}
	}
	return ctlResponse{}, fmt.Errorf("preview %q not found", arg)
}

func (f *fakeCtlTarget) ctlScheme(arg string) (ctlResponse, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	switch strings.ToLower(strings.TrimSpace(arg)) {
	case "dark":
		f.darkMode = true
	case "light":
		f.darkMode = false
	default:
		return ctlResponse{}, fmt.Errorf("invalid scheme %q", arg)
	}
	return f.statusLocked(), nil
}

func (f *fakeCtlTarget) ctlReload() (ctlResponse, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.reloadCount++
	return f.statusLocked(), nil
}

func (f *fakeCtlTarget) ctlScreenshot(outPath string) (ctlResponse, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if outPath == "" {
		return ctlResponse{}, fmt.Errorf("screenshot path required")
	}
	resp := f.statusLocked()
	resp.PNGPath = outPath
	return resp, nil
}

func TestCtlServerProtocol(t *testing.T) {
	sock := filepath.Join(t.TempDir(), "ctl.sock")
	target := &fakeCtlTarget{
		darkMode: true,
		previews: []ctlPreviewInfo{
			{Index: 0, Name: "Weather Chart", Location: "Weather.swift:12"},
			{Index: 1, Name: "Stocks Chart", Location: "Weather.swift:48"},
		},
	}

	srv, err := startCtlServer(sock, false, target)
	if err != nil {
		t.Fatalf("startCtlServer: %v", err)
	}
	defer srv.Close()

	// status
	resp, err := sendCtlRequest(sock, ctlRequest{Command: "status"})
	if err != nil {
		t.Fatalf("status: %v", err)
	}
	if !resp.OK || resp.SelectedIndex != 0 || resp.SelectedName != "Weather Chart" || !resp.DarkMode || len(resp.Previews) != 2 {
		t.Fatalf("unexpected status response: %+v", resp)
	}

	// select by index
	resp, err = sendCtlRequest(sock, ctlRequest{Command: "select", Arg: "1"})
	if err != nil {
		t.Fatalf("select 1: %v", err)
	}
	if !resp.OK || resp.SelectedIndex != 1 || resp.SelectedName != "Stocks Chart" {
		t.Fatalf("unexpected select response: %+v", resp)
	}

	// select by name
	resp, err = sendCtlRequest(sock, ctlRequest{Command: "select", Arg: "weather chart"})
	if err != nil {
		t.Fatalf("select by name: %v", err)
	}
	if !resp.OK || resp.SelectedIndex != 0 || resp.SelectedName != "Weather Chart" {
		t.Fatalf("unexpected select-by-name response: %+v", resp)
	}

	// scheme light
	resp, err = sendCtlRequest(sock, ctlRequest{Command: "scheme", Arg: "light"})
	if err != nil {
		t.Fatalf("scheme light: %v", err)
	}
	if !resp.OK || resp.DarkMode {
		t.Fatalf("expected DarkMode=false, got %+v", resp)
	}

	// reload
	resp, err = sendCtlRequest(sock, ctlRequest{Command: "reload"})
	if err != nil {
		t.Fatalf("reload: %v", err)
	}
	if !resp.OK {
		t.Fatalf("expected reload OK, got %+v", resp)
	}
	target.mu.Lock()
	reloads := target.reloadCount
	target.mu.Unlock()
	if reloads != 1 {
		t.Fatalf("expected reloadCount=1, got %d", reloads)
	}

	// screenshot
	resp, err = sendCtlRequest(sock, ctlRequest{Command: "screenshot", Arg: "/tmp/out.png"})
	if err != nil {
		t.Fatalf("screenshot: %v", err)
	}
	if !resp.OK || resp.PNGPath != "/tmp/out.png" {
		t.Fatalf("unexpected screenshot response: %+v", resp)
	}

	// unknown command
	resp, err = sendCtlRequest(sock, ctlRequest{Command: "bogus"})
	if err != nil {
		t.Fatalf("unknown command transport error: %v", err)
	}
	if resp.OK || !strings.Contains(resp.Error, "unknown ctl command") {
		t.Fatalf("expected unknown command error, got %+v", resp)
	}

	// Close removes socket
	if err := srv.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	if _, err := os.Stat(sock); !os.IsNotExist(err) {
		t.Fatalf("expected socket to be removed after Close, stat err=%v", err)
	}
}

func TestCtlServerSocketPermissions(t *testing.T) {
	sock := filepath.Join(t.TempDir(), "perm.sock")
	srv, err := startCtlServer(sock, false, &fakeCtlTarget{})
	if err != nil {
		t.Fatalf("startCtlServer: %v", err)
	}
	defer srv.Close()

	st, err := os.Stat(sock)
	if err != nil {
		t.Fatalf("stat socket: %v", err)
	}
	if got := st.Mode().Perm(); got != 0o600 {
		t.Fatalf("socket mode = %04o, want 0600", got)
	}
}

func TestCtlGalleryTilesAndAnnotations(t *testing.T) {
	dir := t.TempDir()
	sockDir, err := os.MkdirTemp("/tmp", "sp-")
	if err != nil {
		t.Fatalf("MkdirTemp: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(sockDir) })
	sock := filepath.Join(sockDir, "g.sock")
	persistPath := filepath.Join(dir, "swiftpreview-annotations.json")
	pngPath := filepath.Join(dir, "tile.png")
	writeGalleryTestPNG(t, pngPath, 240, 180)

	gw := newGalleryWindow(true, persistPath)
	srv, err := startCtlServer(sock, false, gw)
	if err != nil {
		t.Fatalf("startCtlServer: %v", err)
	}
	defer srv.Close()

	// tile_upsert
	resp, err := ctlTileUpsert(sock, GalleryTile{
		TileID:           "agent-weather",
		AgentID:          "weather-author",
		Component:        "Apple Weather 7-Day",
		File:             "Weather.swift",
		PNGPath:          pngPath,
		CompileMS:        350,
		RenderMS:         22,
		AssertionsPassed: 3,
	})
	if err != nil {
		t.Fatalf("ctlTileUpsert: %v", err)
	}
	if !resp.OK {
		t.Fatalf("unexpected tile_upsert response: %+v", resp)
	}

	// tiles
	resp, err = ctlTiles(sock)
	if err != nil {
		t.Fatalf("ctlTiles: %v", err)
	}
	if !resp.OK || len(resp.Tiles) != 1 || resp.Tiles[0].Component != "Apple Weather 7-Day" {
		t.Fatalf("unexpected tiles response: %+v", resp)
	}

	// annotate
	resp, err = ctlAnnotate(sock, HumanAnnotation{
		TileID: "agent-weather",
		Rect:   [4]float64{10, 10, 40, 30},
		Note:   "tighten legend padding",
	})
	if err != nil {
		t.Fatalf("ctlAnnotate: %v", err)
	}
	if !resp.OK || len(resp.Annotations) != 1 {
		t.Fatalf("unexpected annotate response: %+v", resp)
	}
	ann := resp.Annotations[0]
	if ann.PreviewName != "Apple Weather 7-Day" || ann.Note != "tighten legend padding" {
		t.Fatalf("unexpected annotation: %+v", ann)
	}
	if ann.CropPNGPath == "" {
		t.Fatal("expected CropPNGPath to be created on annotate")
	}
	defer os.Remove(ann.CropPNGPath)
	if _, err := os.Stat(ann.CropPNGPath); err != nil {
		t.Fatalf("expected crop PNG at %s: %v", ann.CropPNGPath, err)
	}

	// annotations
	resp, err = ctlAnnotations(sock)
	if err != nil {
		t.Fatalf("ctlAnnotations: %v", err)
	}
	if !resp.OK || len(resp.Annotations) != 1 || resp.Annotations[0].ID != ann.ID {
		t.Fatalf("unexpected annotations response: %+v", resp)
	}

	// persisted JSON matches
	onDisk, err := readAnnotationsFile(persistPath)
	if err != nil {
		t.Fatalf("readAnnotationsFile: %v", err)
	}
	if len(onDisk) != 1 || onDisk[0].Note != "tighten legend padding" {
		t.Fatalf("unexpected persisted annotations: %+v", onDisk)
	}

	// clear_annotations
	resp, err = ctlClearAnnotations(sock)
	if err != nil {
		t.Fatalf("ctlClearAnnotations: %v", err)
	}
	if !resp.OK || len(resp.Annotations) != 0 {
		t.Fatalf("expected empty annotations after clear, got %+v", resp)
	}
	onDisk, err = readAnnotationsFile(persistPath)
	if err != nil {
		t.Fatalf("readAnnotationsFile after clear: %v", err)
	}
	if len(onDisk) != 0 {
		t.Fatalf("expected empty persisted file after clear, got %+v", onDisk)
	}

	// tile_remove
	resp, err = ctlTileRemove(sock, "agent-weather")
	if err != nil {
		t.Fatalf("ctlTileRemove: %v", err)
	}
	if !resp.OK || len(resp.Tiles) != 0 {
		t.Fatalf("expected 0 tiles after remove, got %+v", resp)
	}
}

func TestCtlGalleryCursorsAndLatestGallerySocket(t *testing.T) {
	sockDir, err := os.MkdirTemp("/tmp", "sp-gc-")
	if err != nil {
		t.Fatalf("MkdirTemp: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(sockDir) })
	t.Setenv("TMPDIR", sockDir)
	t.Setenv("SWIFTPREVIEW_GALLERY", "")

	gallerySock := filepath.Join(sockDir, "gallery.sock")
	previewSock := filepath.Join(sockDir, "preview.sock")

	gw := newGalleryWindow(true, filepath.Join(t.TempDir(), "annotations.json"))
	gallerySrv, err := startCtlServer(gallerySock, true, gw)
	if err != nil {
		t.Fatalf("startCtlServer(gallery): %v", err)
	}
	defer gallerySrv.Close()

	// Both latestCtlSocketPath and latestGallerySocketPath should point to gallerySock.
	if target, err := os.Readlink(latestGallerySocketPath()); err != nil || target != gallerySock {
		t.Fatalf("latestGallerySocketPath symlink = (%q, %v), want %q", target, err, gallerySock)
	}
	if target, err := os.Readlink(latestCtlSocketPath()); err != nil || target != gallerySock {
		t.Fatalf("latestCtlSocketPath symlink = (%q, %v), want %q", target, err, gallerySock)
	}

	// A regular preview window updates latestCtlSocketPath, NOT latestGallerySocketPath.
	previewSrv, err := startCtlServer(previewSock, true, &fakeCtlTarget{})
	if err != nil {
		t.Fatalf("startCtlServer(preview): %v", err)
	}
	defer previewSrv.Close()

	if target, err := os.Readlink(latestCtlSocketPath()); err != nil || target != previewSock {
		t.Fatalf("latestCtlSocketPath after preview = (%q, %v), want %q", target, err, previewSock)
	}
	if target, err := os.Readlink(latestGallerySocketPath()); err != nil || target != gallerySock {
		t.Fatalf("latestGallerySocketPath should still point to %q, got (%q, %v)", gallerySock, target, err)
	}
	if got := defaultGallerySocket(); got != latestGallerySocketPath() {
		t.Fatalf("defaultGallerySocket() = %q, want %q", got, latestGallerySocketPath())
	}

	// Empty socketPath in ctlTileUpsert, ctlCursorUpdate, ctlCursors routes to gallery via defaultGallerySocket().
	resp, err := ctlTileUpsert("", GalleryTile{
		TileID:    "tile-weather",
		AgentID:   "weather-author",
		Component: "WeatherCard",
	})
	if err != nil {
		t.Fatalf("ctlTileUpsert(''): %v", err)
	}
	if !resp.OK {
		t.Fatalf("unexpected ctlTileUpsert response: %+v", resp)
	}

	resp, err = ctlCursorUpdate("", GhostCursor{
		AgentID: "weather-author",
		TileID:  "tile-weather",
		X:       1.4,
		Y:       -0.2,
		Action:  "clicking",
		Label:   "Refresh button",
	})
	if err != nil {
		t.Fatalf("ctlCursorUpdate(''): %v", err)
	}
	if !resp.OK {
		t.Fatalf("unexpected ctlCursorUpdate response: %+v", resp)
	}

	curResp, err := ctlCursors("")
	if err != nil {
		t.Fatalf("ctlCursors(''): %v", err)
	}
	if !curResp.OK || len(curResp.Cursors) != 1 {
		t.Fatalf("unexpected ctlCursors response: %+v", curResp)
	}
	c := curResp.Cursors[0]
	if c.AgentID != "weather-author" || c.TileID != "tile-weather" || c.X != 1 || c.Y != 0 || c.ColorHex == "" {
		t.Fatalf("unexpected cursor payload: %+v", c)
	}

	// JSON-in-Arg fallback for cursor_update.
	resp, err = sendCtlRequest(gallerySock, ctlRequest{
		Command: "cursor_update",
		Arg:     `{"agent_id":"auditor-1","tile_id":"tile-weather","x":0.5,"y":0.5,"action":"auditing"}`,
	})
	if err != nil {
		t.Fatalf("cursor_update via Arg: %v", err)
	}
	if !resp.OK {
		t.Fatalf("expected OK after Arg update, got %+v", resp)
	}

	// ctlCursors via default gallery socket.
	resp, err = ctlCursors("")
	if err != nil {
		t.Fatalf("ctlCursors(''): %v", err)
	}
	if !resp.OK || len(resp.Cursors) != 2 || resp.Cursors[0].AgentID != "auditor-1" || resp.Cursors[1].AgentID != "weather-author" {
		t.Fatalf("unexpected ctlCursors response: %+v", resp)
	}

	// Non-gallery target rejects cursor commands cleanly.
	resp, err = ctlCursors(previewSock)
	if err != nil {
		t.Fatalf("ctlCursors(previewSock) transport error: %v", err)
	}
	if resp.OK || !strings.Contains(resp.Error, "not supported") {
		t.Fatalf("expected unsupported error on non-gallery target, got %+v", resp)
	}

	// SWIFTPREVIEW_GALLERY overrides defaultGallerySocket().
	t.Setenv("SWIFTPREVIEW_GALLERY", "/tmp/custom-gallery.sock")
	if got := defaultGallerySocket(); got != "/tmp/custom-gallery.sock" {
		t.Fatalf("defaultGallerySocket() with env = %q, want /tmp/custom-gallery.sock", got)
	}
	t.Setenv("SWIFTPREVIEW_GALLERY", "")

	// Closing gallerySrv removes latestGallerySocketPath and defaultGallerySocket falls back to latestCtlSocketPath.
	if err := gallerySrv.Close(); err != nil {
		t.Fatalf("gallerySrv.Close: %v", err)
	}
	if _, err := os.Lstat(latestGallerySocketPath()); !os.IsNotExist(err) {
		t.Fatalf("expected latestGallerySocketPath to be removed after Close, err=%v", err)
	}
	if got := defaultGallerySocket(); got != latestCtlSocketPath() {
		t.Fatalf("defaultGallerySocket() fallback = %q, want %q", got, latestCtlSocketPath())
	}

	// Tile and cursor commands must not fall back to a preview window socket.
	if _, err := ctlTileUpsert("", GalleryTile{TileID: "t"}); err == nil || !strings.Contains(err.Error(), "no running swiftpreview gallery") {
		t.Fatalf("ctlTileUpsert without gallery: err = %v, want no running gallery", err)
	}
	if _, err := ctlCursorUpdate("", GhostCursor{AgentID: "a", TileID: "t"}); err == nil || !strings.Contains(err.Error(), "no running swiftpreview gallery") {
		t.Fatalf("ctlCursorUpdate without gallery: err = %v, want no running gallery", err)
	}
}

func TestParseCtlCursorArgs(t *testing.T) {
	c, err := parseCtlCursorArgs([]string{"agent-1", "tile-1", "0.25", "0.75", "clicking", "Submit", "Button"})
	if err != nil {
		t.Fatalf("parseCtlCursorArgs: %v", err)
	}
	if c.AgentID != "agent-1" || c.TileID != "tile-1" || c.X != 0.25 || c.Y != 0.75 || c.Action != "clicking" || c.Label != "Submit Button" {
		t.Fatalf("unexpected parsed cursor: %+v", c)
	}

	if _, err := parseCtlCursorArgs([]string{"agent-1", "tile-1", "0.25"}); err == nil {
		t.Fatal("expected error for too few args")
	}
	if _, err := parseCtlCursorArgs([]string{"agent-1", "tile-1", "bad", "0.5"}); err == nil {
		t.Fatal("expected error for invalid x")
	}
}
