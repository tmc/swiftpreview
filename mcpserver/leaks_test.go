//go:build darwin && arm64

package mcpserver

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func writeFakeWorkerScript(t *testing.T) string {
	t.Helper()
	script := filepath.Join(t.TempDir(), "fake-worker.sh")
	body := `#!/bin/sh
while IFS= read -r line; do
  case "$line" in
    *'"op":"quit"'*)
      printf '{"ok":true}\n'
      exit 0
      ;;
    *)
      printf '{"ok":true,"color_space":"%s"}\n' "$$"
      ;;
  esac
done
`
	if err := os.WriteFile(script, []byte(body), 0o755); err != nil {
		t.Fatalf("write fake worker script: %v", err)
	}
	return script
}

func newFakePersistentWorker(t *testing.T, maxDylibs int) *persistentWorker {
	t.Helper()
	script := writeFakeWorkerScript(t)
	w := newPersistentWorker(script)
	w.maxDylibs = maxDylibs
	t.Cleanup(w.Close)
	return w
}

func waitPIDDead(t *testing.T, pid int) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		err := syscall.Kill(pid, 0)
		if err == syscall.ESRCH {
			return
		}
		time.Sleep(15 * time.Millisecond)
	}
	t.Fatalf("process %d still alive after shutdown/recycle", pid)
}

func TestPersistentWorkerRecyclesAfterMaxDylibs(t *testing.T) {
	ctx := context.Background()
	w := newFakePersistentWorker(t, 2)

	callPID := func(dylib string) int {
		t.Helper()
		resp, err := w.Call(ctx, workerReq{Op: "list", DylibPath: dylib})
		if err != nil {
			t.Fatalf("Call(%s): %v", dylib, err)
		}
		pid, err := strconv.Atoi(resp.ColorSpace)
		if err != nil {
			t.Fatalf("parse pid %q: %v", resp.ColorSpace, err)
		}
		return pid
	}

	pid1 := callPID("/tmp/one.dylib")
	// Repeated call for already-loaded dylib stays on the same worker.
	if got := callPID("/tmp/one.dylib"); got != pid1 {
		t.Fatalf("repeated dylib recycled early: got pid %d, want %d", got, pid1)
	}
	// Second unique dylib reaches maxDylibs=2, still on pid1.
	if got := callPID("/tmp/two.dylib"); got != pid1 {
		t.Fatalf("second dylib recycled early: got pid %d, want %d", got, pid1)
	}
	// Third unique dylib MUST recycle the worker to a fresh process.
	pid2 := callPID("/tmp/three.dylib")
	if pid2 == pid1 {
		t.Fatalf("worker did not recycle on 3rd unique dylib (stayed on pid %d)", pid1)
	}
	if w.recycles != 1 {
		t.Fatalf("recycles = %d, want 1", w.recycles)
	}
	waitPIDDead(t, pid1)

	// Close shuts down the active worker cleanly.
	w.Close()
	waitPIDDead(t, pid2)
}

func TestServerCloseShutsDownPersistentWorker(t *testing.T) {
	ctx := context.Background()
	script := writeFakeWorkerScript(t)

	srv := NewServer(Options{
		CacheDir:        t.TempDir(),
		RenderWorkerExe: script,
		WorkerMaxDylibs: 4,
	})

	resp, err := srv.st.worker.Call(ctx, workerReq{Op: "list", DylibPath: "/tmp/a.dylib"})
	if err != nil {
		t.Fatalf("worker Call: %v", err)
	}
	pid, err := strconv.Atoi(resp.ColorSpace)
	if err != nil {
		t.Fatalf("parse pid %q: %v", resp.ColorSpace, err)
	}

	srv.st.mu.Lock()
	srv.st.bundles["k1"] = &cachedBundle{dylibPath: "/tmp/a.dylib"}
	srv.st.mu.Unlock()

	if err := srv.Close(); err != nil {
		t.Fatalf("srv.Close(): %v", err)
	}
	waitPIDDead(t, pid)

	srv.st.mu.Lock()
	remaining := len(srv.st.bundles)
	srv.st.mu.Unlock()
	if remaining != 0 {
		t.Fatalf("expected bundles cleared on Close, got %d", remaining)
	}
}

func TestBundleCachePrunesMissingAndLRU(t *testing.T) {
	dir := t.TempDir()
	mkFile := func(name string) string {
		p := filepath.Join(dir, name)
		if err := os.WriteFile(p, []byte("import SwiftUI\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		return p
	}

	f1 := mkFile("A.swift")
	f2 := mkFile("B.swift")
	f3 := mkFile("C.swift")
	f4 := mkFile("D.swift")
	fGone := mkFile("Gone.swift")

	st := &state{
		bundles:          make(map[string]*cachedBundle),
		maxCachedBundles: 2,
	}

	st.mu.Lock()
	st.bundles["gone"] = &cachedBundle{sourceFiles: []string{fGone}, accessSeq: 10}
	st.bundles["f1"] = &cachedBundle{sourceFiles: []string{f1}, accessSeq: 1}
	st.bundles["f2"] = &cachedBundle{sourceFiles: []string{f2}, accessSeq: 2}
	st.bundles["f3"] = &cachedBundle{sourceFiles: []string{f3}, accessSeq: 3}
	if err := os.Remove(fGone); err != nil {
		t.Fatal(err)
	}

	// Prune with keepKey="f3": "gone" (missing on disk) and "f1" (oldest LRU) must be evicted.
	st.pruneBundlesLocked("f3")
	if _, ok := st.bundles["gone"]; ok {
		t.Error("expected missing-file entry 'gone' to be pruned")
	}
	if _, ok := st.bundles["f1"]; ok {
		t.Error("expected oldest LRU entry 'f1' to be pruned")
	}
	if len(st.bundles) != 2 {
		t.Fatalf("len(bundles) = %d, want 2 (%v)", len(st.bundles), st.bundles)
	}

	// Touch f2 so it becomes newer than f3, then insert f4 -> f3 should be evicted.
	st.bundles["f2"].accessSeq = 20
	st.bundles["f4"] = &cachedBundle{sourceFiles: []string{f4}, accessSeq: 21}
	st.pruneBundlesLocked("f4")
	st.mu.Unlock()

	if _, ok := st.bundles["f3"]; ok {
		t.Error("expected least-recently-used 'f3' to be evicted")
	}
	if _, ok := st.bundles["f2"]; !ok {
		t.Error("expected recently-used 'f2' to remain cached")
	}
	if _, ok := st.bundles["f4"]; !ok {
		t.Error("expected newly inserted 'f4' to remain cached")
	}
}

func waitForAnnotationWatcher(t *testing.T, st *state) <-chan struct{} {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		st.annMu.Lock()
		done := st.annWatchDone
		subs := len(st.annSessions)
		st.annMu.Unlock()
		if done != nil && subs == 1 {
			return done
		}
		time.Sleep(5 * time.Millisecond)
	}
	st.annMu.Lock()
	done := st.annWatchDone
	subs := len(st.annSessions)
	st.annMu.Unlock()
	t.Fatalf("timed out waiting for annotation watcher (done=%v, subs=%d)", done != nil, subs)
	return nil
}

func TestAnnotationWatcherStopsOnAbruptDisconnect(t *testing.T) {
	ctx := context.Background()
	annPath := filepath.Join(t.TempDir(), "annotations.json")

	srv := NewServer(Options{
		CacheDir:        t.TempDir(),
		AnnotationsPath: annPath,
	})
	defer srv.Close()
	srv.st.annPollPeriod = 10 * time.Millisecond

	client := mcp.NewClient(&mcp.Implementation{Name: "sub-test", Version: "0.0.1"}, nil)
	stTrans, ctTrans := mcp.NewInMemoryTransports()
	if _, err := srv.Connect(ctx, stTrans, nil); err != nil {
		t.Fatalf("server Connect: %v", err)
	}
	sess, err := client.Connect(ctx, ctTrans, nil)
	if err != nil {
		t.Fatalf("client Connect: %v", err)
	}

	if err := sess.Subscribe(ctx, &mcp.SubscribeParams{URI: humanSelectionResourceURI}); err != nil {
		t.Fatalf("Subscribe: %v", err)
	}

	watchDone := waitForAnnotationWatcher(t, srv.st)

	// Disconnect client abruptly WITHOUT calling Unsubscribe.
	if err := sess.Close(); err != nil {
		t.Fatalf("client Close: %v", err)
	}

	select {
	case <-watchDone:
	case <-time.After(2 * time.Second):
		t.Fatal("watchAnnotationsFile goroutine leaked after abrupt client disconnect")
	}

	srv.st.annMu.Lock()
	remainingSubs := len(srv.st.annSessions)
	watchStop := srv.st.annWatchStop
	srv.st.annMu.Unlock()
	if remainingSubs != 0 || watchStop != nil {
		t.Fatalf("expected watcher state cleaned up, got subs=%d stop=%v", remainingSubs, watchStop != nil)
	}
}

func TestAnnotationWatcherStopsOnServerClose(t *testing.T) {
	ctx := context.Background()
	annPath := filepath.Join(t.TempDir(), "annotations.json")

	srv := NewServer(Options{
		CacheDir:        t.TempDir(),
		AnnotationsPath: annPath,
	})
	srv.st.annPollPeriod = 10 * time.Millisecond

	client := mcp.NewClient(&mcp.Implementation{Name: "sub-close-test", Version: "0.0.1"}, nil)
	stTrans, ctTrans := mcp.NewInMemoryTransports()
	if _, err := srv.Connect(ctx, stTrans, nil); err != nil {
		t.Fatalf("server Connect: %v", err)
	}
	sess, err := client.Connect(ctx, ctTrans, nil)
	if err != nil {
		t.Fatalf("client Connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	if err := sess.Subscribe(ctx, &mcp.SubscribeParams{URI: humanSelectionResourceURI}); err != nil {
		t.Fatalf("Subscribe: %v", err)
	}

	watchDone := waitForAnnotationWatcher(t, srv.st)

	if err := srv.Close(); err != nil {
		t.Fatalf("srv.Close(): %v", err)
	}

	select {
	case <-watchDone:
	default:
		t.Fatal("expected watchAnnotationsFile goroutine to have exited before srv.Close() returned")
	}
}

func TestPersistentWorkerCancellation(t *testing.T) {
	w := newFakePersistentWorker(t, 2)
	// Another render owns the worker. Cancellation must not wait for it.
	w.busy <- struct{}{}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()

	_, err := w.Call(ctx, workerReq{Op: "ping"})
	<-w.busy
	if !errors.Is(err, context.Canceled) || w.cmd != nil {
		t.Fatalf("canceled request: %v, cmd=%v", err, w.cmd)
	}
	if err := os.WriteFile(w.exe, []byte("#!/bin/sh\necho stalled >&2\nexec sleep 5\n"), 0755); err != nil {
		t.Fatal(err)
	}
	ctx, stop := context.WithTimeout(t.Context(), time.Second)
	defer stop()
	_, err = w.Call(ctx, workerReq{Op: "ping", OutPath: strings.Repeat("x", 1<<20)})
	if !errors.Is(err, context.DeadlineExceeded) || w.cmd != nil {
		t.Fatalf("blocked write: %v, cmd=%v", err, w.cmd)
	}
	w.exe = writeFakeWorkerScript(t)
	if _, err := w.Call(t.Context(), workerReq{Op: "ping"}); err != nil {
		t.Fatal(err)
	}
}
