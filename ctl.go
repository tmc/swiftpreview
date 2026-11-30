//go:build darwin && arm64

package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
)

type ctlRequest struct {
	Command    string           `json:"command"`
	Arg        string           `json:"arg,omitempty"`
	Tile       *GalleryTile     `json:"tile,omitempty"`
	Annotation *HumanAnnotation `json:"annotation,omitempty"`
	Cursor     *GhostCursor     `json:"cursor,omitempty"`
}

type ctlPreviewInfo struct {
	Index    int    `json:"index"`
	Name     string `json:"name"`
	Location string `json:"location,omitempty"`
}

type ctlResponse struct {
	OK            bool              `json:"ok"`
	Error         string            `json:"error,omitempty"`
	PID           int               `json:"pid,omitempty"`
	SelectedIndex int               `json:"selected_index"`
	SelectedName  string            `json:"selected_name,omitempty"`
	DarkMode      bool              `json:"dark_mode"`
	PNGPath       string            `json:"png_path,omitempty"`
	Previews      []ctlPreviewInfo  `json:"previews,omitempty"`
	Tiles         []GalleryTile     `json:"tiles,omitempty"`
	Annotations   []HumanAnnotation `json:"annotations,omitempty"`
	Cursors       []GhostCursor     `json:"cursors,omitempty"`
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

type ctlAnnotationTarget interface {
	ctlAnnotations() ctlResponse
	ctlAnnotate(ann HumanAnnotation) (ctlResponse, error)
	ctlClearAnnotations() (ctlResponse, error)
}

type ctlCursorTarget interface {
	ctlCursorUpdate(c GhostCursor) (ctlResponse, error)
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

// gallerySocket resolves the socket of the running gallery for tile and
// cursor commands, checking SWIFTPREVIEW_GALLERY and then the gallery
// symlink. Unlike defaultGallerySocket it never falls back to a preview
// window's socket, which cannot serve tiles.
func gallerySocket() (string, error) {
	if env := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_GALLERY")); env != "" {
		return env, nil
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
		return env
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

type ctlServer struct {
	socketPath        string
	latestPath        string
	latestGalleryPath string
	updateLatest      bool
	ln                net.Listener
	target            ctlTarget
	closeOnce         sync.Once
	wg                sync.WaitGroup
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
	if err := os.Chmod(socketPath, 0o600); err != nil {
		_ = ln.Close()
		_ = os.Remove(socketPath)
		return nil, fmt.Errorf("ctl: chmod %s: %w", socketPath, err)
	}

	s := &ctlServer{
		socketPath:   socketPath,
		latestPath:   latestCtlSocketPath(),
		updateLatest: updateLatest,
		ln:           ln,
		target:       target,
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
	_ = c.SetDeadline(time.Now().Add(30 * time.Second))
	var req ctlRequest
	if err := json.NewDecoder(c).Decode(&req); err != nil {
		_ = json.NewEncoder(c).Encode(ctlResponse{
			OK:    false,
			Error: fmt.Sprintf("invalid request: %v", err),
		})
		return
	}

	resp := s.dispatch(req)
	_ = json.NewEncoder(c).Encode(resp)
}

func (s *ctlServer) dispatch(req ctlRequest) ctlResponse {
	cmd := strings.ToLower(strings.TrimSpace(req.Command))
	switch cmd {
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
			Error: fmt.Sprintf("unknown ctl command %q (valid: select, scheme, reload, screenshot, status, tile_upsert, tile_remove, tiles, annotations, annotate, clear_annotations, cursor_update, cursors)", req.Command),
		}
	}
}

func (s *ctlServer) Close() error {
	var retErr error
	s.closeOnce.Do(func() {
		retErr = s.ln.Close()
		s.wg.Wait()
		_ = os.Remove(s.socketPath)
		if s.updateLatest {
			removeSocketSymlink(s.latestPath, s.socketPath)
			removeSocketSymlink(s.latestGalleryPath, s.socketPath)
		}
	})
	return retErr
}

func sendCtlRequest(socketPath string, req ctlRequest) (ctlResponse, error) {
	if socketPath == "" {
		socketPath = latestCtlSocketPath()
	}
	conn, err := net.DialTimeout("unix", socketPath, 5*time.Second)
	if err != nil {
		return ctlResponse{}, fmt.Errorf("ctl: connect %s: %w", socketPath, err)
	}
	defer conn.Close()

	_ = conn.SetDeadline(time.Now().Add(30 * time.Second))
	if err := json.NewEncoder(conn).Encode(req); err != nil {
		return ctlResponse{}, fmt.Errorf("ctl: send request: %w", err)
	}

	var resp ctlResponse
	if err := json.NewDecoder(conn).Decode(&resp); err != nil {
		return ctlResponse{}, fmt.Errorf("ctl: read response: %w", err)
	}
	return resp, nil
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
	return c, nil
}
