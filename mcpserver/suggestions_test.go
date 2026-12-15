//go:build darwin && arm64

package mcpserver

import (
	"context"
	"encoding/json"
	"image"
	"image/color"
	"image/png"
	"net"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	ui "github.com/tmc/swiftui"
)

func TestAutoColorSchemeAndLayoutDefaults(t *testing.T) {
	schemeCases := []struct {
		name      string
		requested string
		preferred string
		wantName  string
		wantUI    ui.ColorScheme
	}{
		{"default empty falls back to dark", "", "", "dark", ui.ColorSchemeDark},
		{"auto empty falls back to dark", "auto", "", "dark", ui.ColorSchemeDark},
		{"auto honors light", "auto", "light", "light", ui.ColorSchemeLight},
		{"empty honors light", "", "light", "light", ui.ColorSchemeLight},
		{"auto honors dark", "auto", "dark", "dark", ui.ColorSchemeDark},
		{"explicit light overrides dark", "light", "dark", "light", ui.ColorSchemeLight},
		{"explicit dark overrides light", "dark", "light", "dark", ui.ColorSchemeDark},
	}
	for _, tc := range schemeCases {
		t.Run(tc.name, func(t *testing.T) {
			gotName, gotUI := resolveColorScheme(tc.requested, tc.preferred)
			if gotName != tc.wantName || gotUI != tc.wantUI {
				t.Fatalf("resolveColorScheme(%q, %q) = (%q, %v), want (%q, %v)",
					tc.requested, tc.preferred, gotName, gotUI, tc.wantName, tc.wantUI)
			}
		})
	}

	if _, err := validateColorScheme("sepia"); err == nil {
		t.Fatal("expected error for invalid color_scheme")
	}

	t.Run("layout fixed applies when no explicit size", func(t *testing.T) {
		p := renderParams{width: defaultWidth, height: defaultHeight}
		applyEntryLayoutDefaults(&p, PreviewInfo{Layout: "fixed", FixedWidth: 320, FixedHeight: 180}, false, false)
		if p.width != 320 || p.height != 180 || p.fit {
			t.Fatalf("got %+v, want 320x180 fit=false", p)
		}
	})

	t.Run("layout sizeThatFits enables fit", func(t *testing.T) {
		p := renderParams{width: defaultWidth, height: defaultHeight}
		applyEntryLayoutDefaults(&p, PreviewInfo{Layout: "sizeThatFits"}, false, false)
		if !p.fit {
			t.Fatal("expected fit=true for sizeThatFits layout")
		}
	})

	t.Run("explicit size overrides entry layout", func(t *testing.T) {
		p := renderParams{width: 500, height: 300}
		applyEntryLayoutDefaults(&p, PreviewInfo{Layout: "fixed", FixedWidth: 320, FixedHeight: 180}, true, false)
		if p.width != 500 || p.height != 300 {
			t.Fatalf("explicit size was overwritten: %+v", p)
		}
	})

	t.Run("normalizeRenderParams capture options", func(t *testing.T) {
		p, err := normalizeRenderParams(
			320, 240, 2, "auto", "hosting", false, "p3", "", nil,
			false, false, false, false,
			"window", true, "300ms", true, true, true,
		)
		if err != nil {
			t.Fatalf("normalizeRenderParams: %v", err)
		}
		if !p.schemeAuto || p.captureMode != "window" || !p.includeWindowChrome || p.settle != 300*time.Millisecond || !p.disableAnimations || !p.inactiveWindow || !p.transparentBackground {
			t.Fatalf("unexpected renderParams: %+v", p)
		}
		if _, err := normalizeRenderParams(
			320, 240, 2, "auto", "hosting", false, "p3", "", nil,
			false, false, false, false,
			"bogus", false, "", false, false, false,
		); err == nil {
			t.Fatal("expected error for invalid capture_mode")
		}
	})
}

func TestOverrideAndOverflowReconciliation(t *testing.T) {
	ov := renderOverrides{
		ColorScheme:         "light",
		Width:               300,
		Height:              200,
		ExplicitSize:        true,
		CaptureMode:         "window",
		IncludeWindowChrome: true,
		Settle:              "250ms",
		DisableAnimations:   true,
		InactiveWindow:      true,
	}
	applied := ov.appliedOverrides()
	for _, want := range []string{
		"color_scheme=light",
		"size=300x200",
		"capture_mode=window",
		"include_window_chrome=true",
		"settle=250ms",
		"disable_animations=true",
		"inactive_window=true",
	} {
		if !slices.Contains(applied, want) {
			t.Errorf("appliedOverrides() = %v, missing %q", applied, want)
		}
	}

	// C14: intrinsic fitting size exceeds requested size -> truthful applied_overrides + warning.
	reconciled, warns := reconcileSizeOverrides(applied, 300, 200, 300, 200, 300, 420, false)
	if len(warns) == 0 || !strings.Contains(warns[0], "intrinsic fitting size") {
		t.Fatalf("expected intrinsic overflow warning, got %v", warns)
	}
	if !slices.Contains(reconciled, "size=300x200 (intrinsic=300x420)") {
		t.Errorf("reconciled applied_overrides = %v, want intrinsic annotation", reconciled)
	}

	// D1: VisualLintReport.recordOverflow flags intrinsic overflow.
	lint := &VisualLintReport{}
	if msg, ok := lint.recordOverflow(300, 200, 300, 420); !ok || !lint.IntrinsicOverflow || msg == "" {
		t.Fatalf("recordOverflow = (%q, %v), lint = %+v", msg, ok, lint)
	}

	// D2: lintPNG detects large pure-black horizontal bar on dark-gray background.
	dir := t.TempDir()
	barPNG := filepath.Join(dir, "blackbar.png")
	img := image.NewRGBA(image.Rect(0, 0, 200, 100))
	bg := color.RGBA{R: 30, G: 30, B: 30, A: 255}
	black := color.RGBA{R: 0, G: 0, B: 0, A: 255}
	for y := 0; y < 100; y++ {
		for x := 0; x < 200; x++ {
			if y >= 30 && y < 60 && x >= 10 && x < 190 {
				img.SetRGBA(x, y, black)
			} else {
				img.SetRGBA(x, y, bg)
			}
		}
	}
	f, err := os.Create(barPNG)
	if err != nil {
		t.Fatal(err)
	}
	if err := png.Encode(f, img); err != nil {
		_ = f.Close()
		t.Fatal(err)
	}
	_ = f.Close()

	rep := lintPNG(barPNG)
	if rep == nil || !rep.LargeBlackRegion {
		t.Fatalf("lintPNG(blackbar) = %+v, want LargeBlackRegion=true", rep)
	}
}

func TestPreviewFilteringSelectionAndDuplicates(t *testing.T) {
	all := []PreviewInfo{
		{Index: 0, BundleIndex: 0, Name: "Dep Card", FileID: "Mod/Dep.swift", Line: 5},
		{Index: 1, BundleIndex: 1, Name: "Revenue Card", FileID: "Mod/Main.swift", Line: 10},
		{Index: 2, BundleIndex: 2, Name: "Settings Panel", FileID: "Mod/Main.swift", Line: 25},
		{Index: 3, BundleIndex: 3, Name: "Revenue Card", FileID: "Mod/Main.swift", Line: 40},
	}

	// A1 & A2: dep previews excluded by default, target previews renumbered 0..2 with BundleIndex preserved.
	visible := filterTargetPreviews(all, []string{"/tmp/Main.swift"}, []string{"/tmp/Dep.swift"}, false)
	if len(visible) != 3 {
		t.Fatalf("filtered count = %d, want 3 (%+v)", len(visible), visible)
	}
	if visible[0].Index != 0 || visible[0].BundleIndex != 1 || visible[0].Name != "Revenue Card" {
		t.Errorf("visible[0] = %+v, want Index=0 BundleIndex=1 Name='Revenue Card'", visible[0])
	}
	if visible[1].Index != 1 || visible[1].BundleIndex != 2 {
		t.Errorf("visible[1] = %+v, want Index=1 BundleIndex=2", visible[1])
	}

	// includeDeps=true keeps all 4 entries.
	withDeps := filterTargetPreviews(all, []string{"/tmp/Main.swift"}, []string{"/tmp/Dep.swift"}, true)
	if len(withDeps) != 4 {
		t.Fatalf("withDeps count = %d, want 4", len(withDeps))
	}

	// A5: duplicate preview name warning.
	dups := duplicatePreviewWarnings(visible)
	if len(dups) != 1 || !strings.Contains(dups[0], "Revenue Card") {
		t.Fatalf("duplicatePreviewWarnings = %v, want 1 warning for Revenue Card", dups)
	}

	// A3: exact, case-insensitive, slug, unique substring, and ambiguous substring.
	uniqueList := visible[:2] // "Revenue Card", "Settings Panel"
	if idx, _, err := selectPreviewInfo(uniqueList, "revenue card", 0); err != nil || idx != 0 {
		t.Errorf("case-insensitive match = (%d, %v), want (0, nil)", idx, err)
	}
	if idx, _, err := selectPreviewInfo(uniqueList, "settings-panel", 0); err != nil || idx != 1 {
		t.Errorf("slug match = (%d, %v), want (1, nil)", idx, err)
	}
	if idx, _, err := selectPreviewInfo(uniqueList, "rev", 0); err != nil || idx != 0 {
		t.Errorf("unique substring match = (%d, %v), want (0, nil)", idx, err)
	}
	if _, _, err := selectPreviewInfo(uniqueList, "e", 0); err == nil || !strings.Contains(err.Error(), "ambiguous") {
		t.Errorf("ambiguous substring err = %v, want ambiguous error", err)
	}

	// A4: stable gallery tile IDs <id>-<file-stem>-<name-slug>.
	if got := stableGalleryTileID("nlm", "/tmp/MindMap.swift", "Node Graph"); got != "nlm-mindmap-node-graph" {
		t.Errorf("stableGalleryTileID = %q, want %q", got, "nlm-mindmap-node-graph")
	}
	if got := stableGalleryTileID("", "/tmp/Card.swift", "Card"); got != "card" {
		t.Errorf("stableGalleryTileID dedup = %q, want %q", got, "card")
	}
}

func TestXcodeBridgeStepTimeouts(t *testing.T) {
	dir := t.TempDir()
	swiftFile := filepath.Join(dir, "Sample.swift")
	if err := os.WriteFile(swiftFile, []byte("import SwiftUI\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	// 1. Mock bridge that hangs on initialize (simulates Xcode permission prompt stall).
	stallInit := filepath.Join(dir, "stall-init.sh")
	if err := os.WriteFile(stallInit, []byte("#!/bin/sh\nsleep 5\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("SWIFTPREVIEW_XCODE_MCPBRIDGE", stallInit)
	t.Setenv("SWIFTPREVIEW_XCODE_INIT_TIMEOUT", "150ms")
	t.Setenv("SWIFTPREVIEW_XCODE_RENDER_TIMEOUT", "150ms")

	st := &state{}
	_, _, err := st.renderViaXcodeBridge(context.Background(), RenderPreviewInput{Files: []string{swiftFile}})
	if err == nil || !strings.Contains(err.Error(), "approve in Xcode") || !strings.Contains(err.Error(), "initialize timed out") {
		t.Fatalf("stall-init err = %v, want initialize timed out + approve in Xcode", err)
	}

	// 2. Mock bridge that responds to initialize then stalls on tools/call RenderPreview.
	stallRender := filepath.Join(dir, "stall-render.sh")
	script := `#!/bin/sh
IFS= read -r _line
printf '{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{}}}\n'
sleep 5
`
	if err := os.WriteFile(stallRender, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("SWIFTPREVIEW_XCODE_MCPBRIDGE", stallRender)
	t.Setenv("SWIFTPREVIEW_XCODE_INIT_TIMEOUT", "3s")
	t.Setenv("SWIFTPREVIEW_XCODE_RENDER_TIMEOUT", "150ms")

	_, _, err = st.renderViaXcodeBridge(context.Background(), RenderPreviewInput{Files: []string{swiftFile}})
	if err == nil || !strings.Contains(err.Error(), "approve in Xcode") || !strings.Contains(err.Error(), "RenderPreview timed out") {
		t.Fatalf("stall-render err = %v, want RenderPreview timed out + approve in Xcode", err)
	}
}

func TestShowPreviewCtlFallback(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	swiftFile := filepath.Join(dir, "Demo.swift")
	if err := os.WriteFile(swiftFile, []byte("// mock\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Fast mock _compile-list worker so no swiftc invocation is needed.
	workerPath := filepath.Join(dir, "mock-worker.sh")
	workerScript := `#!/bin/sh
printf '{"compile_ms":7,"dylib_path":"/tmp/mock-show.dylib","module_name":"MockShow","previews":[{"index":0,"name":"Light Card","location":"Demo.swift:1","file_id":"Demo.swift","line":1,"preferred_color_scheme":"light"}]}\n'
`
	if err := os.WriteFile(workerPath, []byte(workerScript), 0o755); err != nil {
		t.Fatal(err)
	}

	// macOS Unix socket paths have a 104-byte limit; keep the socket dir short.
	sockDir, err := os.MkdirTemp("/tmp", "sp-ctl-*")
	if err != nil {
		t.Fatalf("mkdirtemp: %v", err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(sockDir) })

	startMockCtl := func(t *testing.T, sockName string, pid int) (string, *[]galleryCtlReq) {
		t.Helper()
		sockPath := filepath.Join(sockDir, sockName)
		ln, err := net.Listen("unix", sockPath)
		if err != nil {
			t.Fatalf("listen %s: %v", sockPath, err)
		}
		t.Cleanup(func() { _ = ln.Close() })
		var reqs []galleryCtlReq
		go func() {
			for {
				conn, err := ln.Accept()
				if err != nil {
					return
				}
				var req galleryCtlReq
				_ = json.NewDecoder(conn).Decode(&req)
				reqs = append(reqs, req)
				_ = json.NewEncoder(conn).Encode(galleryCtlResp{OK: true, PID: pid})
				_ = conn.Close()
			}
		}()
		return sockPath, &reqs
	}

	t.Run("attaches to running show window via ctl", func(t *testing.T) {
		ctlSock, reqs := startMockCtl(t, "swiftpreview-ctl-test.sock", 4242)
		st := &state{
			opts: Options{
				RenderWorkerExe: workerPath,
				CtlSocket:       ctlSock,
			},
			bundles: make(map[string]*cachedBundle),
		}
		_, out, err := st.handleShowPreview(ctx, nil, ShowPreviewInput{
			Files:  []string{swiftFile},
			Width:  400,
			Height: 300,
		})
		if err != nil {
			t.Fatalf("handleShowPreview(ctl_window): %v", err)
		}
		if out.AttachedVia != "ctl_window" || out.PID != 4242 || out.Socket == "" {
			t.Errorf("unexpected attach metadata: %+v", out)
		}
		if out.ColorSchemeUsed != "light" || out.Width != 400 || out.Height != 300 {
			t.Errorf("unexpected scheme/size: %+v", out)
		}
		var cmds []string
		for _, r := range *reqs {
			cmds = append(cmds, r.Command)
		}
		if !slices.Contains(cmds, "status") || !slices.Contains(cmds, "select") || !slices.Contains(cmds, "scheme") {
			t.Errorf("ctl commands = %v, want status, select, scheme", cmds)
		}
	})

	t.Run("attaches to running gallery via ctl", func(t *testing.T) {
		t.Setenv("TMPDIR", t.TempDir())
		galSock, reqs := startMockCtl(t, "swiftpreview-gallery-test.sock", 5353)
		st := &state{
			opts: Options{
				RenderWorkerExe: workerPath,
				CtlSocket:       filepath.Join(dir, "missing-ctl.sock"),
				GallerySocket:   galSock,
			},
			bundles: make(map[string]*cachedBundle),
		}
		_, out, err := st.handleShowPreview(ctx, nil, ShowPreviewInput{
			Files: []string{swiftFile},
		})
		if err != nil {
			t.Fatalf("handleShowPreview(ctl_gallery): %v", err)
		}
		if out.AttachedVia != "ctl_gallery" || out.PID != 5353 || out.Socket == "" {
			t.Errorf("unexpected gallery attach metadata: %+v", out)
		}
		var cmds []string
		for _, r := range *reqs {
			cmds = append(cmds, r.Command)
		}
		if !slices.Contains(cmds, "tile_upsert") || !slices.Contains(cmds, "select") {
			t.Errorf("gallery ctl commands = %v, want tile_upsert and select", cmds)
		}
	})
}

func TestSnippetImplicitDynamicArgs(t *testing.T) {
	noDyn := buildSnippetCompileArgs("/tmp/bin", "/tmp/main.swift", false)
	if slices.Contains(noDyn, "-enable-implicit-dynamic") {
		t.Errorf("implicitDynamic=false args = %v, should not contain -enable-implicit-dynamic", noDyn)
	}
	withDyn := buildSnippetCompileArgs("/tmp/bin", "/tmp/main.swift", true)
	if !slices.Contains(withDyn, "-Xfrontend") || !slices.Contains(withDyn, "-enable-implicit-dynamic") {
		t.Errorf("implicitDynamic=true args = %v, want -Xfrontend -enable-implicit-dynamic", withDyn)
	}
}

func TestMCPLifecycleLogAndAnnotationSubscription(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	logPath := filepath.Join(dir, "mcp-lifecycle.log")
	annPath := filepath.Join(dir, "swiftpreview-annotations.json")
	t.Setenv("SWIFTPREVIEW_MCP_LOG", logPath)

	srv := NewServer(Options{
		CacheDir:        t.TempDir(),
		AnnotationsPath: annPath,
	})

	updated := make(chan string, 4)
	client := mcp.NewClient(&mcp.Implementation{Name: "sub-test", Version: "0.0.1"}, &mcp.ClientOptions{
		ResourceUpdatedHandler: func(_ context.Context, req *mcp.ResourceUpdatedNotificationRequest) {
			if req != nil && req.Params != nil {
				updated <- req.Params.URI
			}
		},
	})

	st, ct := mcp.NewInMemoryTransports()
	srvSess, err := srv.Connect(ctx, SkillsTransport(st), nil)
	if err != nil {
		t.Fatalf("server connect: %v", err)
	}
	cliSess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		_ = srvSess.Close()
		t.Fatalf("client connect: %v", err)
	}

	// E13: subscribe to preview://live/human-selection, modify file, expect notification.
	if err := cliSess.Subscribe(ctx, &mcp.SubscribeParams{URI: humanSelectionResourceURI}); err != nil {
		t.Fatalf("Subscribe: %v", err)
	}
	time.Sleep(50 * time.Millisecond)
	if err := os.WriteFile(annPath, []byte(`[{"id":"a1","preview_name":"Card","note":"check padding"}]`), 0o644); err != nil {
		t.Fatalf("write annotations: %v", err)
	}
	select {
	case uri := <-updated:
		if uri != humanSelectionResourceURI {
			t.Errorf("ResourceUpdated URI = %q, want %q", uri, humanSelectionResourceURI)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for notifications/resources/updated")
	}

	_ = cliSess.Unsubscribe(ctx, &mcp.UnsubscribeParams{URI: humanSelectionResourceURI})
	_ = cliSess.Close()
	_ = srvSess.Close()

	// F5: verify lifecycle log recorded connect and close/drop events.
	data, err := os.ReadFile(logPath)
	if err != nil {
		t.Fatalf("read lifecycle log: %v", err)
	}
	logText := string(data)
	if !strings.Contains(logText, "event=connected") || !strings.Contains(logText, "event=closed") {
		t.Errorf("lifecycle log missing expected events:\n%s", logText)
	}
}
