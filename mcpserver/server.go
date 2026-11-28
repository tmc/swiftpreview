//go:build darwin && arm64

package mcpserver

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"sort"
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
5. Use list_previews and render_preview to inspect and render individual #Preview blocks.`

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
	// used to execute PNG renders in an isolated child process
	// (`<exe> _render-dylib ...`). Isolating renders protects the MCP server
	// from Swift runtime traps (such as SIGTRAP / fatalError inside
	// ImageRenderer.cgImage) so crashes return tool errors instead of killing
	// the server.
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
	bundle      *preview.Bundle
	reloadSeq   int64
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
	if opts.AXTools {
		// axTools is a fixed list of known tools (see TestAXTools), so
		// this fails only on a programming mistake. Serve the preview
		// tools without them rather than failing the whole server.
		if err := registerAXTools(s); err != nil {
			log.Printf("mcpserver: %v", err)
		}
		s.AddReceivingMiddleware(st.axScope, st.axMainThread)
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

func (st *state) loadBundle(files []string) (bundle *preview.Bundle, compileMS int64, cached bool, err error) {
	if len(files) == 0 {
		return nil, 0, false, fmt.Errorf("at least one .swift file is required")
	}

	absPaths := make([]string, len(files))
	for i, f := range files {
		abs, err := filepath.Abs(f)
		if err != nil {
			return nil, 0, false, fmt.Errorf("resolve %q: %w", f, err)
		}
		absPaths[i] = abs
	}

	sortedKeyPaths := make([]string, len(absPaths))
	copy(sortedKeyPaths, absPaths)
	sort.Strings(sortedKeyPaths)
	key := strings.Join(sortedKeyPaths, "\x00")

	h := sha256.New()
	for _, p := range sortedKeyPaths {
		data, err := os.ReadFile(p)
		if err != nil {
			return nil, 0, false, fmt.Errorf("read %q: %w", p, err)
		}
		_, _ = h.Write([]byte(p))
		_, _ = h.Write([]byte{0})
		_, _ = h.Write(data)
		_, _ = h.Write([]byte{0})
	}
	contentHash := hex.EncodeToString(h.Sum(nil))

	st.mu.Lock()
	defer st.mu.Unlock()

	entry := st.bundles[key]
	if entry != nil && entry.contentHash == contentHash && entry.bundle != nil {
		return entry.bundle, 0, true, nil
	}

	var seq int64 = 1
	var modName string
	if entry != nil {
		seq = entry.reloadSeq + 1
		if entry.bundle != nil {
			modName = entry.bundle.ModuleName
		}
	}

	start := time.Now()
	b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir:   st.opts.CacheDir,
		ModuleName: modName,
		Salt:       fmt.Sprintf("mcp%d", seq),
	}, absPaths...)
	elapsedMS := time.Since(start).Milliseconds()
	if err != nil {
		return nil, elapsedMS, false, err
	}

	st.bundles[key] = &cachedBundle{
		contentHash: contentHash,
		bundle:      b,
		reloadSeq:   seq,
	}
	return b, elapsedMS, false, nil
}
