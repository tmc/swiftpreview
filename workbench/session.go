//go:build darwin && arm64

package workbench

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"time"

	"github.com/tmc/swiftpreview/internal/annotation"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

// Options configures one session. Empty Files allows an MCP-only session.
type Options struct {
	Files, Deps, Metal []string
	Module, CacheDir   string
	Watch, Dark        bool
	Index, Jobs        int
	// AnnotationsPath mirrors this session's notes to a JSON file.
	// Leave empty to keep notes in memory. Use one writer per path.
	AnnotationsPath string
	// OnFeedback runs on the UI thread after the user saves an annotation.
	// Queue slow work elsewhere. Annotate and ClearAnnotations do not call it.
	OnFeedback func(Annotation)
	// Dispatch runs a callback synchronously on the host UI thread.
	// The default is ui.RunOnMain. Do not wait for Done on that thread.
	Dispatch func(func()) error
	// OnScheme lets a standalone host update its own window chrome.
	OnScheme func(dark bool)
	// Fallback chooses a replacement when a selection disappears. The default
	// selects the first preview. Like Experiment, it runs inside presentation.
	Fallback func(lost Entry, available []Entry) int
	// MaxLoads limits native builds, including superseded loads. Zero is unlimited.
	MaxLoads int
	// Inspector supplies application-specific controls on the UI thread.
	Inspector func() ui.View
	// Experiment owns state that should survive a remount.
	Experiment *Experiment
	// LiveData makes the Swift WorkbenchValue adapter available.
	LiveData bool
}

// Entry identifies a declaration in a particular build.
type Entry struct {
	File, Name, Declaration, Location string
}

// Status is a detached snapshot. Revision is the last accepted build,
// not an acknowledgement from the display server.
type Status struct {
	Files                       []string
	Entries                     []Entry
	Selected                    int
	Dark                        bool
	Requested, Revision, Failed uint64
	Error                       string
}

// Event reports one completed build or a superseded request.
type Event struct {
	Revision, Presented                uint64
	Skipped                            uint64
	Outcome                            string
	Entries                            []Entry
	Diagnostics                        []preview.Diagnostic
	Err, PatchError, RestoreError      error
	SelectionLost                      bool
	Patched                            int
	Observed, Started, Loaded, Applied time.Time
	// FirstDraw is nil when no presentation acknowledgement is available.
	FirstDraw *time.Time
	// Restored means the host accepted its snapshot during this remount.
	Restored bool
	Elapsed  time.Duration
}

type compiler func(preview.CompileOptions, ...string) (*preview.Bundle, error)

// Session owns a single active preview. Create it with Open.
type Session struct {
	opts    Options
	files   []string
	ctx     context.Context
	cancel  context.CancelFunc
	done    chan struct{}
	events  chan Event
	wake    chan struct{}
	compile compiler

	mu                                    sync.Mutex
	requested, presented, handled, failed uint64
	observed                              time.Time
	entries                               []Entry
	loads                                 int
	module                                string
	dir                                   string
	data                                  liveData

	bundle                                 *ui.State[*preview.Bundle]
	selected                               *ui.State[int]
	darkMode, watching                     *ui.State[bool]
	isReloading, justUpdated, annotateMode *ui.State[bool]
	status, loadError, annotateNote        *ui.State[string]
	annotations                            *annotation.Store
	selRect                                *ui.State[[4]float64]
	swapSeq                                *ui.State[int]
	width, height                          *ui.State[float64]
	inspector                              *ui.State[bool]
	baseline                               *ui.State[string]
	history                                *ui.State[[]string]
	knobs                                  *ui.State[[]knob]
	inputsRevision                         *ui.State[uint64]
}

// Open starts compilation off the main thread. Build failures arrive on Events
// and in the workbench. The host retains ownership of the application loop.
func Open(ctx context.Context, o Options) (*Session, error) {
	return open(ctx, o, preview.CompileAndLoadWithOptions)
}

func open(ctx context.Context, o Options, compile compiler) (*Session, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if o.Index < 0 || o.MaxLoads < 0 {
		return nil, fmt.Errorf("negative preview index or load limit")
	}
	if o.Experiment != nil && (o.Experiment.Save == nil || o.Experiment.Restore == nil) {
		return nil, fmt.Errorf("experiment requires save and restore")
	}
	dir, err := os.MkdirTemp("", "swiftpreview-workbench-")
	if err != nil {
		return nil, err
	}
	if o.CacheDir == "" {
		o.CacheDir = filepath.Join(dir, "cache")
	}
	o.Files = slices.Clone(o.Files)
	o.Deps = slices.Clone(o.Deps)
	o.Metal = slices.Clone(o.Metal)
	if o.Dispatch == nil {
		o.Dispatch = ui.RunOnMain
	}
	ctx, cancel := context.WithCancel(ctx)
	w := &Session{
		ctx:            ctx,
		cancel:         cancel,
		opts:           o,
		files:          o.Files,
		dir:            dir,
		compile:        compile,
		module:         "Workbench_" + filepath.Base(dir)[len("swiftpreview-workbench-"):],
		wake:           make(chan struct{}, 1),
		done:           make(chan struct{}),
		events:         make(chan Event, 32),
		bundle:         ui.NewState[*preview.Bundle](nil),
		selected:       ui.NewState(o.Index),
		darkMode:       ui.NewState(o.Dark),
		watching:       ui.NewState(o.Watch),
		isReloading:    ui.NewState(false),
		justUpdated:    ui.NewState(false),
		status:         ui.NewState("Waiting for preview"),
		loadError:      ui.NewState(""),
		annotations:    annotation.New(o.AnnotationsPath),
		annotateMode:   ui.NewState(false),
		selRect:        ui.NewState([4]float64{}),
		annotateNote:   ui.NewState(""),
		swapSeq:        ui.NewState(0),
		width:          ui.NewState(0.0),
		height:         ui.NewState(0.0),
		inspector:      ui.NewState(o.Inspector != nil),
		baseline:       ui.NewState(""),
		history:        ui.NewStateFunc[[]string](nil, nil),
		knobs:          ui.NewStateFunc[[]knob](nil, nil),
		inputsRevision: ui.NewState(uint64(0)),
	}
	w.Reload()
	go w.loop()
	return w, nil
}

// Run opens a standalone, watching window. Call from the main goroutine.
func Run(files ...string) error {
	if len(files) == 0 {
		return errors.New("workbench requires a Swift file")
	}
	var err error
	ui.Main(func() {
		var s *Session
		s, err = Open(context.Background(), Options{Files: files, Watch: true, Dark: true})
		if err != nil {
			return
		}
		defer func() {
			s.Close()
			<-s.Done()
		}()
		err = ui.Run(ui.App{StandardMenus: true, Windows: []ui.WindowConfig{{ID: "workbench", Title: "SwiftPreview", Width: 1100, Height: 720, Render: func() ui.Viewable { return s.View() }}}})
	})
	return err
}

// Close stops accepting builds. It is safe on the UI thread and idempotent.
func (w *Session) Close() { w.cancel() }

// Done closes after watchers, in-flight native compilation and cleanup finish.
// The underlying compiler cannot interrupt an in-process CompileAndLoad.
func (w *Session) Done() <-chan struct{} { return w.done }

// Events returns recent outcomes. A slow reader loses the oldest events.
func (w *Session) Events() <-chan Event { return w.events }

// Status returns the current selection and revision without dispatching to AppKit.
func (w *Session) Status() Status {
	w.mu.Lock()
	defer w.mu.Unlock()
	return Status{
		Files:     slices.Clone(w.files),
		Entries:   slices.Clone(w.entries),
		Selected:  w.selected.Peek(),
		Dark:      w.darkMode.Peek(),
		Requested: w.requested,
		Revision:  w.presented,
		Failed:    w.failed,
		Error:     w.loadError.Peek(),
	}
}

// Reload schedules a build and returns its revision, or zero if closed or empty.
func (w *Session) Reload() uint64 {
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.ctx.Err() != nil || len(w.files) == 0 {
		return 0
	}
	w.requested++
	w.observed = time.Now()
	select {
	case w.wake <- struct{}{}:
	default:
	}
	return w.requested
}

func (w *Session) loop() {
	defer close(w.done)
	defer func() { w.data.mu.Lock(); defer w.data.mu.Unlock(); os.RemoveAll(w.dir) }()
	var watchers sync.WaitGroup
	defer watchers.Wait()
	defer func() { w.mu.Lock(); defer w.mu.Unlock(); close(w.events) }()
	if len(w.files) > 0 {
		ready := make(chan struct{})
		watchers.Go(func() { w.watch(ready) })
		<-ready
	}
	for {
		select {
		case <-w.ctx.Done():
			return
		case <-w.wake:
			w.mu.Lock()
			e := Event{Revision: w.requested, Observed: w.observed, Started: time.Now()}
			if w.handled == e.Revision || w.ctx.Err() != nil {
				w.mu.Unlock()
				continue
			}
			e.Skipped = e.Revision - w.handled - 1
			w.handled = e.Revision
			w.isReloading.Set(true)
			w.status.Set("Compiling…")
			w.mu.Unlock()
			b, err := w.build(e.Revision)
			// CompileAndLoad reports a combined duration. There is no split timestamp.
			if b != nil {
				e.Loaded = time.Now()
			}
			e.Err = err
			if err != nil {
				e.Diagnostics = preview.ParseDiagnostics(err.Error())
			}
			if w.ctx.Err() != nil {
				return
			}
			w.mu.Lock()
			if e.Revision != w.requested {
				w.discard(e)
				w.mu.Unlock()
				continue
			}
			w.mu.Unlock()
			var knobs []knob
			if w.opts.LiveData && e.Err == nil {
				knobs = readKnobs(w.files)
			}
			if err := w.dispatch(func() {
				applied := w.apply(e, b, -1, nil)
				if applied.Err == nil && applied.Outcome != "discarded" {
					if len(knobs) > 0 && len(w.knobs.Peek()) == 0 {
						w.inspector.Set(true)
					}
					w.knobs.Set(knobs)
				}
			}); err != nil && w.ctx.Err() == nil {
				w.mu.Lock()
				if e.Revision == w.requested {
					e.Err = err
					w.fail(e)
				} else {
					w.discard(e)
				}
				w.mu.Unlock()
			}
		}
	}
}

func (w *Session) dispatch(fn func()) error {
	for w.ctx.Err() == nil {
		err := w.opts.Dispatch(fn)
		if !errors.Is(err, ui.ErrAppNotRunning) {
			return err
		}
		// Open can precede the host's first call to ui.Run.
		select {
		case <-w.ctx.Done():
			return w.ctx.Err()
		case <-time.After(20 * time.Millisecond):
		}
	}
	return w.ctx.Err()
}

func (w *Session) emit(e Event) {
	e.Presented = w.presented
	e.Entries = slices.Clone(w.entries)
	e.Elapsed = time.Since(e.Started)
	select {
	case w.events <- e:
	default:
		select {
		case <-w.events:
		default:
		}
		w.events <- e
	}
}

func (w *Session) discard(e Event) {
	e.Outcome = "discarded"
	w.emit(e)
}

func (w *Session) fail(e Event) {
	e.Outcome = "failed"
	w.failed = e.Revision
	w.loadError.Set(e.Err.Error())
	w.isReloading.Set(false)
	w.justUpdated.Set(false)
	w.status.Set("Build failed")
	w.record(e.Revision, "Build failed")
	w.emit(e)
}

// ShowBundle adopts a trusted, already-loaded bundle, superseding pending edits.
// It is suitable for mcpserver.Options.OnShowPreview.
func (w *Session) ShowBundle(b *preview.Bundle, index int, dark bool) (bool, error) {
	if b == nil {
		return false, errors.New("nil preview bundle")
	}
	now := time.Now()
	var result Event
	err := w.opts.Dispatch(func() { result = w.apply(Event{Started: now, Observed: now, Loaded: now}, b, index, &dark) })
	if err != nil {
		return false, err
	}
	if result.Err == nil {
		w.appearance(dark)
	}
	return result.Outcome == "patched", result.Err
}

func (w *Session) apply(e Event, b *preview.Bundle, index int, dark *bool) Event {
	w.mu.Lock()
	defer w.mu.Unlock()
	if err := w.ctx.Err(); err != nil {
		e.Err = err
		return e
	}
	if dark != nil {
		w.requested++
		e.Revision = w.requested
		e.Skipped = e.Revision - w.handled - 1
		w.handled = w.requested
	}
	if e.Revision != w.requested {
		w.discard(e)
		return e
	}
	if e.Err != nil {
		w.fail(e)
		return e
	}
	entries := describe(b, w.files)
	if index < 0 {
		prev := w.selected.Peek()
		index, e.SelectionLost = retain(w.entries, entries, prev)
		if e.SelectionLost && w.opts.Fallback != nil {
			index = w.opts.Fallback(w.entries[prev], slices.Clone(entries))
		}
	}
	if index < 0 || index >= len(entries) {
		index = 0
	}
	base := w.bundle.Peek()
	e.Outcome = "remounted"
	if base != nil && base != b && base.CanHotPatch(b) {
		e.Patched, e.PatchError = base.ApplyHotPatch(b)
		if e.PatchError == nil && e.Patched > 0 {
			e.PatchError = preview.InvalidateAllGraphs()
		} else if e.PatchError == nil {
			e.PatchError = errors.New("no symbols patched")
		}
		if e.PatchError == nil {
			e.Outcome = "patched"
		} else {
			e.Outcome = "patch failed, remounted"
		}
	}
	if e.Outcome != "patched" {
		if base != nil && w.opts.Experiment != nil {
			e.RestoreError = w.opts.Experiment.roundTrip()
			e.Restored = e.RestoreError == nil
		}
		w.swapSeq.Update(func(n int) int { return n + 1 })
		w.bundle.Set(b)
	}
	w.entries = entries
	w.presented = e.Revision
	w.failed = 0
	w.selected.Set(index)
	if dark != nil {
		w.darkMode.Set(*dark)
	}
	w.loadError.Set("")
	w.isReloading.Set(false)
	w.justUpdated.Set(true)
	e.Applied = time.Now()
	msg := fmt.Sprintf("%s · %s", e.Outcome, formatDuration(e.Applied.Sub(e.Started)))
	if e.SelectionLost {
		msg = "Selection disappeared · " + msg
	}
	if e.RestoreError != nil {
		msg = "Restore failed · " + e.RestoreError.Error()
	}
	w.status.Set(msg)
	w.record(e.Revision, msg)
	w.emit(e)
	return e
}

func (w *Session) record(rev uint64, msg string) {
	w.history.Update(func(h []string) []string {
		return append([]string{fmt.Sprintf("#%d  %s", rev, msg)}, h[:min(len(h), 11)]...)
	})
}

func describe(b *preview.Bundle, files []string) []Entry {
	var out []Entry
	for _, e := range b.Entries() {
		path := e.FileID
		for _, f := range files {
			if filepath.Base(f) == filepath.Base(path) {
				path, _ = filepath.Abs(f)
				break
			}
		}
		out = append(out, Entry{File: path, Name: e.Name, Declaration: e.StructName, Location: e.Location()})
	}
	return out
}

func retain(old, next []Entry, i int) (int, bool) {
	if i < 0 || i >= len(old) {
		return i, false
	}
	prev := old[i]
	found := -1
	for j, v := range next {
		if v.File == prev.File && v.Name == prev.Name {
			if found != -1 {
				return 0, true
			}
			found = j
		}
	}
	if found < 0 {
		return 0, true
	}
	return found, false
}
