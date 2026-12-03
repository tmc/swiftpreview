//go:build darwin && arm64

package agentui

import (
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

func init() { runtime.LockOSThread() }

// primitives is compiled as a dependency of every element file. Its own
// previews, and those of any other dependency, are skipped.
const primitives = "Primitives.swift"

type elementSpec struct {
	file string
	want []string
	// deps are compiled after Primitives.swift. Most elements need none.
	deps []string
	// width and height, when set, fix the expected render size in
	// points instead of the 640-wide preview surface.
	width, height float64
}

// agentAppDeps are the element files AgentApp.swift composes.
var agentAppDeps = []string{
	"AppChrome.swift", "Composer.swift", "RunControl.swift", "Permissions.swift",
	"DiffReview.swift", "LiveTerminal.swift", "FileTree.swift", "Transcript.swift",
	"Reasoning.swift", "Plan.swift", "Subagent.swift", "Terminal.swift", "Queue.swift",
}

var elementSpecs = []elementSpec{
	{file: "AgentApp.swift", want: []string{
		"Agent App",
		"Agent App · Light",
		"Agent App · Review",
	}, deps: agentAppDeps, width: 1280, height: 800},
	{file: "AppChrome.swift", want: []string{
		"Session Sidebar",
		"Session Sidebar · Collapsed",
		"Session Sidebar · Search",
		"Status Bar",
		"Notification Toasts",
		"Notification Toasts · Expanded",
	}},
	{file: "ChainofThought.swift", want: []string{
		"Chain of Thought",
		"Chain of Thought · Researching",
		"Chain of Thought · Steps",
		"Chain of Thought · Error",
		"Chain of Thought · Collapsed",
	}},
	{file: "Chat.swift", want: []string{
		"Chat",
		"Chat · Streaming",
		"Chat · Thread",
		"Chat · Failed command",
		"Chat · First reply",
		"Chat · Scrolled up",
	}},
	{file: "Checkpoint.swift", want: []string{
		"Checkpoint",
		"Checkpoint · Several",
		"Checkpoint · Restored",
		"Checkpoint · Markers",
	}},
	{file: "Confirmation.swift", want: []string{
		"Confirmation",
		"Confirmation · Description",
		"Confirmation · Running",
		"Confirmation · Approved",
		"Confirmation · Denied",
		"Confirmation · Queue",
	}},
	{file: "Composer.swift", want: []string{
		"Composer",
		"Composer · Mentions",
		"Composer · Slash Commands",
		"Composer · Attachments",
		"Composer · Running",
	}},
	{file: "Context.swift", want: []string{
		"Context",
		"Context · Closed",
		"Context · Near Limit",
		"Context · Streaming",
		"Context · In Prompt Input",
	}},
	{file: "DiffReview.swift", want: []string{
		"Diff Review",
		"Diff Review · Hunk accepted",
		"Diff Review · Split view",
		"Diff Review · Large change set",
		"Diff Review · Empty",
	}},
	{file: "FileTree.swift", want: []string{
		"File Tree",
		"File Tree · Changes",
	}},
	{file: "InlineCitation.swift", want: []string{
		"Inline Citation",
		"Inline Citation · Hover card",
		"Inline Citation · In a message",
	}},
	{file: "LiveTerminal.swift", want: []string{
		"LiveTerminal",
		"LiveTerminal · Streaming",
		"LiveTerminal · Exited",
		"LiveTerminal · Tabs",
		"LiveTerminal · Interrupted",
	}},
	{file: "Message.swift", want: []string{
		"Message",
		"Message · Feedback",
		"Message · Streaming",
		"Message · Avatar and header",
	}},
	{file: "ModelSelector.swift", want: []string{
		"Model Selector",
		"Model Selector · Model Menu",
		"Model Selector · Effort Menu",
		"Model Selector · Ghost Triggers",
	}},
	{file: "Permissions.swift", want: []string{
		"Permissions",
		"Permissions · Command approval",
		"Permissions · Edit approval",
		"Permissions · Deny with feedback",
		"Permissions · Rules",
		"Permissions · Interactive",
	}},
	{file: "Plan.swift", want: []string{
		"Plan",
		"Plan · Streaming",
		"Plan · Details",
		"Plan · Approval",
		"Plan · Collapsed",
	}},
	{file: "PromptInput.swift", want: []string{
		"Prompt Input",
		"Prompt Input · Attachments",
		"Prompt Input · Streaming",
		"Prompt Input · Model Menu",
		"Prompt Input · Submit States",
	}},
	{file: "Queue.swift", want: []string{
		"Queue",
		"Queue · In progress",
		"Queue · Descriptions",
		"Queue · Stopped",
	}},
	{file: "Reasoning.swift", want: []string{
		"Reasoning",
		"Reasoning · Streaming",
		"Reasoning · Open",
		"Reasoning · Duration",
		"Reasoning · Multiple Parts",
		"Reasoning · Waiting",
	}},
	{file: "RunControl.swift", want: []string{
		"Run Control",
		"Run Control · Interrupted",
		"Run Control · Rate Limited",
		"Run Control · Compacting",
		"Run Control · Error Retry",
	}},
	{file: "Sources.swift", want: []string{
		"Sources",
		"Sources · Collapsed",
		"Sources · Hostname fallback",
		"Sources · Streaming",
	}},
	{file: "StackTrace.swift", want: []string{
		"Stack Trace",
		"Stack Trace · Running",
		"Stack Trace · Frame Links",
		"Stack Trace · Usage",
	}},
	{file: "Subagent.swift", want: []string{
		"Subagent",
		"Subagent · Running",
		"Subagent · Details",
		"Subagent · Error",
		"Subagent · Collapsed",
	}},
	{file: "Suggestion.swift", want: []string{
		"Suggestion",
		"Suggestion · Sent",
		"Suggestion · Scrolled",
		"Suggestion · Research agent",
	}},
	{file: "Swarm.swift", want: []string{
		"Swarm",
		"Swarm · Current Swarm",
		"Swarm · Hive Map",
		"Swarm · Mentions Graph",
		"Swarm · Board",
		"Swarm · Members",
		"Swarm · Progress & Threads",
		"Swarm · Starting",
	}},
	{file: "SwarmTimeline.swift", want: []string{
		"Swarm · Progress Reel",
		"Swarm · Timeline Viewer",
		"Swarm · Stall & Alerts",
		"Swarm · Large Hive",
		"Swarm · Empty & Loading",
	}},
	{file: "Task.swift", want: []string{
		"Task",
		"Task · Running",
		"Task · Error",
		"Task · Several",
	}},
	{file: "Terminal.swift", want: []string{
		"Terminal",
		"Terminal · Running",
		"Terminal · Exit Code",
	}},
	{file: "TestResults.swift", want: []string{
		"Test Results",
		"Test Results · Running",
		"Test Results · Suites",
	}},
	{file: "Tool.swift", want: []string{
		"Tool",
		"Tool · Streaming",
		"Tool · States",
		"Tool · Output",
		"Tool · State Table",
		"Tool · Approval",
		"Tool · Sheet",
	}},
	{file: "Transcript.swift", want: []string{
		"Transcript",
		"Transcript · Search",
		"Transcript · Jump to latest",
		"Transcript · Collapsed history",
		"Transcript · Streaming",
	}},
}

const (
	renderScale = 2
	// renderWait matches swiftpreview render -at 1.5s, so streamed
	// previews are captured mid-stream.
	renderWait = 1500 * time.Millisecond
	// Each #Preview root is 640 points wide and 240 to 520 tall.
	wantWidth            = 640
	minHeight, maxHeight = 240, 520
)

type renderedPreview struct {
	name    string
	pngPath string
	result  swiftui.RenderResult
	err     error
}

type fileResult struct {
	file       string
	compileErr error
	previews   []renderedPreview
}

var (
	results  = map[string]fileResult{}
	setupErr error
)

// TestMain compiles and renders on the locked main thread, before the
// tests run on other goroutines. It renders only the files whose
// subtests -run selects, so go test -run TestElements/Swarm is quick.
func TestMain(m *testing.M) {
	flag.Parse()
	tmpDir, err := os.MkdirTemp("", "swiftpreview-agentui-test-")
	if err != nil {
		setupErr = err
		os.Exit(m.Run())
	}
	outDir := os.Getenv("SWIFTPREVIEW_AGENTUI_OUT")
	if outDir == "" {
		outDir = filepath.Join(tmpDir, "png")
	}
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		setupErr = fmt.Errorf("mkdir %s: %w", outDir, err)
	} else {
		results = renderAll(filepath.Join(tmpDir, "cache"), outDir)
	}
	code := m.Run()
	_ = os.RemoveAll(tmpDir)
	os.Exit(code)
}

// selected reports whether the -run pattern selects subtest sub of test.
func selected(test, sub string) bool {
	parts := strings.Split(flag.Lookup("test.run").Value.String(), "/")
	for i, name := range []string{test, sub} {
		if i >= len(parts) || parts[i] == "" {
			continue
		}
		if re, err := regexp.Compile(parts[i]); err == nil && !re.MatchString(name) {
			return false
		}
	}
	return true
}

func renderAll(cacheDir, outDir string) map[string]fileResult {
	out := map[string]fileResult{}
	for _, spec := range elementSpecs {
		if !selected("TestElements", strings.TrimSuffix(spec.file, ".swift")) {
			continue
		}
		res := fileResult{file: spec.file}
		bundle, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
			CacheDir: cacheDir,
			DepFiles: append([]string{primitives}, spec.deps...),
		}, spec.file)
		if err != nil {
			res.compileErr = err
			out[spec.file] = res
			continue
		}
		var entries []*preview.Entry
		for _, e := range bundle.Entries() {
			if filepath.Base(e.FileID) == spec.file {
				entries = append(entries, e)
			}
		}
		slices.SortFunc(entries, func(a, b *preview.Entry) int { return a.Line - b.Line })
		stem := strings.ToLower(strings.TrimSuffix(spec.file, ".swift"))
		for i, e := range entries {
			p := renderedPreview{
				name:    e.Name,
				pngPath: filepath.Join(outDir, fmt.Sprintf("%s-%d.png", stem, i)),
			}
			view := e.View().ColorScheme(swiftui.ColorSchemeDark)
			p.result, p.err = swiftui.RenderHostingPNG(p.pngPath, view, swiftui.RenderOptions{
				Scale: renderScale,
				Fit:   true,
				Wait:  renderWait,
				Dark:  true,
			})
			res.previews = append(res.previews, p)
		}
		out[spec.file] = res
	}
	return out
}

func TestElements(t *testing.T) {
	if setupErr != nil {
		t.Fatalf("setup: %v", setupErr)
	}
	for _, spec := range elementSpecs {
		t.Run(strings.TrimSuffix(spec.file, ".swift"), func(t *testing.T) {
			res, ok := results[spec.file]
			if !ok {
				t.Fatalf("%s was not rendered", spec.file)
			}
			if res.compileErr != nil {
				t.Fatalf("compile %s with %s: %v", spec.file, primitives, res.compileErr)
			}
			var got []string
			for _, p := range res.previews {
				got = append(got, p.name)
			}
			if !slices.Equal(got, spec.want) {
				t.Errorf("previews = %q, want %q", got, spec.want)
			}
			for _, p := range res.previews {
				checkPreview(t, spec, p)
			}
		})
	}
}

func checkPreview(t *testing.T, spec elementSpec, p renderedPreview) {
	t.Helper()
	if p.err != nil {
		t.Errorf("%q: render: %v", p.name, p.err)
		return
	}
	w, h := p.result.Width, p.result.Height
	switch {
	case spec.width > 0:
		if w != spec.width || h != spec.height {
			t.Errorf("%q: size %gx%g, want %gx%g", p.name, w, h, spec.width, spec.height)
		}
	case w != wantWidth || h < minHeight || h > maxHeight:
		t.Errorf("%q: size %gx%g, want %d wide and %d to %d tall", p.name, w, h, wantWidth, minHeight, maxHeight)
	}
	st, err := scanPNG(p.pngPath)
	if err != nil {
		t.Errorf("%q: %v", p.name, err)
		return
	}
	switch {
	case st.placeholder >= minPlaceholder:
		t.Errorf("%q: draws the unavailable placeholder (%d pixels): %s", p.name, st.placeholder, p.pngPath)
	case st.nonBackground < minContent:
		t.Errorf("%q: nearly blank (%d non-background pixels, want >= %d): %s", p.name, st.nonBackground, minContent, p.pngPath)
	}
	t.Logf("%q -> %s %+v", p.name, p.pngPath, st)
}

// pixelStats counts sampled pixels (every second row and column).
type pixelStats struct {
	// nonBackground differ from the top-left pixel.
	nonBackground int
	// placeholder match the yellow of the placeholder SwiftUI draws for
	// views it cannot render offscreen.
	placeholder int
}

const (
	minContent     = 2000
	minPlaceholder = 500
)

// placeholderYellow is the fill of SwiftUI's "unavailable" placeholder.
var placeholderYellow = color.NRGBA{255, 204, 0, 255}

func scanPNG(path string) (pixelStats, error) {
	var st pixelStats
	f, err := os.Open(path)
	if err != nil {
		return st, err
	}
	defer f.Close()
	img, err := png.Decode(f)
	if err != nil {
		return st, fmt.Errorf("decode %s: %w", path, err)
	}
	b := img.Bounds()
	bg := nrgba(img, b.Min)
	for y := b.Min.Y; y < b.Max.Y; y += 2 {
		for x := b.Min.X; x < b.Max.X; x += 2 {
			px := nrgba(img, image.Pt(x, y))
			if px.A == 0 {
				continue
			}
			if absDiff(px.R, bg.R) > 10 || absDiff(px.G, bg.G) > 10 || absDiff(px.B, bg.B) > 10 {
				st.nonBackground++
			}
			if px == placeholderYellow {
				st.placeholder++
			}
		}
	}
	return st, nil
}

func nrgba(img image.Image, p image.Point) color.NRGBA {
	return color.NRGBAModel.Convert(img.At(p.X, p.Y)).(color.NRGBA)
}

func absDiff(a, b uint8) uint8 {
	if a > b {
		return a - b
	}
	return b - a
}
