//go:build darwin && arm64

package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/tmc/swiftpreview/internal/annotation"
	"github.com/tmc/swiftpreview/workbench"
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
	onDisk, err := annotation.Read(persistPath)
	if err != nil {
		t.Fatalf("annotation.Read: %v", err)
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
	onDisk, err = annotation.Read(persistPath)
	if err != nil {
		t.Fatalf("annotation.Read after clear: %v", err)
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
	if _, err := parseCtlCursorArgs([]string{"bad/agent", "tile-1", "0.1", "0.2"}); err == nil {
		t.Fatal("expected error for invalid agent_id")
	}
}

func TestCtlInodeUnlinkProtection(t *testing.T) {
	sockDir, err := os.MkdirTemp("/tmp", "sp-ino-")
	if err != nil {
		t.Fatalf("MkdirTemp: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(sockDir) })
	sock := filepath.Join(sockDir, "shared.sock")

	srv1, err := startCtlServer(sock, false, &fakeCtlTarget{})
	if err != nil {
		t.Fatalf("startCtlServer(1): %v", err)
	}
	// Second server replaces the socket file at the same path (new inode).
	srv2, err := startCtlServer(sock, false, &fakeCtlTarget{})
	if err != nil {
		_ = srv1.Close()
		t.Fatalf("startCtlServer(2): %v", err)
	}
	defer srv2.Close()

	// Closing srv1 MUST NOT unlink srv2's socket.
	if err := srv1.Close(); err != nil {
		t.Fatalf("srv1.Close: %v", err)
	}
	if _, err := os.Stat(sock); err != nil {
		t.Fatalf("expected socket to survive srv1.Close(), stat err=%v", err)
	}
	resp, err := ctlPing(sock, time.Second)
	if err != nil || !resp.OK || resp.PID != os.Getpid() {
		t.Fatalf("srv2 ping after srv1.Close() = (%+v, %v), want ok", resp, err)
	}

	// Closing srv2 (the actual inode owner) DOES remove the socket.
	if err := srv2.Close(); err != nil {
		t.Fatalf("srv2.Close: %v", err)
	}
	if _, err := os.Stat(sock); !os.IsNotExist(err) {
		t.Fatalf("expected socket to be removed after srv2.Close(), stat err=%v", err)
	}
}

func TestCtlPingRetryTimeoutAndLogging(t *testing.T) {
	sockDir, err := os.MkdirTemp("/tmp", "sp-ping-")
	if err != nil {
		t.Fatalf("MkdirTemp: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(sockDir) })

	// 1. Ping succeeds and request logger records it.
	sock := filepath.Join(sockDir, "ping.sock")
	srv, err := startCtlServer(sock, false, &fakeCtlTarget{})
	if err != nil {
		t.Fatalf("startCtlServer: %v", err)
	}
	defer srv.Close()

	var logMu sync.Mutex
	var logs []string
	srv.SetLogger(func(format string, args ...any) {
		logMu.Lock()
		logs = append(logs, fmt.Sprintf(format, args...))
		logMu.Unlock()
	})

	resp, err := ctlPing(sock, time.Second)
	if err != nil {
		t.Fatalf("ctlPing: %v", err)
	}
	if !resp.OK || resp.PID != os.Getpid() {
		t.Fatalf("unexpected ping response: %+v", resp)
	}
	logMu.Lock()
	gotLogs := append([]string(nil), logs...)
	logMu.Unlock()
	if len(gotLogs) == 0 || !strings.Contains(gotLogs[0], "ping") {
		t.Fatalf("expected request log containing ping, got %v", gotLogs)
	}

	// 2. Transient EOF retry succeeds on 3rd attempt.
	flakySock := filepath.Join(sockDir, "flaky.sock")
	ln, err := net.Listen("unix", flakySock)
	if err != nil {
		t.Fatalf("listen flaky: %v", err)
	}
	defer ln.Close()
	var attempts atomic.Int32
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			n := attempts.Add(1)
			if n < 3 {
				_ = c.Close() // immediate EOF
				continue
			}
			var req ctlRequest
			_ = json.NewDecoder(c).Decode(&req)
			_ = json.NewEncoder(c).Encode(ctlResponse{OK: true, PID: 4242})
			_ = c.Close()
		}
	}()

	resp, err = sendCtlRequestWithTimeout(flakySock, ctlRequest{Command: "ping"}, 2*time.Second)
	if err != nil {
		t.Fatalf("retry on transient EOF failed: %v", err)
	}
	if !resp.OK || resp.PID != 4242 || attempts.Load() != 3 {
		t.Fatalf("unexpected retry result: resp=%+v attempts=%d", resp, attempts.Load())
	}

	// 3. Timeout triggers promptly when server stalls.
	slowSock := filepath.Join(sockDir, "slow.sock")
	slowLn, err := net.Listen("unix", slowSock)
	if err != nil {
		t.Fatalf("listen slow: %v", err)
	}
	defer slowLn.Close()
	go func() {
		for {
			c, err := slowLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				time.Sleep(2 * time.Second)
			}(c)
		}
	}()

	start := time.Now()
	_, err = sendCtlRequestWithTimeout(slowSock, ctlRequest{Command: "ping"}, 120*time.Millisecond)
	if err == nil {
		t.Fatal("expected timeout error from slow server")
	}
	if elapsed := time.Since(start); elapsed > time.Second {
		t.Fatalf("timeout took too long: %v", elapsed)
	}
}

func TestIsTransientCtlErr(t *testing.T) {
	tests := []struct {
		name string
		err  error
		want bool
	}{
		{"nil", nil, false},
		{"eof", io.EOF, true},
		{"unexpected_eof", io.ErrUnexpectedEOF, true},
		{"econnreset", syscall.ECONNRESET, true},
		{"epipe", syscall.EPIPE, true},
		{"eagain", syscall.EAGAIN, true},
		{"econnrefused", syscall.ECONNREFUSED, true},
		{"enotconn", syscall.ENOTCONN, true},
		{"wrapped_enotconn", &net.OpError{Op: "write", Net: "unix", Err: os.NewSyscallError("write", syscall.ENOTCONN)}, true},
		{"deadline", os.ErrDeadlineExceeded, false},
		{"other", errors.New("permanent failure"), false},
	}
	for _, tc := range tests {
		if got := isTransientCtlErr(tc.err); got != tc.want {
			t.Errorf("isTransientCtlErr(%s) = %v, want %v", tc.name, got, tc.want)
		}
	}
}

func TestCtlNamedGallerySocketsAndAmbiguity(t *testing.T) {
	sockDir, err := os.MkdirTemp("/tmp", "sp-named-")
	if err != nil {
		t.Fatalf("MkdirTemp: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(sockDir) })
	t.Setenv("TMPDIR", sockDir)
	t.Setenv("SWIFTPREVIEW_GALLERY", "")

	cases := []struct {
		name string
		want string
	}{
		{"alpha", filepath.Join(sockDir, "swiftpreview-gallery-alpha.sock")},
		{"My App!", filepath.Join(sockDir, "swiftpreview-gallery-my-app.sock")},
		{"latest", filepath.Join(sockDir, "swiftpreview-gallery-default.sock")},
	}
	for _, tc := range cases {
		if got := gallerySocketForName(tc.name); got != tc.want {
			t.Errorf("gallerySocketForName(%q) = %q, want %q", tc.name, got, tc.want)
		}
	}

	gwA := newGalleryWindow(true, filepath.Join(t.TempDir(), "a.json"))
	srvA, err := startCtlServer(gallerySocketForName("alpha"), false, gwA)
	if err != nil {
		t.Fatalf("start alpha: %v", err)
	}
	defer srvA.Close()

	// Single live named gallery resolves unambiguously.
	gotSock, err := gallerySocket()
	if err != nil || gotSock != gallerySocketForName("alpha") {
		t.Fatalf("single gallerySocket() = (%q, %v), want %q", gotSock, err, gallerySocketForName("alpha"))
	}

	// Start a second named gallery -> ambiguity error lists both and mentions SWIFTPREVIEW_GALLERY.
	gwB := newGalleryWindow(true, filepath.Join(t.TempDir(), "b.json"))
	srvB, err := startCtlServer(gallerySocketForName("beta"), false, gwB)
	if err != nil {
		t.Fatalf("start beta: %v", err)
	}
	defer srvB.Close()

	live := listGallerySockets()
	if len(live) != 2 || live[0].Name != "alpha" || live[1].Name != "beta" {
		t.Fatalf("listGallerySockets() = %+v, want [alpha, beta]", live)
	}

	_, err = gallerySocket()
	if err == nil {
		t.Fatal("expected ambiguity error with 2 live galleries")
	}
	for _, want := range []string{"SWIFTPREVIEW_GALLERY", "alpha", "beta"} {
		if !strings.Contains(err.Error(), want) {
			t.Errorf("ambiguity error %q missing %q", err.Error(), want)
		}
	}

	// SWIFTPREVIEW_GALLERY accepts bare gallery name.
	t.Setenv("SWIFTPREVIEW_GALLERY", "beta")
	gotSock, err = gallerySocket()
	if err != nil || gotSock != gallerySocketForName("beta") {
		t.Fatalf("gallerySocket() with env=beta = (%q, %v), want %q", gotSock, err, gallerySocketForName("beta"))
	}
}

func TestCtlTileUpsertActionBatchPrefixAndCursorClear(t *testing.T) {
	sockDir, err := os.MkdirTemp("/tmp", "sp-ops-")
	if err != nil {
		t.Fatalf("MkdirTemp: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(sockDir) })
	sock := filepath.Join(sockDir, "ops.sock")

	gw := newGalleryWindow(true, filepath.Join(t.TempDir(), "ann.json"))
	srv, err := startCtlServer(sock, false, gw)
	if err != nil {
		t.Fatalf("startCtlServer: %v", err)
	}
	defer srv.Close()

	// First upsert reports inserted.
	resp, err := ctlTileUpsert(sock, GalleryTile{
		TileID:    "app-card-1",
		AgentID:   "agent-1",
		Component: "Card One",
		File:      "CardOne.swift",
		RenderMS:  12,
	})
	if err != nil || !resp.OK || resp.TileID != "app-card-1" || resp.TileAction != "inserted" {
		t.Fatalf("first upsert = (%+v, %v), want inserted", resp, err)
	}

	// Second upsert reports updated and marks tile changed.
	resp, err = ctlTileUpsert(sock, GalleryTile{
		TileID:    "app-card-1",
		AgentID:   "agent-1",
		Component: "Card One v2",
		File:      "CardOne.swift",
		RenderMS:  15,
	})
	if err != nil || !resp.OK || resp.TileID != "app-card-1" || resp.TileAction != "updated" {
		t.Fatalf("second upsert = (%+v, %v), want updated", resp, err)
	}
	if !gw.isTileChanged("app-card-1") {
		t.Fatal("expected updated tile to be marked changed")
	}

	// Batch upsert via JSONL parser.
	jsonl := `{"tile_id":"app-card-2","agent_id":"agent-2","component":"Card Two","file":"CardTwo.swift","render_ms":10}
{"tile_id":"other-1","agent_id":"agent-2","component":"Other","file":"Other.swift","render_ms":8}
`
	batch, err := parseTilesJSONL(strings.NewReader(jsonl))
	if err != nil || len(batch) != 2 {
		t.Fatalf("parseTilesJSONL = (%d, %v), want 2", len(batch), err)
	}
	resp, err = ctlTileUpsertBatch(sock, batch)
	if err != nil || !resp.OK || resp.UpsertedCount != 2 {
		t.Fatalf("ctlTileUpsertBatch = (%+v, %v), want upserted_count=2", resp, err)
	}

	// Status snapshot (off main thread) includes Files, Previews, and select by case-insensitive name.
	resp, err = sendCtlRequest(sock, ctlRequest{Command: "select", Arg: "card two"})
	if err != nil || !resp.OK || resp.SelectedName != "app-card-2" || resp.SelectedIndex != 1 {
		t.Fatalf("select by name = (%+v, %v)", resp, err)
	}
	if len(resp.Files) != 3 || len(resp.Previews) != 3 {
		t.Fatalf("expected 3 files and 3 previews in status, got files=%v previews=%v", resp.Files, resp.Previews)
	}

	// tile_remove_prefix removes app-card-* and leaves other-1.
	resp, err = ctlTileRemovePrefix(sock, "app-card-")
	if err != nil || !resp.OK || resp.RemovedCount != 2 || len(resp.Tiles) != 1 || resp.Tiles[0].TileID != "other-1" {
		t.Fatalf("ctlTileRemovePrefix = (%+v, %v)", resp, err)
	}

	// cursor_clear single agent then all.
	for _, aid := range []string{"agent-1", "agent-2"} {
		if _, err := ctlCursorUpdate(sock, GhostCursor{AgentID: aid, TileID: "other-1", X: 0.5, Y: 0.5}); err != nil {
			t.Fatalf("ctlCursorUpdate(%s): %v", aid, err)
		}
	}
	resp, err = ctlCursorClear(sock, "agent-1")
	if err != nil || !resp.OK || resp.RemovedCount != 1 || len(resp.Cursors) != 1 || resp.Cursors[0].AgentID != "agent-2" {
		t.Fatalf("ctlCursorClear(agent-1) = (%+v, %v)", resp, err)
	}
	resp, err = ctlCursorClear(sock, "")
	if err != nil || !resp.OK || resp.RemovedCount != 1 || len(resp.Cursors) != 0 {
		t.Fatalf("ctlCursorClear('') = (%+v, %v)", resp, err)
	}
}

func TestCtlStatusLiveWindowSnapshotAndFilters(t *testing.T) {
	// liveWindow.ctlStatus() answers from a background goroutine without ui.Main.
	lw, err := openWindow(workbench.Options{Dark: true})
	if err != nil {
		t.Fatal(err)
	}
	defer lw.Close()
	done := make(chan ctlResponse, 1)
	go func() {
		done <- lw.ctlStatus()
	}()
	st := <-done
	if st.SelectedIndex != 0 || !st.DarkMode || len(st.Previews) != 0 {
		t.Fatalf("unexpected liveWindow ctlStatus snapshot: %+v", st)
	}

	st = windowStatus(workbench.Status{Files: []string{"Weather.swift", "Charts.swift"}, Selected: 1, Dark: true, Revision: 4, Requested: 5, Entries: []workbench.Entry{{Name: "Weather", Location: "Weather.swift:10"}, {Name: "Charts", Location: "Charts.swift:20"}}})
	if st.SelectedIndex != 1 || st.SelectedName != "Charts" || !st.DarkMode || len(st.Files) != 2 || len(st.Previews) != 2 || st.Revision != 4 || st.Requested != 5 {
		t.Fatalf("bad populated snapshot: %+v", st)
	}

	// filterGalleryTiles table-driven check (-q, -agent, -since).
	t0 := time.Date(2026, 11, 30, 10, 0, 0, 0, time.UTC)
	tiles := []GalleryTile{
		{TileID: "t1", AgentID: "alpha", Component: "WeatherCard", UpdatedAt: t0},
		{TileID: "t2", AgentID: "beta", Component: "ChartView", UpdatedAt: t0.Add(5 * time.Minute)},
		{TileID: "t3", AgentID: "alpha", Component: "SettingsPane", UpdatedAt: t0.Add(10 * time.Minute)},
	}
	filterCases := []struct {
		name   string
		filter tileFilter
		want   int
	}{
		{"all", tileFilter{}, 3},
		{"by-agent", tileFilter{Agent: "ALPHA"}, 2},
		{"by-query", tileFilter{Query: "chart"}, 1},
		{"by-since", tileFilter{Since: t0.Add(4 * time.Minute)}, 2},
		{"combined", tileFilter{Agent: "alpha", Since: t0.Add(5 * time.Minute), Query: "settings"}, 1},
	}
	for _, tc := range filterCases {
		if got := len(filterGalleryTiles(tiles, tc.filter)); got != tc.want {
			t.Errorf("filterGalleryTiles(%s) = %d, want %d", tc.name, got, tc.want)
		}
	}

	// ctlHelp returns non-empty per-command and overview usage mentioning SWIFTPREVIEW_GALLERY.
	if h := ctlHelp(""); !strings.Contains(h, "SWIFTPREVIEW_GALLERY") || !strings.Contains(h, "ping") {
		t.Fatalf("ctlHelp('') missing expected content: %s", h)
	}
	for _, cmd := range []string{"ping", "status", "tiles", "tile-remove", "cursor"} {
		if h := ctlHelp(cmd); !strings.Contains(h, "Usage:") {
			t.Errorf("ctlHelp(%q) missing Usage: %q", cmd, h)
		}
	}
}
