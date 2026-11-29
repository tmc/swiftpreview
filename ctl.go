//go:build darwin && arm64

package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

type ctlRequest struct {
	Command    string           `json:"command"`
	Arg        string           `json:"arg,omitempty"`
	Tile       *GalleryTile     `json:"tile,omitempty"`
	Annotation *HumanAnnotation `json:"annotation,omitempty"`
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

func defaultCtlSocketPath() string {
	return filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-ctl-%d.sock", os.Getpid()))
}

func latestCtlSocketPath() string {
	return filepath.Join(os.TempDir(), "swiftpreview-ctl-latest.sock")
}

type ctlServer struct {
	socketPath   string
	latestPath   string
	updateLatest bool
	ln           net.Listener
	target       ctlTarget
	closeOnce    sync.Once
	wg           sync.WaitGroup
}

func startCtlServer(socketPath string, updateLatest bool, target ctlTarget) (*ctlServer, error) {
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

	if updateLatest {
		tmpLink := fmt.Sprintf("%s.%d.tmp", s.latestPath, os.Getpid())
		_ = os.Remove(tmpLink)
		if err := os.Symlink(socketPath, tmpLink); err == nil {
			_ = os.Rename(tmpLink, s.latestPath)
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
	default:
		return ctlResponse{
			OK:    false,
			Error: fmt.Sprintf("unknown ctl command %q (valid: select, scheme, reload, screenshot, status, tile_upsert, tile_remove, tiles, annotations, annotate, clear_annotations)", req.Command),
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
			if target, err := os.Readlink(s.latestPath); err == nil && target == s.socketPath {
				_ = os.Remove(s.latestPath)
			}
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
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tile_upsert",
		Tile:    &tile,
	})
}

func ctlTileRemove(socketPath, tileID string) (ctlResponse, error) {
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tile_remove",
		Arg:     tileID,
	})
}

func ctlTiles(socketPath string) (ctlResponse, error) {
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "tiles",
	})
}

func ctlAnnotations(socketPath string) (ctlResponse, error) {
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "annotations",
	})
}

func ctlAnnotate(socketPath string, ann HumanAnnotation) (ctlResponse, error) {
	return sendCtlRequest(socketPath, ctlRequest{
		Command:    "annotate",
		Annotation: &ann,
	})
}

func ctlClearAnnotations(socketPath string) (ctlResponse, error) {
	return sendCtlRequest(socketPath, ctlRequest{
		Command: "clear_annotations",
	})
}
