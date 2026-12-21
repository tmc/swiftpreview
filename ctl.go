//go:build darwin && arm64

package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	defaultCtlTimeout    = 30 * time.Second
	defaultCtlDialTimout = 5 * time.Second
	gallerySocketPrefix  = "swiftpreview-gallery-"
)

type ctlRequest struct {
	PID        int              `json:"pid,omitempty"`
	Command    string           `json:"command"`
	Arg        string           `json:"arg,omitempty"`
	Prefix     string           `json:"prefix,omitempty"`
	Tile       *GalleryTile     `json:"tile,omitempty"`
	Tiles      []GalleryTile    `json:"tiles,omitempty"`
	Annotation *HumanAnnotation `json:"annotation,omitempty"`
	Cursor     *GhostCursor     `json:"cursor,omitempty"`
}

type ctlPreviewInfo struct {
	Index    int    `json:"index"`
	Name     string `json:"name"`
	Location string `json:"location,omitempty"`
}

type ctlResponse struct {
	FailedRevision uint64            `json:"failed_revision,omitempty"`
	Protocol       int               `json:"protocol,omitempty"`
	Commands       []string          `json:"commands,omitempty"`
	Revision       uint64            `json:"revision,omitempty"`
	Requested      uint64            `json:"requested,omitempty"`
	BuildError     string            `json:"build_error,omitempty"`
	OK             bool              `json:"ok"`
	Error          string            `json:"error,omitempty"`
	PID            int               `json:"pid,omitempty"`
	SelectedIndex  int               `json:"selected_index"`
	SelectedName   string            `json:"selected_name,omitempty"`
	DarkMode       bool              `json:"dark_mode"`
	PNGPath        string            `json:"png_path,omitempty"`
	Files          []string          `json:"files,omitempty"`
	Previews       []ctlPreviewInfo  `json:"previews,omitempty"`
	TileID         string            `json:"tile_id,omitempty"`
	TileAction     string            `json:"tile_action,omitempty"`
	UpsertedCount  int               `json:"upserted_count,omitempty"`
	RemovedCount   int               `json:"removed_count,omitempty"`
	RemovedIDs     []string          `json:"removed_ids,omitempty"`
	Tiles          []GalleryTile     `json:"tiles,omitempty"`
	Annotations    []HumanAnnotation `json:"annotations,omitempty"`
	Cursors        []GhostCursor     `json:"cursors,omitempty"`
}

type ctlTarget interface {
	ctlStatus() ctlResponse
	ctlSelect(arg string) (ctlResponse, error)
	ctlScheme(arg string) (ctlResponse, error)
	ctlReload() (ctlResponse, error)
	ctlScreenshot(outPath string) (ctlResponse, error)
}

type ctlTileTarget interface {
	ctlTileUpsert(tile GalleryTile) (ctlResponse, error)
	ctlTileRemove(tileID string) (ctlResponse, error)
	ctlTiles() ctlResponse
}

type ctlBatchTileTarget interface {
	ctlTileUpsertBatch(tiles []GalleryTile) (ctlResponse, error)
	ctlTileRemovePrefix(prefix string) (ctlResponse, error)
}

type ctlAnnotationTarget interface {
	ctlAnnotations() ctlResponse
	ctlAnnotate(ann HumanAnnotation) (ctlResponse, error)
	ctlClearAnnotations() (ctlResponse, error)
}

type ctlCursorTarget interface {
	ctlCursorUpdate(c GhostCursor) (ctlResponse, error)
	ctlCursorClear(agentID string) (ctlResponse, error)
	ctlCursors() ctlResponse
}

func defaultCtlSocketPath() string {
	return filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-ctl-%d.sock", os.Getpid()))
}

func latestCtlSocketPath() string {
	return filepath.Join(os.TempDir(), "swiftpreview-ctl-latest.sock")
}

func latestGallerySocketPath() string {
	return filepath.Join(os.TempDir(), "swiftpreview-gallery-latest.sock")
}

// sanitizeGalleryName normalizes a gallery name into a safe filename token.
func sanitizeGalleryName(name string) string {
	var b strings.Builder
	lastDash := false
	for _, r := range strings.ToLower(strings.TrimSpace(name)) {
		ok := (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') || r == '.' || r == '_' || r == '-'
		if ok {
			b.WriteRune(r)
			lastDash = false
		} else if !lastDash && b.Len() > 0 {
			b.WriteByte('-')
			lastDash = true
		}
	}
	s := strings.Trim(b.String(), "-.")
	if s == "" || s == "latest" {
		return "default"
	}
	return s
}

// gallerySocketForName returns the Unix socket path for a named gallery.
func gallerySocketForName(name string) string {
	return filepath.Join(os.TempDir(), fmt.Sprintf("%s%s.sock", gallerySocketPrefix, sanitizeGalleryName(name)))
}

func resolveGalleryEnv(env string) string {
	if strings.ContainsRune(env, filepath.Separator) || strings.HasSuffix(env, ".sock") {
		return env
	}
	return gallerySocketForName(env)
}

// gallerySocketInfo describes a live gallery Unix socket discovered in os.TempDir().
type gallerySocketInfo struct {
	Name string `json:"name"`
	Path string `json:"path"`
	PID  int    `json:"pid,omitempty"`
}

// listGallerySockets discovers live gallery sockets in os.TempDir() by probing
// each candidate with a fast ping. Stale sockets that fail to respond are skipped.
func listGallerySockets() []gallerySocketInfo {
	seen := make(map[string]bool)
	type candidate struct {
		name string
		path string
	}
	var cands []candidate

	if matches, err := filepath.Glob(filepath.Join(os.TempDir(), gallerySocketPrefix+"*.sock")); err == nil {
		for _, p := range matches {
			base := filepath.Base(p)
			if base == "swiftpreview-gallery-latest.sock" {
				continue
			}
			resolved, err := filepath.EvalSymlinks(p)
			if err != nil {
				resolved = p
			}
			if seen[resolved] {
				continue
			}
			seen[resolved] = true
			name := strings.TrimSuffix(strings.TrimPrefix(base, gallerySocketPrefix), ".sock")
			cands = append(cands, candidate{name: name, path: p})
		}
	}

	// Include the target of latestGallerySocketPath() if it is not already covered.
	latest := latestGallerySocketPath()
	if target, err := os.Readlink(latest); err == nil && target != "" {
		resolved, err := filepath.EvalSymlinks(target)
		if err != nil {
			resolved = target
		}
		if !seen[resolved] {
			seen[resolved] = true
			cands = append(cands, candidate{name: "latest", path: target})
		}
	}

	var live []gallerySocketInfo
	for _, c := range cands {
		resp, err := ctlPing(c.path, 200*time.Millisecond)
		if err != nil || !resp.OK {
			continue
		}
		live = append(live, gallerySocketInfo{
			Name: c.name,
			Path: c.path,
			PID:  resp.PID,
		})
	}
	sort.Slice(live, func(i, j int) bool {
		if live[i].Name != live[j].Name {
			return live[i].Name < live[j].Name
		}
		return live[i].Path < live[j].Path
	})
	return live
}

// gallerySocket resolves the socket of the running gallery for tile and
// cursor commands, checking SWIFTPREVIEW_GALLERY, then live gallery sockets
// (returning an actionable error if several are running), and then the gallery
// symlink. Unlike defaultGallerySocket it never falls back to a preview
// window's socket, which cannot serve tiles.
func gallerySocket() (string, error) {
	if env := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_GALLERY")); env != "" {
		return resolveGalleryEnv(env), nil
	}
	live := listGallerySockets()
	if len(live) > 1 {
		var b strings.Builder
		b.WriteString("ctl: multiple swiftpreview galleries are running; set SWIFTPREVIEW_GALLERY or pass -socket:\n")
		for _, g := range live {
			fmt.Fprintf(&b, "  - %s (pid %d): %s\n", g.Name, g.PID, g.Path)
		}
		return "", errors.New(strings.TrimRight(b.String(), "\n"))
	}
	if len(live) == 1 {
		return live[0].Path, nil
	}
	p := latestGallerySocketPath()
	if _, err := os.Stat(p); err != nil {
		return "", errors.New("ctl: no running swiftpreview gallery (start one with swiftpreview gallery, or set SWIFTPREVIEW_GALLERY)")
	}
	return p, nil
}

// defaultGallerySocket resolves the ctl socket for annotation commands,
// checking SWIFTPREVIEW_GALLERY first, then the dedicated gallery symlink,
// and finally falling back to the latest generic ctl socket.
func defaultGallerySocket() string {
	if env := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_GALLERY")); env != "" {
		return resolveGalleryEnv(env)
	}
	gallerySock := latestGallerySocketPath()
	if _, err := os.Stat(gallerySock); err == nil {
		return gallerySock
	}
	return latestCtlSocketPath()
}

func updateSocketSymlink(linkPath, socketPath string) {
	if linkPath == "" || socketPath == "" {
		return
	}
	tmpLink := fmt.Sprintf("%s.%d.tmp", linkPath, os.Getpid())
	_ = os.Remove(tmpLink)
	if err := os.Symlink(socketPath, tmpLink); err == nil {
		_ = os.Rename(tmpLink, linkPath)
	}
}

func removeSocketSymlink(linkPath, socketPath string) {
	if linkPath == "" || socketPath == "" {
		return
	}
	if target, err := os.Readlink(linkPath); err == nil && target == socketPath {
		_ = os.Remove(linkPath)
	}
}

func ctlLogEnabled() bool {
	v := strings.ToLower(strings.TrimSpace(os.Getenv("SWIFTPREVIEW_CTL_LOG")))
	return v != "" && v != "0" && v != "false" && v != "no"
}

func socketStat(path string) (dev, ino uint64, ok bool) {
	fi, err := os.Stat(path)
	if err != nil {
		return 0, 0, false
	}
	st, ok := fi.Sys().(*syscall.Stat_t)
	if !ok || st == nil {
		return 0, 0, false
	}
	return uint64(st.Dev), st.Ino, true
}

// removeOwnedSocket unlinks path only if its (dev, ino) still matches the
// socket created by this process, preventing a race where a restarted server's
// socket at the same path gets deleted by an exiting predecessor.
func removeOwnedSocket(path string, dev, ino uint64) bool {
	curDev, curIno, ok := socketStat(path)
	if !ok || curDev != dev || curIno != ino {
		return false
	}
	return os.Remove(path) == nil
}

type ctlServer struct {
	socketPath        string
	latestPath        string
	latestGalleryPath string
	updateLatest      bool
	sockDev           uint64
	sockIno           uint64
	hasStat           bool
	ln                net.Listener
	target            ctlTarget
	logMu             sync.RWMutex
	logf              func(format string, args ...any)
	closeOnce         sync.Once
	wg                sync.WaitGroup
}

// SetLogger installs an optional request logger on the ctl server.
func (s *ctlServer) SetLogger(fn func(format string, args ...any)) {
	s.logMu.Lock()
	s.logf = fn
	s.logMu.Unlock()
}

func (s *ctlServer) logRequest(format string, args ...any) {
	s.logMu.RLock()
	fn := s.logf
	s.logMu.RUnlock()
	if fn != nil {
		fn(format, args...)
	}
}

// sweepStaleCtlSockets removes swiftpreview-ctl-<pid>.sock files in os.TempDir()
// whose owning process no longer exists.
func sweepStaleCtlSockets() {
	matches, err := filepath.Glob(filepath.Join(os.TempDir(), "swiftpreview-ctl-*.sock"))
	if err != nil {
		return
	}
	for _, p := range matches {
		base := filepath.Base(p)
		if base == "swiftpreview-ctl-latest.sock" {
			continue
		}
		pidStr := strings.TrimSuffix(strings.TrimPrefix(base, "swiftpreview-ctl-"), ".sock")
		pid, err := strconv.Atoi(pidStr)
		if err != nil || pid <= 0 || pid == os.Getpid() {
			continue
		}
		if err := syscall.Kill(pid, 0); errors.Is(err, syscall.ESRCH) {
			_ = os.Remove(p)
		}
	}
}

func startCtlServer(socketPath string, updateLatest bool, target ctlTarget) (*ctlServer, error) {
	sweepStaleCtlSockets()
	if socketPath == "" {
		socketPath = defaultCtlSocketPath()
	}
	if err := os.MkdirAll(filepath.Dir(socketPath), 0o755); err != nil {
		return nil, fmt.Errorf("ctl: mkdir: %w", err)
	}
	_ = os.Remove(socketPath)

	ln, err := net.Listen("unix", socketPath)
	if err != nil {
		return nil, fmt.Errorf("ctl: listen %s: %w", socketPath, err)
	}
	// Disable net.UnixListener's unconditional unlink-on-close so Close()
	// can verify inode ownership before removing socketPath.
	if uln, ok := ln.(*net.UnixListener); ok {
		uln.SetUnlinkOnClose(false)
	}
	if err := os.Chmod(socketPath, 0o600); err != nil {
		_ = ln.Close()
		_ = os.Remove(socketPath)
		return nil, fmt.Errorf("ctl: chmod %s: %w", socketPath, err)
	}

	dev, ino, hasStat := socketStat(socketPath)
	s := &ctlServer{
		socketPath:   socketPath,
		latestPath:   latestCtlSocketPath(),
		updateLatest: updateLatest,
		sockDev:      dev,
		sockIno:      ino,
		hasStat:      hasStat,
		ln:           ln,
		target:       target,
	}
	if ctlLogEnabled() {
		s.logf = log.Printf
	}
	if _, isGallery := target.(ctlTileTarget); isGallery {
		s.latestGalleryPath = latestGallerySocketPath()
	}

	if updateLatest {
		updateSocketSymlink(s.latestPath, socketPath)
		if s.latestGalleryPath != "" {
			updateSocketSymlink(s.latestGalleryPath, socketPath)
		}
	}

	s.wg.Add(1)
	go s.serve()
	return s, nil
}

func (s *ctlServer) serve() {
	defer s.wg.Done()
	for {
		conn, err := s.ln.Accept()
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		s.wg.Add(1)
		go func(c net.Conn) {
			defer s.wg.Done()
			defer c.Close()
			s.handleConn(c)
		}(conn)
	}
}

func (s *ctlServer) handleConn(c net.Conn) {
	start := time.Now()
	_ = c.SetDeadline(start.Add(defaultCtlTimeout))
	var req ctlRequest
	if err := json.NewDecoder(c).Decode(&req); err != nil {
		s.logRequest("ctl: decode error (%s): %v", time.Since(start).Round(time.Microsecond), err)
		_ = json.NewEncoder(c).Encode(ctlResponse{
			OK:    false,
			Error: fmt.Sprintf("invalid request: %v", err),
		})
		return
	}

	resp := s.dispatch(req)
	if resp.OK {
		s.logRequest("ctl: %s ok (%s)", req.Command, time.Since(start).Round(time.Microsecond))
	} else {
		s.logRequest("ctl: %s err=%q (%s)", req.Command, resp.Error, time.Since(start).Round(time.Microsecond))
	}
	_ = json.NewEncoder(c).Encode(resp)
}

func (s *ctlServer) dispatch(req ctlRequest) ctlResponse {
	if req.PID != 0 && req.PID != os.Getpid() {
		return ctlResponse{Error: "preview process changed"}
	}
	cmd := strings.ToLower(strings.TrimSpace(req.Command))
	switch cmd {
	case "ping":
		commands := []string{"status", "select", "scheme", "reload", "screenshot"}
		if win, ok := s.target.(*liveWindow); ok && win.standalone {
			commands = append(commands, "close")
		}
		return ctlResponse{OK: true, PID: os.Getpid(), Protocol: 1, Commands: commands}
	case "close":
		win, ok := s.target.(*liveWindow)
		if !ok || !win.standalone {
			return ctlResponse{Error: "close requires a standalone show window"}
		}
		if err := win.closeWindow(); err != nil {
			return ctlResponse{Error: err.Error()}
		}
		return ctlResponse{OK: true, PID: os.Getpid()}
	case "status":
		resp := s.target.ctlStatus()
		resp.OK = true
		return resp
	case "select":
		resp, err := s.target.ctlSelect(req.Arg)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "scheme":
		resp, err := s.target.ctlScheme(req.Arg)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "reload":
		resp, err := s.target.ctlReload()
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "screenshot":
		resp, err := s.target.ctlScreenshot(req.Arg)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "tile_upsert":
		tt, ok := s.target.(ctlTileTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "tile_upsert not supported by this window"}
		}
		var tile GalleryTile
		if req.Tile != nil {
			tile = *req.Tile
		} else if strings.TrimSpace(req.Arg) != "" {
			if err := json.Unmarshal([]byte(req.Arg), &tile); err != nil {
				return ctlResponse{OK: false, Error: fmt.Sprintf("invalid tile JSON: %v", err)}
			}
		} else {
			return ctlResponse{OK: false, Error: "tile_upsert requires a tile payload"}
		}
		resp, err := tt.ctlTileUpsert(tile)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "tile_upsert_batch":
		tt, ok := s.target.(ctlTileTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "tile_upsert_batch not supported by this window"}
		}
		tiles := req.Tiles
		if len(tiles) == 0 && strings.TrimSpace(req.Arg) != "" {
			parsed, err := parseTilesJSONL(strings.NewReader(req.Arg))
			if err != nil {
				return ctlResponse{OK: false, Error: fmt.Sprintf("invalid batch tile JSON: %v", err)}
			}
			tiles = parsed
		}
		if len(tiles) == 0 {
			return ctlResponse{OK: false, Error: "tile_upsert_batch requires at least one tile"}
		}
		if bt, ok := s.target.(ctlBatchTileTarget); ok {
			resp, err := bt.ctlTileUpsertBatch(tiles)
			if err != nil {
				return ctlResponse{OK: false, Error: err.Error()}
			}
			resp.OK = true
			return resp
		}
		for _, tile := range tiles {
			if _, err := tt.ctlTileUpsert(tile); err != nil {
				return ctlResponse{OK: false, Error: err.Error()}
			}
		}
		return ctlResponse{OK: true, PID: os.Getpid(), UpsertedCount: len(tiles)}
	case "tile_remove":
		tt, ok := s.target.(ctlTileTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "tile_remove not supported by this window"}
		}
		tileID := strings.TrimSpace(req.Arg)
		if tileID == "" && req.Tile != nil {
			tileID = strings.TrimSpace(req.Tile.TileID)
		}
		if tileID == "" {
			return ctlResponse{OK: false, Error: "tile_remove requires a tile_id"}
		}
		resp, err := tt.ctlTileRemove(tileID)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "tile_remove_prefix":
		bt, ok := s.target.(ctlBatchTileTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "tile_remove_prefix not supported by this window"}
		}
		prefix := strings.TrimSpace(req.Prefix)
		if prefix == "" {
			prefix = strings.TrimSpace(req.Arg)
		}
		if prefix == "" {
			return ctlResponse{OK: false, Error: "tile_remove_prefix requires a prefix"}
		}
		resp, err := bt.ctlTileRemovePrefix(prefix)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "tiles":
		tt, ok := s.target.(ctlTileTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "tiles not supported by this window"}
		}
		resp := tt.ctlTiles()
		resp.OK = true
		return resp
	case "annotations":
		at, ok := s.target.(ctlAnnotationTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "annotations not supported by this window"}
		}
		resp := at.ctlAnnotations()
		resp.OK = true
		return resp
	case "annotate":
		at, ok := s.target.(ctlAnnotationTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "annotate not supported by this window"}
		}
		var ann HumanAnnotation
		if req.Annotation != nil {
			ann = *req.Annotation
		} else if arg := strings.TrimSpace(req.Arg); arg != "" {
			if strings.HasPrefix(arg, "{") {
				if err := json.Unmarshal([]byte(arg), &ann); err != nil {
					return ctlResponse{OK: false, Error: fmt.Sprintf("invalid annotation JSON: %v", err)}
				}
			} else {
				ann.Note = arg
			}
		} else {
			return ctlResponse{OK: false, Error: "annotate requires an annotation payload or note"}
		}
		resp, err := at.ctlAnnotate(ann)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "clear_annotations":
		at, ok := s.target.(ctlAnnotationTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "clear_annotations not supported by this window"}
		}
		resp, err := at.ctlClearAnnotations()
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "cursor_update":
		ct, ok := s.target.(ctlCursorTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "cursor_update not supported by this window"}
		}
		var cursor GhostCursor
		if req.Cursor != nil {
			cursor = *req.Cursor
		} else if strings.TrimSpace(req.Arg) != "" {
			if err := json.Unmarshal([]byte(req.Arg), &cursor); err != nil {
				return ctlResponse{OK: false, Error: fmt.Sprintf("invalid cursor JSON: %v", err)}
			}
		} else {
			return ctlResponse{OK: false, Error: "cursor_update requires a cursor payload"}
		}
		resp, err := ct.ctlCursorUpdate(cursor)
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "cursor_clear":
		ct, ok := s.target.(ctlCursorTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "cursor_clear not supported by this window"}
		}
		resp, err := ct.ctlCursorClear(strings.TrimSpace(req.Arg))
		if err != nil {
			return ctlResponse{OK: false, Error: err.Error()}
		}
		resp.OK = true
		return resp
	case "cursors":
		ct, ok := s.target.(ctlCursorTarget)
		if !ok {
			return ctlResponse{OK: false, Error: "cursors not supported by this window"}
		}
		resp := ct.ctlCursors()
		resp.OK = true
		return resp
	default:
		return ctlResponse{
			OK:    false,
			Error: fmt.Sprintf("unknown ctl command %q (valid: ping, select, scheme, reload, screenshot, status, tile_upsert, tile_upsert_batch, tile_remove, tile_remove_prefix, tiles, annotations, annotate, clear_annotations, cursor_update, cursor_clear, cursors)", req.Command),
		}
	}
}

func (s *ctlServer) Close() error {
	var retErr error
	s.closeOnce.Do(func() {
		retErr = s.ln.Close()
		s.wg.Wait()
		if s.hasStat {
			removeOwnedSocket(s.socketPath, s.sockDev, s.sockIno)
		}
		if s.updateLatest {
			removeSocketSymlink(s.latestPath, s.socketPath)
			removeSocketSymlink(s.latestGalleryPath, s.socketPath)
		}
	})
	return retErr
}

func isTransientCtlErr(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) {
		return true
	}
	// On Darwin, writing to a Unix stream socket whose peer closed concurrently
	// with or right after accept can return ENOTCONN instead of EPIPE/ECONNRESET.
	return errors.Is(err, syscall.ECONNRESET) ||
		errors.Is(err, syscall.EPIPE) ||
		errors.Is(err, syscall.EAGAIN) ||
		errors.Is(err, syscall.ECONNREFUSED) ||
		errors.Is(err, syscall.ENOTCONN)
}

func sendCtlRequest(socketPath string, req ctlRequest) (ctlResponse, error) {
	return sendCtlRequestWithTimeout(socketPath, req, defaultCtlTimeout)
}

// sendCtlRequestWithTimeout sends a single ctl request over a Unix socket with
// an overall timeout and exponential-backoff retries on transient dial/EOF errors.
func sendCtlRequestWithTimeout(socketPath string, req ctlRequest, timeout time.Duration) (ctlResponse, error) {
	if socketPath == "" {
		socketPath = latestCtlSocketPath()
	}
	if timeout <= 0 {
		timeout = defaultCtlTimeout
	}
	deadline := time.Now().Add(timeout)

	const maxAttempts = 4
	backoff := 25 * time.Millisecond
	var lastErr error

	for attempt := 0; attempt < maxAttempts; attempt++ {
		rem := time.Until(deadline)
		if rem <= 0 {
			if lastErr != nil {
				return ctlResponse{}, lastErr
			}
			return ctlResponse{}, fmt.Errorf("ctl: timeout connecting to %s", socketPath)
		}

		dialTimeout := defaultCtlDialTimout
		if rem < dialTimeout {
			dialTimeout = rem
		}
		conn, err := net.DialTimeout("unix", socketPath, dialTimeout)
		if err != nil {
			lastErr = fmt.Errorf("ctl: connect %s: %w", socketPath, err)
			if !isTransientCtlErr(err) || attempt == maxAttempts-1 {
				return ctlResponse{}, lastErr
			}
			sleep := backoff
			if r := time.Until(deadline); r <= 0 {
				return ctlResponse{}, lastErr
			} else if sleep > r {
				sleep = r
			}
			time.Sleep(sleep)
			backoff *= 2
			continue
		}

		_ = conn.SetDeadline(deadline)
		if err := json.NewEncoder(conn).Encode(req); err != nil {
			_ = conn.Close()
			lastErr = fmt.Errorf("ctl: send request: %w", err)
			if !isTransientCtlErr(err) || attempt == maxAttempts-1 {
				return ctlResponse{}, lastErr
			}
			sleep := backoff
			if r := time.Until(deadline); r <= 0 {
				return ctlResponse{}, lastErr
			} else if sleep > r {
				sleep = r
			}
			time.Sleep(sleep)
			backoff *= 2
			continue
		}

		var resp ctlResponse
		err = json.NewDecoder(conn).Decode(&resp)
		_ = conn.Close()
		if err != nil {
			lastErr = fmt.Errorf("ctl: read response: %w", err)
			if !isTransientCtlErr(err) || attempt == maxAttempts-1 {
				return ctlResponse{}, lastErr
			}
			sleep := backoff
			if r := time.Until(deadline); r <= 0 {
				return ctlResponse{}, lastErr
			} else if sleep > r {
				sleep = r
			}
			time.Sleep(sleep)
			backoff *= 2
			continue
		}
		return resp, nil
	}
	return ctlResponse{}, lastErr
}

func ctlPing(socketPath string, timeout time.Duration) (ctlResponse, error) {
	if socketPath == "" {
		socketPath = latestCtlSocketPath()
	}
	if timeout <= 0 {
		timeout = 2 * time.Second
	}
	return sendCtlRequestWithTimeout(socketPath, ctlRequest{Command: "ping"}, timeout)
}

func ctlTileUpsert(socketPath string, tile GalleryTile) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tile_upsert",
		Tile:    &tile,
	})
}

func ctlTileUpsertBatch(socketPath string, tiles []GalleryTile) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tile_upsert_batch",
		Tiles:   tiles,
	})
}

// parseTilesJSONL parses newline-delimited GalleryTile JSON objects or a JSON
// array of GalleryTile objects from r.
func parseTilesJSONL(r io.Reader) ([]GalleryTile, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, fmt.Errorf("read tiles: %w", err)
	}
	trimmed := bytes.TrimSpace(data)
	if len(trimmed) == 0 {
		return nil, nil
	}
	if trimmed[0] == '[' {
		var tiles []GalleryTile
		if err := json.Unmarshal(trimmed, &tiles); err != nil {
			return nil, fmt.Errorf("decode tile array: %w", err)
		}
		return tiles, nil
	}
	var tiles []GalleryTile
	sc := bufio.NewScanner(bytes.NewReader(trimmed))
	sc.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	lineNo := 0
	for sc.Scan() {
		lineNo++
		line := strings.TrimSpace(sc.Text())
		if line == "" {
			continue
		}
		var t GalleryTile
		if err := json.Unmarshal([]byte(line), &t); err != nil {
			return nil, fmt.Errorf("decode tile line %d: %w", lineNo, err)
		}
		tiles = append(tiles, t)
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("scan tiles: %w", err)
	}
	return tiles, nil
}

func ctlTileRemove(socketPath, tileID string) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tile_remove",
		Arg:     tileID,
	})
}

func ctlTileRemovePrefix(socketPath, prefix string) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tile_remove_prefix",
		Prefix:  prefix,
	})
}

func ctlTiles(socketPath string) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tiles",
	})
}

func ctlAnnotations(socketPath string) (ctlResponse, error) {
	if socketPath == "" {
		socketPath = defaultGallerySocket()
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "annotations",
	})
}

func ctlAnnotate(socketPath string, ann HumanAnnotation) (ctlResponse, error) {
	if socketPath == "" {
		socketPath = defaultGallerySocket()
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command:    "annotate",
		Annotation: &ann,
	})
}

func ctlClearAnnotations(socketPath string) (ctlResponse, error) {
	if socketPath == "" {
		socketPath = defaultGallerySocket()
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "clear_annotations",
	})
}

func ctlCursorUpdate(socketPath string, c GhostCursor) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "cursor_update",
		Cursor:  &c,
	})
}

func ctlCursorClear(socketPath, agentID string) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "cursor_clear",
		Arg:     agentID,
	})
}

func ctlCursors(socketPath string) (ctlResponse, error) {
	if socketPath == "" {
		var err error
		if socketPath, err = gallerySocket(); err != nil {
			return ctlResponse{}, err
		}
	}
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "cursors",
	})
}

// tileFilter filters gallery tiles by search query, agent ID, and update time.
type tileFilter struct {
	Query string
	Agent string
	Since time.Time
}

// filterGalleryTiles returns tiles matching all non-zero criteria in f.
func filterGalleryTiles(tiles []GalleryTile, f tileFilter) []GalleryTile {
	q := strings.ToLower(strings.TrimSpace(f.Query))
	agent := strings.TrimSpace(f.Agent)
	if q == "" && agent == "" && f.Since.IsZero() {
		out := make([]GalleryTile, len(tiles))
		copy(out, tiles)
		return out
	}
	out := make([]GalleryTile, 0, len(tiles))
	for _, t := range tiles {
		if agent != "" && !strings.EqualFold(strings.TrimSpace(t.AgentID), agent) {
			continue
		}
		if !f.Since.IsZero() && t.UpdatedAt.Before(f.Since) {
			continue
		}
		if q != "" {
			hay := strings.ToLower(strings.Join([]string{
				t.TileID,
				t.AgentID,
				t.Component,
				t.PreviewName,
				t.File,
				t.ErrorSummary,
			}, "\x00"))
			if !strings.Contains(hay, q) {
				continue
			}
		}
		out = append(out, t)
	}
	return out
}

// ctlHelp returns usage text for `swiftpreview ctl` or a specific subcommand.
func ctlHelp(cmd string) string {
	switch strings.ToLower(strings.TrimSpace(cmd)) {
	case "ping":
		return "Usage: swiftpreview ctl [-socket path] [-timeout dur] ping\nCheck whether the target swiftpreview window or gallery is responsive without touching UI state."
	case "status":
		return "Usage: swiftpreview ctl [-socket path] status\nReturn JSON status (pid, selected_index, selected_name, dark_mode, files, previews, tiles)."
	case "select":
		return "Usage: swiftpreview ctl [-socket path] select <index|name|tile_id|all>\nSelect a preview or gallery tile by 0-based index or case-insensitive name."
	case "scheme":
		return "Usage: swiftpreview ctl [-socket path] scheme <dark|light>\nSwitch the running window's color scheme."
	case "reload":
		return "Usage: swiftpreview ctl [-socket path] reload\nTrigger an immediate recompile/refresh in the running window."
	case "screenshot":
		return "Usage: swiftpreview ctl [-socket path] screenshot <out.png>\nCapture a PNG screenshot of the running window."
	case "tiles":
		return "Usage: swiftpreview ctl [-socket path] tiles [-q query] [-agent id] [-since dur]\nList tiles in the running gallery, optionally filtered by query, agent, or age."
	case "tile-upsert", "tile_upsert":
		return "Usage: swiftpreview ctl [-socket path] tile-upsert '<json>'\nInsert or update a gallery tile. Response includes tile_id and tile_action (inserted or updated)."
	case "tile-upsert-batch", "tile_upsert_batch":
		return "Usage: swiftpreview ctl [-socket path] tile-upsert-batch < tiles.jsonl\nInsert or update multiple gallery tiles from JSONL or a JSON array."
	case "tile-remove", "tile_remove":
		return "Usage: swiftpreview ctl [-socket path] tile-remove [-prefix p] <tile_id>\nRemove one tile by ID or all tiles matching -prefix."
	case "cursor", "cursor_update":
		return "Usage: swiftpreview ctl [-socket path] cursor [-clear [agent_id]] | <agent_id> <tile_id> <x> <y> [action] [label]\nUpdate a multiplayer ghost cursor or clear active cursors."
	case "cursors":
		return "Usage: swiftpreview ctl [-socket path] cursors\nList non-expired ghost cursors in the running gallery."
	case "annotations":
		return "Usage: swiftpreview ctl [-socket path] annotations\nList human annotations recorded on the running window or gallery."
	case "annotate":
		return "Usage: swiftpreview ctl [-socket path] annotate '<json|note>'\nAdd an annotation to the running window or gallery."
	case "clear-annotations", "clear_annotations":
		return "Usage: swiftpreview ctl [-socket path] clear-annotations\nClear all recorded annotations."
	default:
		return strings.Join([]string{
			"Usage: swiftpreview ctl [-socket path] [-timeout dur] <command> [args]",
			"",
			"Commands:",
			"  ping               Fast liveness check (returns pid)",
			"  status             Window/gallery status snapshot (files, previews, selection)",
			"  select             Select preview or tile by index or name",
			"  scheme             Switch dark or light appearance",
			"  reload             Trigger recompile/refresh",
			"  screenshot         Save window screenshot PNG",
			"  tiles              List gallery tiles (supports -q, -agent, -since)",
			"  tile-upsert        Insert or update a gallery tile from JSON",
			"  tile-upsert-batch  Batch upsert gallery tiles from JSONL",
			"  tile-remove        Remove a tile by ID or -prefix",
			"  cursor             Update a ghost cursor (or -clear [agent_id])",
			"  cursors            List active ghost cursors",
			"  annotations        List human annotations",
			"  annotate           Add a human annotation",
			"  clear-annotations  Clear all human annotations",
			"",
			"Environment:",
			"  SWIFTPREVIEW_GALLERY  Target gallery name or Unix socket path",
			"  SWIFTPREVIEW_CTL_LOG  Set to 1 on server to log ctl requests",
		}, "\n")
	}
}

// parseCtlCursorArgs parses positional arguments for `swiftpreview ctl cursor`:
// <agent_id> <tile_id> <x> <y> [action] [label...].
func parseCtlCursorArgs(args []string) (GhostCursor, error) {
	if len(args) < 4 {
		return GhostCursor{}, fmt.Errorf("ctl cursor: usage: <agent_id> <tile_id> <x> <y> [action] [label]")
	}
	x, err := strconv.ParseFloat(args[2], 64)
	if err != nil {
		return GhostCursor{}, fmt.Errorf("ctl cursor: invalid x %q: %w", args[2], err)
	}
	y, err := strconv.ParseFloat(args[3], 64)
	if err != nil {
		return GhostCursor{}, fmt.Errorf("ctl cursor: invalid y %q: %w", args[3], err)
	}
	c := GhostCursor{
		AgentID: strings.TrimSpace(args[0]),
		TileID:  strings.TrimSpace(args[1]),
		X:       x,
		Y:       y,
	}
	if len(args) >= 5 {
		c.Action = strings.TrimSpace(args[4])
	}
	if len(args) >= 6 {
		c.Label = strings.TrimSpace(strings.Join(args[5:], " "))
	}
	if c.AgentID == "" {
		return GhostCursor{}, fmt.Errorf("ctl cursor: agent_id is required")
	}
	if err := validateAgentID(c.AgentID); err != nil {
		return GhostCursor{}, fmt.Errorf("ctl cursor: %w", err)
	}
	return c, nil
}
