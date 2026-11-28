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
	Command string `json:"command"`
	Arg     string `json:"arg,omitempty"`
}

type ctlPreviewInfo struct {
	Index    int    `json:"index"`
	Name     string `json:"name"`
	Location string `json:"location,omitempty"`
}

type ctlResponse struct {
	OK            bool             `json:"ok"`
	Error         string           `json:"error,omitempty"`
	PID           int              `json:"pid,omitempty"`
	SelectedIndex int              `json:"selected_index"`
	SelectedName  string           `json:"selected_name,omitempty"`
	DarkMode      bool             `json:"dark_mode"`
	PNGPath       string           `json:"png_path,omitempty"`
	Previews      []ctlPreviewInfo `json:"previews,omitempty"`
}

type ctlTarget interface {
	ctlStatus() ctlResponse
	ctlSelect(arg string) (ctlResponse, error)
	ctlScheme(arg string) (ctlResponse, error)
	ctlReload() (ctlResponse, error)
	ctlScreenshot(outPath string) (ctlResponse, error)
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
	default:
		return ctlResponse{
			OK:    false,
			Error: fmt.Sprintf("unknown ctl command %q (valid: select, scheme, reload, screenshot, status)", req.Command),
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
