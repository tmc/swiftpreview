//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/internal/previewdeps"
	"github.com/tmc/swiftui/preview"
)

const serverInstructions = `swiftpreview compiles, renders, and live-hosts unmodified SwiftUI #Preview files directly on macOS without Xcode.

Recommended workflow:
1. Read the baked-in skills first (via MCP prompts, skill://<name>/SKILL.md resources (MCP Skills extension), or list_skills / get_skill tools) for preview rules, visual QA, gallery annotations, Swift conventions, and Swift Charts design guidance.
2. Use edit_and_render to apply an edit (or virtual_files overlay), compile, and receive an inline PNG/PDF/APNG preview in a single round-trip (pass rollback_on_error: true to auto-restore on failure, audit: true for WCAG/HIG checks, assert: [...] for declarative assertions, variants: ["light","dark","large"] for contact sheets, image_policy: "on_fail" to save vision tokens).
3. Use compare_preview to diff a rendered preview or candidate PNG against a reference_png with ΔE2000, SSIM, hotspots, assertions, and diff heatmap.
4. Use show_preview to display or switch previews in the live interactive macOS window (or attach via ctl to a running swiftpreview show/gallery window when not started with -window).
5. Use render_all_previews to snapshot every #Preview block in a file set at once.
6. Use list_previews and render_preview to inspect and render individual #Preview blocks (supporting frames, actions reels, profile_graph, spatial_graph, gallery_tile, include_annotations, capture_mode: "window", settle, disable_animations, and opt-in backend: "xcode").
7. Read or subscribe to preview://live/human-selection to inspect the latest human click/marquee annotation, HitNode, and 2x crop from swiftpreview gallery or live window.
8. Use run_code_snippet to compile and execute standalone Swift snippets without Xcode.

Defaults and fidelity notes:
- Offscreen renders (list_previews, render_preview, render_all_previews, edit_and_render) default to disable_hot_patch: true to avoid SwiftUI List(selection:)/.tag traps; show_preview and mcp -window keep hot-patching enabled.
- color_scheme defaults to "auto" (honoring #Preview .preferredColorScheme, falling back to "dark") and reports color_scheme_used.
- Dep-file previews are compiled but excluded from listings/indexes unless include_deps: true.
- capture_mode: "window" composites AppKit selection materials, segmented pickers, and Metal/Chart3D views; offscreen renders automatically retry with capture_mode: "window" if visual_lint detects placeholder-yellow or large black regions.`

// Options configures an MCP server created by [NewServer].
type Options struct {
	// Name overrides the MCP implementation name (default "swiftpreview").
	Name string
	// Version overrides the MCP implementation version (default "0.1.0").
	Version string
	// CacheDir overrides the compiled dylib cache directory.
	CacheDir string
	// RenderOnMain runs a callback synchronously on the macOS main thread.
	// When the MCP server runs in a goroutine, set this to a [MainDispatcher.Dispatch]
	// serviced inside swiftui.Main so swiftui.RenderPNG always runs on the main thread.
	RenderOnMain func(func())
	// OnShowPreview displays bundle's preview at index in a live macOS window.
	// When non-nil, show_preview and render_preview/edit_and_render with
	// show_window=true update the live window (hot-patching in place when safe).
	OnShowPreview func(bundle *preview.Bundle, index int, dark bool) (hotPatched bool, err error)
	// AutoShowWindow causes render_preview and edit_and_render to update the
	// live window automatically whenever OnShowPreview is configured.
	AutoShowWindow bool
	// AXTools registers a subset of the axmcp accessibility tools (ax_click,
	// ax_tree, ax_ocr, ax_screenshot, and others) for driving the live
	// window, and adds instructions for targeting it. The window must be
	// owned by the server process.
	AXTools bool
	// MainThread runs fn on the main thread of the app that owns the live
	// window and waits for it to return, as swiftui.RunOnMain does.
	// AXTools needs it for the tools that act on the window (ax_click,
	// ax_window_raise, and others); without it those tools return errors.
	MainThread func(fn func()) error
	// RenderWorkerExe, when non-empty, is the path to the swiftpreview binary
	// used to execute renders in a persistent crash-isolated child process
	// (`<exe> _worker`, falling back to `_render-dylib` for older binaries).
	// Isolating worker calls protects the MCP server from Swift runtime traps
	// during dlopen, static initialization, or rendering so crashes return tool
	// errors instead of killing the server.
	RenderWorkerExe string
	// WorkerMaxDylibs caps how many unique dylibs the persistent _worker
	// process loads before being recycled cleanly (0 uses the default of 16).
	WorkerMaxDylibs int
	// AnnotationsPath overrides the path to swiftpreview-annotations.json read
	// by the preview://live/human-selection resource and include_annotations.
	AnnotationsPath string
	// GallerySocket overrides the Unix socket path used for gallery_tile
	// auto-publishing (defaults to SWIFTPREVIEW_GALLERY when set).
	GallerySocket string
	// CtlSocket overrides the Unix socket path probed when show_preview attaches
	// to an external running swiftpreview show window.
	CtlSocket string
	// XcodeSkills enables lazy discovery of exported Xcode 27.3 skills via
	// `xcrun mcpbridge run-agent skills export`.
	XcodeSkills bool
	// XcodeSkillsDir optionally points to a pre-exported Xcode skills directory
	// (primarily for testing without invoking xcrun).
	XcodeSkillsDir string
}

// MainDispatcher serializes callbacks onto a dedicated main-thread loop
// (typically executed inside swiftui.Main).
type MainDispatcher struct {
	ch   chan func()
	done chan struct{}
	once sync.Once
}

// NewMainDispatcher creates a dispatcher ready to pair with [MainDispatcher.Run].
func NewMainDispatcher() *MainDispatcher {
	return &MainDispatcher{
		ch:   make(chan func()),
		done: make(chan struct{}),
	}
}

// Dispatch runs fn on the goroutine executing [MainDispatcher.Run] and blocks
// until fn returns. If Stop has already been called, fn runs directly.
func (d *MainDispatcher) Dispatch(fn func()) {
	done := make(chan struct{})
	wrapped := func() {
		defer close(done)
		fn()
	}
	select {
	case d.ch <- wrapped:
		<-done
	case <-d.done:
		fn()
	}
}

// Run pumps dispatched callbacks until [MainDispatcher.Stop] is called or ctx
// is canceled. Call Run from the macOS main thread inside swiftui.Main.
func (d *MainDispatcher) Run(ctx context.Context) {
	for {
		select {
		case fn := <-d.ch:
			fn()
		case <-d.done:
			return
		case <-ctx.Done():
			return
		}
	}
}

// Stop causes [MainDispatcher.Run] to exit.
func (d *MainDispatcher) Stop() {
	d.once.Do(func() { close(d.done) })
}

const defaultMaxCachedBundles = 32

type cachedBundle struct {
	contentHash string
	dylibPath   string
	moduleName  string
	sourceFiles []string
	previews    []PreviewInfo
	bundle      *preview.Bundle
	reloadSeq   int64
	accessSeq   uint64
}

type compiledBundle struct {
	dylibPath string
	previews  []PreviewInfo
	bundle    *preview.Bundle
}

type compileListWorkerResult struct {
	CompileMS  int64         `json:"compile_ms"`
	DylibPath  string        `json:"dylib_path"`
	ModuleName string        `json:"module_name"`
	Previews   []PreviewInfo `json:"previews"`
}

// Server wraps an MCP server with lifecycle cleanup for its persistent
// render worker and background annotation watchers.
type Server struct {
	*mcp.Server
	st *state
}

// Close stops background annotation watchers, releases cached bundle metadata,
// and shuts down the persistent render worker process if running.
// It is safe to call multiple times.
func (s *Server) Close() error {
	if s == nil || s.st == nil {
		return nil
	}
	return s.st.close()
}

type state struct {
	opts             Options
	server           *mcp.Server
	mu               sync.Mutex
	bundles          map[string]*cachedBundle
	bundleAccessSeq  uint64
	maxCachedBundles int
	worker           *persistentWorker

	annMu         sync.Mutex
	annSessions   map[*mcp.ServerSession]struct{}
	annAnonSubs   int
	annWatchStop  chan struct{}
	annWatchDone  chan struct{}
	annPollPeriod time.Duration
	annClosed     bool
}

func (st *state) close() error {
	st.stopAnnotationWatcher()
	if st.worker != nil {
		st.worker.Close()
	}
	st.mu.Lock()
	clear(st.bundles)
	st.mu.Unlock()
	return nil
}

func (st *state) pruneBundlesLocked(keepKey string) {
	// Drop entries whose source files have been removed from disk.
	for k, e := range st.bundles {
		if k == keepKey || e == nil || len(e.sourceFiles) == 0 {
			continue
		}
		for _, f := range e.sourceFiles {
			if _, err := os.Stat(f); os.IsNotExist(err) {
				delete(st.bundles, k)
				break
			}
		}
	}
	limit := st.maxCachedBundles
	if limit <= 0 {
		limit = defaultMaxCachedBundles
	}
	for len(st.bundles) > limit {
		var oldestKey string
		var oldestSeq uint64
		first := true
		for k, e := range st.bundles {
			if k == keepKey {
				continue
			}
			var seq uint64
			if e != nil {
				seq = e.accessSeq
			}
			if first || seq < oldestSeq {
				first = false
				oldestKey = k
				oldestSeq = seq
			}
		}
		if first {
			break
		}
		delete(st.bundles, oldestKey)
	}
}

type bundleCompileOpts struct {
	MetalFiles       []string
	VirtualFiles     map[string]string
	AutoSPM          bool
	DisableHotPatch  bool
	NoDebug          bool
	Optimize         bool
	SuppressWarnings bool
	DeploymentTarget string
	WholeTarget      bool
	StackSize        int
	Progress         *progressNotifier
}

type progressNotifier struct {
	session *mcp.ServerSession
	token   any
}

func newProgressNotifier(req *mcp.CallToolRequest) *progressNotifier {
	if req == nil || req.Session == nil || req.Params == nil {
		return nil
	}
	tok := req.Params.GetProgressToken()
	if tok == nil {
		return nil
	}
	return &progressNotifier{session: req.Session, token: tok}
}

func (p *progressNotifier) start(ctx context.Context, msg string) func(finalMsg string) {
	if p == nil {
		return func(string) {}
	}
	_ = p.session.NotifyProgress(ctx, &mcp.ProgressNotificationParams{
		ProgressToken: p.token,
		Progress:      0,
		Total:         100,
		Message:       msg,
	})
	done := make(chan struct{})
	startTime := time.Now()
	go func() {
		ticker := time.NewTicker(2 * time.Second)
		defer ticker.Stop()
		step := 10.0
		for {
			select {
			case <-done:
				return
			case <-ctx.Done():
				return
			case <-ticker.C:
				if step > 90 {
					step = 90
				}
				elapsed := int(time.Since(startTime).Seconds())
				_ = p.session.NotifyProgress(ctx, &mcp.ProgressNotificationParams{
					ProgressToken: p.token,
					Progress:      step,
					Total:         100,
					Message:       fmt.Sprintf("%s (%ds)", msg, elapsed),
				})
				step += 10
			}
		}
	}()
	var once sync.Once
	return func(finalMsg string) {
		once.Do(func() {
			close(done)
			if finalMsg != "" {
				_ = p.session.NotifyProgress(ctx, &mcp.ProgressNotificationParams{
					ProgressToken: p.token,
					Progress:      100,
					Total:         100,
					Message:       finalMsg,
				})
			}
		})
	}
}

// NewServer constructs a configured MCP server with preview tools and all
// embedded skills registered as MCP prompts, resources, and tools.
// It declares the MCP Skills extension, whose methods are answered by
// [SkillsTransport]; serve it over a transport wrapped with that function.
// Callers should defer [Server.Close] to stop background watchers and any
// persistent render worker process.
func NewServer(opts Options) *Server {
	if opts.Name == "" {
		opts.Name = "swiftpreview"
	}
	if opts.Version == "" {
		opts.Version = "0.1.0"
	}
	if opts.XcodeSkills {
		EnableXcodeSkills(opts.XcodeSkillsDir)
	}

	st := &state{
		opts:             opts,
		bundles:          make(map[string]*cachedBundle),
		maxCachedBundles: defaultMaxCachedBundles,
		annPollPeriod:    500 * time.Millisecond,
	}
	if opts.RenderWorkerExe != "" {
		st.worker = newPersistentWorker(opts.RenderWorkerExe)
		if opts.WorkerMaxDylibs > 0 {
			st.worker.maxDylibs = opts.WorkerMaxDylibs
		}
	}

	caps := &mcp.ServerCapabilities{
		Tools:     &mcp.ToolCapabilities{},
		Prompts:   &mcp.PromptCapabilities{},
		Resources: &mcp.ResourceCapabilities{Subscribe: true},
	}
	caps.AddExtension(skillsExtension, nil)
	instructions := serverInstructions
	if opts.AXTools {
		instructions += axInstructions()
	}
	s := mcp.NewServer(&mcp.Implementation{
		Name:    opts.Name,
		Version: opts.Version,
	}, &mcp.ServerOptions{
		Instructions:       instructions,
		Capabilities:       caps,
		SubscribeHandler:   st.handleResourceSubscribe,
		UnsubscribeHandler: st.handleResourceUnsubscribe,
	})
	st.server = s

	st.registerSkills(s)
	st.registerPreviewTools(s)
	st.registerCompareTool(s)
	st.registerSnippetTool(s)
	st.registerAnnotationResource(s)
	if opts.AXTools {
		// axTools is a fixed list of known tools (see TestAXTools), so
		// this fails only on a programming mistake. Serve the preview
		// tools without them rather than failing the whole server.
		if err := registerAXTools(s); err != nil {
			log.Printf("mcpserver: %v", err)
		}
		s.AddReceivingMiddleware(st.axScope, st.axMainThread, st.deferAXTools)
	}
	return &Server{Server: s, st: st}
}

func (st *state) runOnMain(fn func()) {
	if st.opts.RenderOnMain != nil {
		st.opts.RenderOnMain(fn)
		return
	}
	fn()
}

// deferAXTools strips "anthropic/alwaysLoad" from ax_* tools in tools/list
// responses so all live-window accessibility tools stay deferred until needed.
func (st *state) deferAXTools(next mcp.MethodHandler) mcp.MethodHandler {
	return func(ctx context.Context, method string, req mcp.Request) (mcp.Result, error) {
		res, err := next(ctx, method, req)
		if err != nil || method != "tools/list" {
			return res, err
		}
		ltr, ok := res.(*mcp.ListToolsResult)
		if !ok {
			return res, nil
		}
		for i, t := range ltr.Tools {
			if !strings.HasPrefix(t.Name, "ax_") || len(t.Meta) == 0 {
				continue
			}
			if _, has := t.Meta["anthropic/alwaysLoad"]; !has {
				continue
			}
			cp := *t
			if len(t.Meta) == 1 {
				cp.Meta = nil
			} else {
				cloned := make(mcp.Meta, len(t.Meta)-1)
				for k, v := range t.Meta {
					if k != "anthropic/alwaysLoad" {
						cloned[k] = v
					}
				}
				cp.Meta = cloned
			}
			ltr.Tools[i] = &cp
		}
		return res, nil
	}
}

func (st *state) resolveBundle(ctx context.Context, files, depFiles []string, jobs int, needsInProcess bool) (res *compiledBundle, compileMS int64, cached bool, err error) {
	return st.resolveBundleWithOptions(ctx, files, depFiles, jobs, needsInProcess, bundleCompileOpts{
		AutoSPM:         true,
		DisableHotPatch: !needsInProcess,
	})
}

func (st *state) resolveBundleWithOptions(ctx context.Context, files, depFiles []string, jobs int, needsInProcess bool, copts bundleCompileOpts) (res *compiledBundle, compileMS int64, cached bool, err error) {
	if len(files) == 0 {
		return nil, 0, false, fmt.Errorf("at least one .swift file is required")
	}

	absPaths, err := absAll(files)
	if err != nil {
		return nil, 0, false, err
	}
	absDepPaths, err := absAll(depFiles)
	if err != nil {
		return nil, 0, false, err
	}
	absMetalPaths, err := absAll(copts.MetalFiles)
	if err != nil {
		return nil, 0, false, err
	}

	var absVirtual map[string]string
	if len(copts.VirtualFiles) > 0 {
		absVirtual = make(map[string]string, len(copts.VirtualFiles))
		for k, v := range copts.VirtualFiles {
			ak, aErr := filepath.Abs(k)
			if aErr != nil {
				return nil, 0, false, fmt.Errorf("resolve virtual file %q: %w", k, aErr)
			}
			absVirtual[ak] = v
		}
	}

	// Resolve shared preview helpers before hashing so editing a transitive
	// dependency invalidates both worker and in-process bundles.
	absDepPaths, err = previewdeps.Files(absPaths, absDepPaths, absVirtual)
	if err != nil {
		return nil, 0, false, err
	}
	sortedFiles := append([]string(nil), absPaths...)
	sort.Strings(sortedFiles)
	sortedDeps := append([]string(nil), absDepPaths...)
	sort.Strings(sortedDeps)
	sortedMetals := append([]string(nil), absMetalPaths...)
	sort.Strings(sortedMetals)
	key := strings.Join(sortedFiles, "\x00") + "\x01" + strings.Join(sortedDeps, "\x00")
	if len(sortedMetals) > 0 {
		key += "\x02" + strings.Join(sortedMetals, "\x00")
	}

	h := sha256.New()
	_, _ = fmt.Fprintf(h, "autospm=%t\x00hotpatch=%t\x00nodebug=%t\x00opt=%t\x00nowarn=%t\x00target=%s\x00whole=%t\x00stack=%d\x00",
		copts.AutoSPM, !copts.DisableHotPatch, copts.NoDebug, copts.Optimize,
		copts.SuppressWarnings, copts.DeploymentTarget, copts.WholeTarget, copts.StackSize)
	for _, p := range sortedFiles {
		if v, ok := absVirtual[p]; ok {
			_, _ = h.Write([]byte("vf\x00" + p + "\x00" + v + "\x00"))
			continue
		}
		if err := hashFile(h, "f", p); err != nil {
			return nil, 0, false, err
		}
	}
	for _, p := range sortedDeps {
		if v, ok := absVirtual[p]; ok {
			_, _ = h.Write([]byte("vd\x00" + p + "\x00" + v + "\x00"))
			continue
		}
		if err := hashFile(h, "d", p); err != nil {
			return nil, 0, false, err
		}
	}
	for _, p := range sortedMetals {
		if v, ok := absVirtual[p]; ok {
			_, _ = h.Write([]byte("vm\x00" + p + "\x00" + v + "\x00"))
			continue
		}
		if err := hashFile(h, "m", p); err != nil {
			return nil, 0, false, err
		}
	}
	if len(absVirtual) > 0 {
		vKeys := make([]string, 0, len(absVirtual))
		for k := range absVirtual {
			vKeys = append(vKeys, k)
		}
		sort.Strings(vKeys)
		for _, k := range vKeys {
			_, _ = h.Write([]byte("v\x00" + k + "\x00" + absVirtual[k] + "\x00"))
		}
	}
	contentHash := hex.EncodeToString(h.Sum(nil))

	st.mu.Lock()
	defer st.mu.Unlock()

	entry := st.bundles[key]
	if entry != nil && entry.contentHash == contentHash && entry.dylibPath != "" {
		if !needsInProcess || entry.bundle != nil {
			st.bundleAccessSeq++
			entry.accessSeq = st.bundleAccessSeq
			return &compiledBundle{
				dylibPath: entry.dylibPath,
				previews:  entry.previews,
				bundle:    entry.bundle,
			}, 0, true, nil
		}
	}

	var seq int64 = 1
	var modName string
	if entry != nil {
		seq = entry.reloadSeq + 1
		modName = entry.moduleName
		if modName == "" && entry.bundle != nil {
			modName = entry.bundle.ModuleName
		}
	}
	salt := fmt.Sprintf("mcp%d", seq)

	if ctx == nil {
		ctx = context.Background()
	}
	finishProgress := copts.Progress.start(ctx, "compiling Swift previews")
	defer finishProgress("")

	if st.opts.RenderWorkerExe != "" && !needsInProcess && len(absVirtual) == 0 {
		workerOpts := copts
		workerOpts.MetalFiles = absMetalPaths
		wRes, wMS, unsupported, wErr := st.compileListInWorker(ctx, absPaths, absDepPaths, jobs, modName, salt, workerOpts)
		if wErr == nil {
			for i := range wRes.Previews {
				wRes.Previews[i].BundleIndex = i
			}
			st.bundleAccessSeq++
			st.bundles[key] = &cachedBundle{
				contentHash: contentHash,
				dylibPath:   wRes.DylibPath,
				moduleName:  wRes.ModuleName,
				sourceFiles: append(append([]string(nil), sortedFiles...), sortedDeps...),
				previews:    wRes.Previews,
				reloadSeq:   seq,
				accessSeq:   st.bundleAccessSeq,
			}
			st.pruneBundlesLocked(key)
			finishProgress("compile complete")
			return &compiledBundle{
				dylibPath: wRes.DylibPath,
				previews:  wRes.Previews,
			}, wMS, false, nil
		}
		if !unsupported {
			return nil, wMS, false, formatDiagnosticErr(wErr)
		}
		// Fall through to in-process compilation when the worker binary predates _compile-list or its flags.
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir:         st.opts.CacheDir,
		ModuleName:       modName,
		Salt:             salt,
		DepFiles:         absDepPaths,
		MetalFiles:       absMetalPaths,
		VirtualFiles:     absVirtual,
		AutoSPM:          copts.AutoSPM,
		Jobs:             jobs,
		DisableHotPatch:  copts.DisableHotPatch,
		NoDebug:          copts.NoDebug,
		Optimize:         copts.Optimize,
		SuppressWarnings: copts.SuppressWarnings,
		DeploymentTarget: copts.DeploymentTarget,
		WholeTarget:      copts.WholeTarget,
		StackSize:        copts.StackSize,
	}, absPaths...)
	elapsedMS := time.Since(start).Milliseconds()
	if err != nil {
		return nil, elapsedMS, false, formatDiagnosticErr(err)
	}

	entries := b.Entries()
	previews := make([]PreviewInfo, 0, len(entries))
	for i, e := range entries {
		previews = append(previews, PreviewInfo{
			Index:                i,
			BundleIndex:          i,
			Name:                 e.Name,
			Location:             e.Location(),
			FileID:               e.FileID,
			Line:                 e.Line,
			Layout:               e.Layout,
			FixedWidth:           e.FixedWidth,
			FixedHeight:          e.FixedHeight,
			PreferredColorScheme: e.PreferredColorScheme,
		})
	}

	st.bundleAccessSeq++
	st.bundles[key] = &cachedBundle{
		contentHash: contentHash,
		dylibPath:   b.DylibPath,
		moduleName:  b.ModuleName,
		sourceFiles: append(append([]string(nil), sortedFiles...), sortedDeps...),
		previews:    previews,
		bundle:      b,
		reloadSeq:   seq,
		accessSeq:   st.bundleAccessSeq,
	}
	st.pruneBundlesLocked(key)
	finishProgress("compile complete")
	return &compiledBundle{
		dylibPath: b.DylibPath,
		previews:  previews,
		bundle:    b,
	}, elapsedMS, false, nil
}

func formatDiagnosticErr(err error) error {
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

func (st *state) compileListInWorker(parentCtx context.Context, files, depFiles []string, jobs int, modName, salt string, copts bundleCompileOpts) (*compileListWorkerResult, int64, bool, error) {
	ctx, cancel := context.WithTimeout(parentCtx, 180*time.Second)
	defer cancel()

	args := []string{"_compile-list"}
	if st.opts.CacheDir != "" {
		args = append(args, "-cache-dir", st.opts.CacheDir)
	}
	if modName != "" {
		args = append(args, "-module-name", modName)
	}
	if salt != "" {
		args = append(args, "-salt", salt)
	}
	if jobs > 0 {
		args = append(args, "-jobs", strconv.Itoa(jobs))
	}
	if !copts.AutoSPM {
		args = append(args, "-auto-spm=false")
	}
	if copts.DisableHotPatch {
		args = append(args, "-disable-hot-patch")
	}
	if copts.NoDebug {
		args = append(args, "-no-debug")
	}
	if copts.Optimize {
		args = append(args, "-O")
	}
	if copts.SuppressWarnings {
		args = append(args, "-suppress-warnings")
	}
	if copts.DeploymentTarget != "" {
		args = append(args, "-deployment-target", copts.DeploymentTarget)
	}
	if copts.WholeTarget {
		args = append(args, "-whole-target")
	}
	if copts.StackSize > 0 {
		args = append(args, "-stack-size", strconv.Itoa(copts.StackSize))
	}
	for _, dep := range depFiles {
		args = append(args, "-dep", dep)
	}
	for _, m := range copts.MetalFiles {
		args = append(args, "-metal", m)
	}
	args = append(args, files...)

	start := time.Now()
	cmd := exec.CommandContext(ctx, st.opts.RenderWorkerExe, args...)
	var stdoutBuf, stderrBuf bytes.Buffer
	cmd.Stdout = &stdoutBuf
	cmd.Stderr = &stderrBuf
	err := cmd.Run()
	elapsedMS := time.Since(start).Milliseconds()
	if err != nil {
		stderrStr := strings.TrimSpace(stderrBuf.String())
		if strings.Contains(stderrStr, `unknown command "_compile-list"`) ||
			strings.Contains(stderrStr, "flag provided but not defined") {
			return nil, elapsedMS, true, err
		}
		detail := stderrStr
		if detail == "" {
			detail = strings.TrimSpace(stdoutBuf.String())
		}
		if detail != "" {
			return nil, elapsedMS, false, fmt.Errorf("compile/list failed in worker (%v): %s", err, detail)
		}
		return nil, elapsedMS, false, fmt.Errorf("compile/list crashed in worker (%v)", err)
	}

	var out compileListWorkerResult
	if err := json.Unmarshal(bytes.TrimSpace(stdoutBuf.Bytes()), &out); err != nil {
		return nil, elapsedMS, false, fmt.Errorf("parse _compile-list output: %w", err)
	}
	if out.CompileMS > 0 {
		elapsedMS = out.CompileMS
	}
	return &out, elapsedMS, false, nil
}

func absAll(paths []string) ([]string, error) {
	out := make([]string, len(paths))
	for i, p := range paths {
		abs, err := filepath.Abs(p)
		if err != nil {
			return nil, fmt.Errorf("resolve %q: %w", p, err)
		}
		out[i] = abs
	}
	return out, nil
}

func hashFile(h interface{ Write([]byte) (int, error) }, tag, path string) error {
	data, err := os.ReadFile(path)
	if err != nil {
		return fmt.Errorf("read %q: %w", path, err)
	}
	_, _ = h.Write([]byte(tag))
	_, _ = h.Write([]byte{0})
	_, _ = h.Write([]byte(path))
	_, _ = h.Write([]byte{0})
	_, _ = h.Write(data)
	_, _ = h.Write([]byte{0})
	return nil
}
