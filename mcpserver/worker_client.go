//go:build darwin && arm64

package mcpserver

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"strings"
	"sync"
	"time"

	ui "github.com/tmc/swiftui"
)

type workerActionReq struct {
	Kind       string  `json:"kind"`
	Label      string  `json:"label,omitempty"`
	X          float64 `json:"x,omitempty"`
	Y          float64 `json:"y,omitempty"`
	ToX        float64 `json:"to_x,omitempty"`
	ToY        float64 `json:"to_y,omitempty"`
	DurationMS int64   `json:"duration_ms,omitempty"`
	OutPath    string  `json:"out_path,omitempty"`
}

type workerReq struct {
	Op                       string            `json:"op"`
	DylibPath                string            `json:"dylib_path,omitempty"`
	Index                    int               `json:"index,omitempty"`
	OutPath                  string            `json:"out_path,omitempty"`
	Width                    float64           `json:"width,omitempty"`
	Height                   float64           `json:"height,omitempty"`
	Scale                    float64           `json:"scale,omitempty"`
	Fit                      bool              `json:"fit,omitempty"`
	ColorScheme              string            `json:"color_scheme,omitempty"`
	Renderer                 string            `json:"renderer,omitempty"`
	ColorSpace               string            `json:"color_space,omitempty"`
	CaptureMode              string            `json:"capture_mode,omitempty"`
	IncludeWindowChrome      bool              `json:"include_window_chrome,omitempty"`
	SettleMS                 int64             `json:"settle_ms,omitempty"`
	DisableAnimations        bool              `json:"disable_animations,omitempty"`
	InactiveWindow           bool              `json:"inactive_window,omitempty"`
	WaitMS                   int64             `json:"wait_ms,omitempty"`
	FramesMS                 []int64           `json:"frames_ms,omitempty"`
	Actions                  []workerActionReq `json:"actions,omitempty"`
	IncludeAccessibilityTree bool              `json:"include_accessibility_tree,omitempty"`
	IncludeViewHierarchy     bool              `json:"include_view_hierarchy,omitempty"`
	AccessibilityMode        bool              `json:"accessibility_mode,omitempty"`
	ProfileGraph             bool              `json:"profile_graph,omitempty"`
}

type workerFrameResp struct {
	OffsetMS           int64                  `json:"offset_ms,omitempty"`
	RequestedOffsetMS  int64                  `json:"requested_offset_ms,omitempty"`
	ActualOffsetMS     int64                  `json:"actual_offset_ms,omitempty"`
	Settled            bool                   `json:"settled,omitempty"`
	PNGPath            string                 `json:"png_path"`
	Width              float64                `json:"width"`
	Height             float64                `json:"height"`
	FittingWidth       float64                `json:"fitting_width,omitempty"`
	FittingHeight      float64                `json:"fitting_height,omitempty"`
	PixelWidth         int                    `json:"pixel_width,omitempty"`
	PixelHeight        int                    `json:"pixel_height,omitempty"`
	ColorSpace         string                 `json:"color_space,omitempty"`
	AccessibilityTree  string                 `json:"accessibility_tree,omitempty"`
	AccessibilityNodes []ui.AccessibilityNode `json:"accessibility_nodes,omitempty"`
	ViewHierarchy      string                 `json:"view_hierarchy,omitempty"`
	GraphProfile       *ui.GraphProfile       `json:"graph_profile,omitempty"`
}

type workerResp struct {
	OK                 bool                   `json:"ok"`
	Error              string                 `json:"error,omitempty"`
	Width              float64                `json:"width,omitempty"`
	Height             float64                `json:"height,omitempty"`
	FittingWidth       float64                `json:"fitting_width,omitempty"`
	FittingHeight      float64                `json:"fitting_height,omitempty"`
	RequestedOffsetMS  int64                  `json:"requested_offset_ms,omitempty"`
	ActualOffsetMS     int64                  `json:"actual_offset_ms,omitempty"`
	Settled            bool                   `json:"settled,omitempty"`
	PixelWidth         int                    `json:"pixel_width,omitempty"`
	PixelHeight        int                    `json:"pixel_height,omitempty"`
	ColorSpace         string                 `json:"color_space,omitempty"`
	AccessibilityTree  string                 `json:"accessibility_tree,omitempty"`
	AccessibilityNodes []ui.AccessibilityNode `json:"accessibility_nodes,omitempty"`
	ViewHierarchy      string                 `json:"view_hierarchy,omitempty"`
	GraphProfile       *ui.GraphProfile       `json:"graph_profile,omitempty"`
	Frames             []workerFrameResp      `json:"frames,omitempty"`
	Previews           []PreviewInfo          `json:"previews,omitempty"`
	LoadedDylibs       int                    `json:"loaded_dylibs,omitempty"`
	Recycle            bool                   `json:"recycle,omitempty"`
}

const defaultWorkerMaxDylibs = 16

var errWorkerUnsupported = errors.New("worker subcommand unsupported")

// persistentWorker manages one warm crash-isolated `<exe> _worker` child
// process communicating over NDJSON stdin/stdout. If the child crashes
// (e.g., SIGTRAP from SwiftUI/Charts), the crash is reported cleanly and the
// next call transparently starts a fresh worker. Because Swift dylibs cannot
// be safely dlclose'd on macOS, the worker is recycled cleanly once it has
// loaded maxDylibs unique dylibs.
type persistentWorker struct {
	exe       string
	maxDylibs int

	mu           sync.Mutex
	cmd          *exec.Cmd
	stdin        io.WriteCloser
	stdout       *bufio.Reader
	stderrBuf    *lockedBuffer
	loadedDylibs map[string]struct{}
	recycles     int
	unsupported  bool
}

type lockedBuffer struct {
	mu  sync.Mutex
	buf bytes.Buffer
}

func (b *lockedBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	const maxBytes = 64 * 1024
	if b.buf.Len()+len(p) > maxBytes {
		b.buf.Reset()
	}
	return b.buf.Write(p)
}

func (b *lockedBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return strings.TrimSpace(b.buf.String())
}

func (b *lockedBuffer) Reset() {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.buf.Reset()
}

func newPersistentWorker(exe string) *persistentWorker {
	return &persistentWorker{
		exe:          exe,
		maxDylibs:    defaultWorkerMaxDylibs,
		loadedDylibs: make(map[string]struct{}),
	}
}

func (w *persistentWorker) ensureStartedLocked() error {
	if w.unsupported {
		return errWorkerUnsupported
	}
	if w.cmd != nil {
		return nil
	}
	cmd := exec.Command(w.exe, "_worker")
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return fmt.Errorf("worker stdin pipe: %w", err)
	}
	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		return fmt.Errorf("worker stdout pipe: %w", err)
	}
	stderrBuf := &lockedBuffer{}
	cmd.Stderr = stderrBuf

	if err := cmd.Start(); err != nil {
		_ = stdin.Close()
		return fmt.Errorf("start _worker: %w", err)
	}

	w.cmd = cmd
	w.stdin = stdin
	w.stdout = bufio.NewReaderSize(stdoutPipe, 64*1024)
	w.stderrBuf = stderrBuf
	return nil
}

func (w *persistentWorker) resetLocked() (waitErr error, stderrTail string) {
	if w.stderrBuf != nil {
		stderrTail = w.stderrBuf.String()
	}
	if w.stdin != nil {
		_ = w.stdin.Close()
		w.stdin = nil
	}
	if w.cmd != nil {
		if w.cmd.Process != nil {
			_ = w.cmd.Process.Kill()
		}
		waitErr = w.cmd.Wait()
		w.cmd = nil
	}
	w.stdout = nil
	clear(w.loadedDylibs)
	if w.stderrBuf != nil {
		if s := w.stderrBuf.String(); s != "" {
			stderrTail = s
		}
		w.stderrBuf = nil
	}
	return waitErr, stderrTail
}

func isWorkerUnsupportedStderr(stderrTail string) bool {
	return strings.Contains(stderrTail, `unknown command "_worker"`) ||
		strings.Contains(stderrTail, `unexpected command _worker`)
}

// Call sends one NDJSON request to the warm worker and waits for its NDJSON
// response. On crash or timeout, the worker is terminated and reset so the
// next Call starts a fresh worker cleanly.
func (w *persistentWorker) Call(ctx context.Context, req workerReq) (workerResp, error) {
	w.mu.Lock()
	defer w.mu.Unlock()

	if w.cmd != nil && req.DylibPath != "" && w.maxDylibs > 0 {
		if _, loaded := w.loadedDylibs[req.DylibPath]; !loaded && len(w.loadedDylibs) >= w.maxDylibs {
			w.closeLocked()
			w.recycles++
		}
	}

	if err := w.ensureStartedLocked(); err != nil {
		return workerResp{}, err
	}
	w.stderrBuf.Reset()

	payload, err := json.Marshal(req)
	if err != nil {
		return workerResp{}, fmt.Errorf("marshal worker request: %w", err)
	}
	payload = append(payload, '\n')

	if _, err := w.stdin.Write(payload); err != nil {
		waitErr, stderrTail := w.resetLocked()
		if isWorkerUnsupportedStderr(stderrTail) {
			w.unsupported = true
			return workerResp{}, errWorkerUnsupported
		}
		return workerResp{}, formatPersistentWorkerCrash(err, waitErr, stderrTail)
	}

	type readResult struct {
		line []byte
		err  error
	}
	ch := make(chan readResult, 1)
	reader := w.stdout
	go func() {
		line, rErr := reader.ReadBytes('\n')
		ch <- readResult{line: line, err: rErr}
	}()

	select {
	case <-ctx.Done():
		_, stderrTail := w.resetLocked()
		if stderrTail != "" {
			return workerResp{}, fmt.Errorf("worker timed out (%v): %s", ctx.Err(), stderrTail)
		}
		return workerResp{}, fmt.Errorf("worker timed out: %w", ctx.Err())
	case res := <-ch:
		if res.err != nil {
			// Give a brief moment for the process to finish exiting so Wait captures the signal.
			time.Sleep(15 * time.Millisecond)
			waitErr, stderrTail := w.resetLocked()
			if isWorkerUnsupportedStderr(stderrTail) {
				w.unsupported = true
				return workerResp{}, errWorkerUnsupported
			}
			return workerResp{}, formatPersistentWorkerCrash(res.err, waitErr, stderrTail)
		}
		var resp workerResp
		if err := json.Unmarshal(bytes.TrimSpace(res.line), &resp); err != nil {
			_, stderrTail := w.resetLocked()
			return workerResp{}, fmt.Errorf("decode worker response: %w (stderr: %s)", err, stderrTail)
		}
		if !resp.OK {
			if resp.Error != "" {
				return resp, errors.New(resp.Error)
			}
			return resp, errors.New("worker returned failure without message")
		}
		if req.DylibPath != "" {
			if w.loadedDylibs == nil {
				w.loadedDylibs = make(map[string]struct{})
			}
			w.loadedDylibs[req.DylibPath] = struct{}{}
		}
		if resp.Recycle && (w.maxDylibs <= 0 || resp.LoadedDylibs > w.maxDylibs) {
			w.closeLocked()
			w.recycles++
		}
		return resp, nil
	}
}

// Close shuts down the persistent worker process if running.
func (w *persistentWorker) Close() {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.closeLocked()
}

func (w *persistentWorker) closeLocked() {
	clear(w.loadedDylibs)
	if w.cmd == nil {
		return
	}
	if w.stdin != nil {
		_, _ = w.stdin.Write([]byte("{\"op\":\"quit\"}\n"))
		_ = w.stdin.Close()
		w.stdin = nil
	}
	done := make(chan struct{})
	cmd := w.cmd
	go func() {
		_ = cmd.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(500 * time.Millisecond):
		if cmd.Process != nil {
			_ = cmd.Process.Kill()
		}
		<-done
	}
	w.cmd = nil
	w.stdout = nil
	w.stderrBuf = nil
}

func formatPersistentWorkerCrash(ioErr, waitErr error, stderrTail string) error {
	cause := waitErr
	if cause == nil {
		cause = ioErr
	}
	if stderrTail != "" {
		return fmt.Errorf("render worker crashed (%v): %s — worker restarted for next call", cause, stderrTail)
	}
	return fmt.Errorf("render worker crashed (%v) — SwiftUI/Swift Charts may have hit a runtime trap (for example, a 0 or negative value on a .log chart scale); worker restarted for next call", cause)
}
