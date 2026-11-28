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
