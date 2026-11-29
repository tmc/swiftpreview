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
	"github.com/tmc/swiftui/preview"
)

const serverInstructions = `swiftpreview compiles, renders, and live-hosts unmodified SwiftUI #Preview files directly on macOS without Xcode.

Recommended workflow:
1. Read the baked-in skills first (via MCP prompts, skill://<name>/SKILL.md resources (MCP Skills extension), or list_skills / get_skill tools) for preview rules, Swift conventions, and Swift Charts design guidance.
2. Use edit_and_render to apply an edit, compile, and receive an inline PNG preview in a single round-trip (pass show_window: true when running with -window to also hot-reload the live interactive window with @State preserved). On compile failure, full swiftc diagnostics are returned immediately so you can fix and retry.
3. Use show_preview to display or switch previews in the live interactive macOS window without saving a PNG.
4. Use render_all_previews to snapshot every #Preview block in a file set at once.
5. Use list_previews and render_preview to inspect and render individual #Preview blocks (with optional include_accessibility_tree, include_view_hierarchy, accessibility_mode, and frames animation captures).
6. Use run_code_snippet to compile and execute standalone Swift snippets without Xcode.`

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
	// used to execute compilation, dylib discovery, and PNG renders in isolated
	// child processes (`<exe> _compile-list ...` and `<exe> _render-dylib ...`).
	// Isolating worker calls protects the MCP server from Swift runtime traps
	// during dlopen, static initialization, or rendering so crashes return tool
	// errors instead of killing the server.
	RenderWorkerExe string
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

type cachedBundle struct {
	contentHash string
	dylibPath   string
	moduleName  string
	previews    []PreviewInfo
	bundle      *preview.Bundle
	reloadSeq   int64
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

type state struct {
	opts    Options
	mu      sync.Mutex
	bundles map[string]*cachedBundle
}

// NewServer constructs a configured MCP server with preview tools and all
// embedded skills registered as MCP prompts, resources, and tools.
// It declares the MCP Skills extension, whose methods are answered by
// [SkillsTransport]; serve it over a transport wrapped with that function.
func NewServer(opts Options) *mcp.Server {
	if opts.Name == "" {
		opts.Name = "swiftpreview"
	}
	if opts.Version == "" {
		opts.Version = "0.1.0"
	}

	caps := &mcp.ServerCapabilities{
		Tools:     &mcp.ToolCapabilities{},
		Prompts:   &mcp.PromptCapabilities{},
		Resources: &mcp.ResourceCapabilities{},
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
		Instructions: instructions,
		Capabilities: caps,
	})

	st := &state{
		opts:    opts,
		bundles: make(map[string]*cachedBundle),
	}

	st.registerSkills(s)
	st.registerPreviewTools(s)
	st.registerSnippetTool(s)
	if opts.AXTools {
		// axTools is a fixed list of known tools (see TestAXTools), so
		// this fails only on a programming mistake. Serve the preview
		// tools without them rather than failing the whole server.
		if err := registerAXTools(s); err != nil {
			log.Printf("mcpserver: %v", err)
		}
		s.AddReceivingMiddleware(st.axScope, st.axMainThread, st.deferAXTools)
	}
	return s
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

func (st *state) resolveBundle(files, depFiles []string, jobs int, needsInProcess bool) (res *compiledBundle, compileMS int64, cached bool, err error) {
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

	sortedFiles := append([]string(nil), absPaths...)
	sort.Strings(sortedFiles)
	sortedDeps := append([]string(nil), absDepPaths...)
	sort.Strings(sortedDeps)
	key := strings.Join(sortedFiles, "\x00") + "\x01" + strings.Join(sortedDeps, "\x00")

	h := sha256.New()
	for _, p := range sortedFiles {
		if err := hashFile(h, "f", p); err != nil {
			return nil, 0, false, err
		}
	}
	for _, p := range sortedDeps {
		if err := hashFile(h, "d", p); err != nil {
			return nil, 0, false, err
		}
	}
	contentHash := hex.EncodeToString(h.Sum(nil))

	st.mu.Lock()
	defer st.mu.Unlock()

	entry := st.bundles[key]
	if entry != nil && entry.contentHash == contentHash && entry.dylibPath != "" {
		if !needsInProcess || entry.bundle != nil {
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

	if st.opts.RenderWorkerExe != "" && !needsInProcess {
		wRes, wMS, unsupported, wErr := st.compileListInWorker(absPaths, absDepPaths, jobs, modName, salt)
		if wErr == nil {
			st.bundles[key] = &cachedBundle{
				contentHash: contentHash,
				dylibPath:   wRes.DylibPath,
				moduleName:  wRes.ModuleName,
				previews:    wRes.Previews,
				reloadSeq:   seq,
			}
			return &compiledBundle{
				dylibPath: wRes.DylibPath,
				previews:  wRes.Previews,
			}, wMS, false, nil
		}
		if !unsupported {
			return nil, wMS, false, wErr
		}
		// Fall through to in-process compilation when the worker binary predates _compile-list.
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir:   st.opts.CacheDir,
		ModuleName: modName,
		Salt:       salt,
		DepFiles:   absDepPaths,
		Jobs:       jobs,
	}, absPaths...)
	elapsedMS := time.Since(start).Milliseconds()
	if err != nil {
		return nil, elapsedMS, false, err
	}

	entries := b.Entries()
	previews := make([]PreviewInfo, 0, len(entries))
	for i, e := range entries {
		previews = append(previews, PreviewInfo{
			Index:    i,
			Name:     e.Name,
			Location: e.Location(),
			FileID:   e.FileID,
			Line:     e.Line,
		})
	}

	st.bundles[key] = &cachedBundle{
		contentHash: contentHash,
		dylibPath:   b.DylibPath,
		moduleName:  b.ModuleName,
		previews:    previews,
		bundle:      b,
		reloadSeq:   seq,
	}
	return &compiledBundle{
		dylibPath: b.DylibPath,
		previews:  previews,
		bundle:    b,
	}, elapsedMS, false, nil
}

func (st *state) compileListInWorker(files, depFiles []string, jobs int, modName, salt string) (*compileListWorkerResult, int64, bool, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 180*time.Second)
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
	for _, dep := range depFiles {
		args = append(args, "-dep", dep)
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
		if strings.Contains(stderrStr, `unknown command "_compile-list"`) {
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
