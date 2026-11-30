//go:build darwin && arm64

package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

// renderOverrides captures explicit preview render overrides for metadata
// reporting (applied_overrides) and override-tagged snapshot filenames.
type renderOverrides struct {
	ColorScheme       string // non-empty when explicitly overridden
	Width             float64
	Height            float64
	ExplicitSize      bool
	Fit               bool
	Scale             float64
	ExplicitScale     bool
	ColorSpace        string // non-empty when explicitly overridden to non-default (e.g. "srgb")
	AccessibilityMode bool
	Variant           string
}

// tags returns deterministic short tags for non-default explicit overrides.
// Fit and ColorScheme are intentionally omitted so default and -fit/-scheme
// snapshot filenames stay clean and stable across runs.
func (o renderOverrides) tags() []string {
	var tags []string
	if v := strings.TrimSpace(o.Variant); v != "" {
		tags = append(tags, sanitizeName(v))
	}
	if !o.Fit && o.ExplicitSize && o.Width > 0 && o.Height > 0 {
		tags = append(tags, fmt.Sprintf("%dx%d", int(math.Round(o.Width)), int(math.Round(o.Height))))
	}
	if o.ExplicitScale && o.Scale > 0 && math.Abs(o.Scale-2) > 1e-6 {
		if math.Abs(o.Scale-math.Round(o.Scale)) < 1e-6 {
			tags = append(tags, fmt.Sprintf("%dx", int(math.Round(o.Scale))))
		} else {
			tags = append(tags, fmt.Sprintf("%.1fx", o.Scale))
		}
	}
	if cs := strings.ToLower(strings.TrimSpace(o.ColorSpace)); cs == "srgb" {
		tags = append(tags, "srgb")
	}
	if o.AccessibilityMode {
		tags = append(tags, "ax")
	}
	return tags
}

// appliedOverrides returns human-readable key=value or tag descriptions of
// active render overrides for JSON metadata output.
func (o renderOverrides) appliedOverrides() []string {
	var out []string
	if v := strings.TrimSpace(o.Variant); v != "" {
		out = append(out, "variant="+v)
	}
	if cs := strings.ToLower(strings.TrimSpace(o.ColorScheme)); cs == "dark" || cs == "light" {
		out = append(out, "color_scheme="+cs)
	}
	if o.Fit {
		out = append(out, "fit=true")
	} else if o.ExplicitSize && o.Width > 0 && o.Height > 0 {
		out = append(out, fmt.Sprintf("size=%dx%d", int(math.Round(o.Width)), int(math.Round(o.Height))))
	}
	if o.ExplicitScale && o.Scale > 0 && math.Abs(o.Scale-2) > 1e-6 {
		out = append(out, fmt.Sprintf("scale=%g", o.Scale))
	}
	if cs := strings.ToLower(strings.TrimSpace(o.ColorSpace)); cs == "srgb" {
		out = append(out, "color_space=srgb")
	}
	if o.AccessibilityMode {
		out = append(out, "accessibility_mode=true")
	}
	return out
}

// overrideTaggedFilename builds a deterministic snapshot filename incorporating
// any active override tags (for example "00-card-600x400-ax.png").
// If index < 0, the numeric prefix is omitted ("card-600x400-ax.png").
func overrideTaggedFilename(index int, previewName string, overrides renderOverrides, ext string) string {
	if ext == "" {
		ext = ".png"
	}
	if !strings.HasPrefix(ext, ".") {
		ext = "." + ext
	}
	base := sanitizeName(previewName)
	if index >= 0 {
		base = fmt.Sprintf("%02d-%s", index, base)
	}
	if tags := overrides.tags(); len(tags) > 0 {
		base += "-" + strings.Join(tags, "-")
	}
	return base + ext
}

// resolveRenderScheme resolves the effective color scheme ("dark" or "light")
// from the requested flag ("auto", "dark", "light", or "") and the preview's
// declared PreferredColorScheme.
func resolveRenderScheme(requested, preferred string) (name string, scheme ui.ColorScheme, dark bool) {
	req := strings.ToLower(strings.TrimSpace(requested))
	if req == "" || req == "auto" {
		if strings.EqualFold(strings.TrimSpace(preferred), "light") {
			return "light", ui.ColorSchemeLight, false
		}
		return "dark", ui.ColorSchemeDark, true
	}
	if req == "light" {
		return "light", ui.ColorSchemeLight, false
	}
	return "dark", ui.ColorSchemeDark, true
}

// resolveRenderSize determines render width, height, and fit mode for an entry
// based on explicit CLI flags and the preview's #Preview layout traits.
func resolveRenderSize(entry *preview.Entry, width, height float64, explicitWidth, explicitHeight, fit, explicitFit bool) (renderW, renderH float64, useFit bool) {
	if explicitWidth || explicitHeight {
		if fit {
			if explicitWidth {
				renderW = width
			}
			if explicitHeight {
				renderH = height
			}
			return renderW, renderH, true
		}
		return width, height, false
	}
	if explicitFit {
		if fit {
			return 0, 0, true
		}
		return width, height, false
	}
	if entry != nil && entry.Layout == "fixed" && entry.FixedWidth > 0 && entry.FixedHeight > 0 {
		return entry.FixedWidth, entry.FixedHeight, false
	}
	// Default to -fit when neither -width nor -height is explicitly specified
	// (or when Entry.Layout == "sizeThatFits").
	return 0, 0, true
}

// atomicTempPath returns a temporary sibling path for atomic temp+rename writes.
func atomicTempPath(dst string) string {
	return filepath.Join(filepath.Dir(dst), fmt.Sprintf(".%s.tmp.%d", filepath.Base(dst), os.Getpid()))
}

// formatCompileError enriches swiftc errors with parsed diagnostic hints when
// preview.ParseDiagnostics recognizes structured compiler diagnostics.
func formatCompileError(err error) error {
	if err == nil {
		return nil
	}
	diags := preview.ParseDiagnostics(err.Error())
	if len(diags) == 0 {
		return err
	}
	var hints []string
	seen := make(map[string]bool)
	for _, d := range diags {
		if d.Hint != "" && !seen[d.Hint] {
			seen[d.Hint] = true
			hints = append(hints, d.Hint)
		}
	}
	if len(hints) == 0 {
		return err
	}
	return fmt.Errorf("%w\nHints:\n  - %s", err, strings.Join(hints, "\n  - "))
}

// cliRenderWorker manages a crash-isolated `<exe> _worker` subprocess for CLI
// batch rendering so one crashing or timing-out preview never kills the batch.
type cliRenderWorker struct {
	exe    string
	cmd    *exec.Cmd
	stdin  io.WriteCloser
	stdout *bufio.Reader
	stderr *cappedBuffer
}

type cappedBuffer struct {
	mu  sync.Mutex
	buf bytes.Buffer
	max int
}

func (c *cappedBuffer) Write(p []byte) (int, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.max <= 0 {
		c.max = 32 * 1024
	}
	if c.buf.Len()+len(p) > c.max {
		// Keep the most recent tail.
		combined := append(c.buf.Bytes(), p...)
		if len(combined) > c.max {
			combined = combined[len(combined)-c.max:]
		}
		c.buf.Reset()
		c.buf.Write(combined)
		return len(p), nil
	}
	return c.buf.Write(p)
}

func (c *cappedBuffer) String() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.buf.String()
}

func (c *cappedBuffer) Reset() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.buf.Reset()
}

func newCLIRenderWorker(exe string) *cliRenderWorker {
	return &cliRenderWorker{exe: exe}
}

func (w *cliRenderWorker) ensureStarted() error {
	if w.cmd != nil {
		return nil
	}
	cmd := exec.Command(w.exe, "_worker")
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return fmt.Errorf("worker stdin pipe: %w", err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		return fmt.Errorf("worker stdout pipe: %w", err)
	}
	stderr := &cappedBuffer{max: 32 * 1024}
	cmd.Stderr = stderr
	if err := cmd.Start(); err != nil {
		_ = stdin.Close()
		return fmt.Errorf("start _worker: %w", err)
	}
	w.cmd = cmd
	w.stdin = stdin
	w.stdout = bufio.NewReaderSize(stdout, 256*1024)
	w.stderr = stderr
	return nil
}

func (w *cliRenderWorker) killAndReset() {
	if w.cmd == nil {
		return
	}
	if w.stdin != nil {
		_ = w.stdin.Close()
	}
	if w.cmd.Process != nil {
		_ = w.cmd.Process.Kill()
	}
	_ = w.cmd.Wait()
	w.cmd = nil
	w.stdin = nil
	w.stdout = nil
	w.stderr = nil
}

func (w *cliRenderWorker) Close() {
	if w.cmd == nil {
		return
	}
	if w.stdin != nil {
		_, _ = io.WriteString(w.stdin, "{\"op\":\"quit\"}\n")
		_ = w.stdin.Close()
	}
	done := make(chan struct{})
	go func() {
		_ = w.cmd.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(500 * time.Millisecond):
		if w.cmd.Process != nil {
			_ = w.cmd.Process.Kill()
		}
		<-done
	}
	w.cmd = nil
	w.stdin = nil
	w.stdout = nil
	w.stderr = nil
}

func (w *cliRenderWorker) do(req workerRequest, timeout time.Duration) (workerResponse, error) {
	if err := w.ensureStarted(); err != nil {
		return workerResponse{}, err
	}
	w.stderr.Reset()

	payload, err := json.Marshal(req)
	if err != nil {
		return workerResponse{}, fmt.Errorf("encode worker request: %w", err)
	}
	payload = append(payload, '\n')
	if _, err := w.stdin.Write(payload); err != nil {
		stderrText := w.stderr.String()
		w.killAndReset()
		return workerResponse{}, fmt.Errorf("crashed: %s", formatWorkerCrash(err, stderrText))
	}

	type readResult struct {
		line []byte
		err  error
	}
	ch := make(chan readResult, 1)
	go func() {
		line, rErr := w.stdout.ReadBytes('\n')
		ch <- readResult{line: line, err: rErr}
	}()

	var rr readResult
	if timeout > 0 {
		timer := time.NewTimer(timeout)
		select {
		case rr = <-ch:
			timer.Stop()
		case <-timer.C:
			w.killAndReset()
			return workerResponse{}, fmt.Errorf("timed out after %s", timeout)
		}
	} else {
		rr = <-ch
	}

	if rr.err != nil {
		stderrText := w.stderr.String()
		waitErr := w.cmd.Wait()
		w.cmd = nil
		w.stdin = nil
		w.stdout = nil
		w.stderr = nil
		if waitErr == nil {
			waitErr = rr.err
		}
		return workerResponse{}, fmt.Errorf("crashed: %s", formatWorkerCrash(waitErr, stderrText))
	}

	var resp workerResponse
	if err := json.Unmarshal(bytes.TrimSpace(rr.line), &resp); err != nil {
		return workerResponse{}, fmt.Errorf("decode worker response: %w", err)
	}
	return resp, nil
}

// formatWorkerCrash extracts a concise "<fatal line>, <signal>" description
// from a crashed render worker's exit status and stderr output.
func formatWorkerCrash(waitErr error, stderrText string) string {
	var sigName string
	var exitErr *exec.ExitError
	if errors.As(waitErr, &exitErr) {
		if ws, ok := exitErr.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
			sigName = "SIG" + strings.ToUpper(strings.TrimPrefix(ws.Signal().String(), "signal "))
			// syscall.Signal.String() returns e.g. "trace/BPT trap" on darwin; map common ones cleanly.
			switch ws.Signal() {
			case syscall.SIGTRAP:
				sigName = "SIGTRAP"
			case syscall.SIGSEGV:
				sigName = "SIGSEGV"
			case syscall.SIGABRT:
				sigName = "SIGABRT"
			case syscall.SIGBUS:
				sigName = "SIGBUS"
			case syscall.SIGILL:
				sigName = "SIGILL"
			case syscall.SIGKILL:
				sigName = "SIGKILL"
			default:
				sigName = fmt.Sprintf("signal %d (%s)", ws.Signal(), ws.Signal())
			}
		}
	}

	var fatalLine string
	for _, line := range strings.Split(stderrText, "\n") {
		l := strings.TrimSpace(line)
		if l == "" {
			continue
		}
		lower := strings.ToLower(l)
		if strings.Contains(lower, "fatal error:") ||
			strings.Contains(lower, "precondition failed:") ||
			strings.Contains(lower, "assertion failed:") ||
			strings.Contains(lower, "swift/errors") ||
			strings.Contains(lower, "unrecognized selector") ||
			strings.Contains(lower, "uncaught exception") {
			fatalLine = l
			break
		}
	}
	if fatalLine == "" {
		// Fall back to the last non-empty stderr line if short and informative.
		lines := strings.Split(strings.TrimSpace(stderrText), "\n")
		for i := len(lines) - 1; i >= 0; i-- {
			l := strings.TrimSpace(lines[i])
			if l != "" && !strings.HasPrefix(l, "0x") {
				fatalLine = l
				break
			}
		}
	}

	switch {
	case fatalLine != "" && sigName != "":
		return fmt.Sprintf("%s, %s", fatalLine, sigName)
	case fatalLine != "":
		return fatalLine
	case sigName != "":
		return sigName
	case waitErr != nil:
		return waitErr.Error()
	default:
		return "unknown crash"
	}
}
