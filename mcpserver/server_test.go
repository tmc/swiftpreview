//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"encoding/json"
	"image"
	"image/color"
	"image/png"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/skills"
	"github.com/tmc/swiftui/preview"
)

var testDispatcher *MainDispatcher

func TestMain(m *testing.M) {
	runtime.LockOSThread()
	testDispatcher = NewMainDispatcher()

	codeCh := make(chan int, 1)
	go func() {
		code := m.Run()
		testDispatcher.Stop()
		codeCh <- code
	}()

	testDispatcher.Run(context.Background())
	os.Exit(<-codeCh)
}

const testPreviewSwift = `import SwiftUI

struct SampleCard: View {
    var title: String
    var tint: Color

    var body: some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.title.bold())
                .foregroundStyle(.white)
            RoundedRectangle(cornerRadius: 12)
                .fill(tint)
                .frame(width: 180, height: 60)
        }
        .padding(24)
        .frame(width: 320, height: 200)
        .background(Color.black)
    }
}

#Preview("Primary Card") {
    SampleCard(title: "Hello", tint: .blue)
}

#Preview("Secondary Card") {
    SampleCard(title: "Second", tint: .green)
}
`

func startTestSession(t *testing.T) (*mcp.ClientSession, func()) {
	t.Helper()
	ctx := context.Background()

	srv := NewServer(Options{
		CacheDir:     t.TempDir(),
		RenderOnMain: testDispatcher.Dispatch,
	})
	client := mcp.NewClient(&mcp.Implementation{
		Name:    "test-client",
		Version: "0.0.1",
	}, nil)

	serverTransport, clientTransport := mcp.NewInMemoryTransports()
	srvSession, err := srv.Connect(ctx, SkillsTransport(serverTransport), nil)
	if err != nil {
		t.Fatalf("server connect: %v", err)
	}
	clientSession, err := client.Connect(ctx, clientTransport, nil)
	if err != nil {
		_ = srvSession.Close()
		t.Fatalf("client connect: %v", err)
	}
	cleanup := func() {
		_ = clientSession.Close()
		_ = srvSession.Close()
	}
	return clientSession, cleanup
}

func TestServerDiscoveryAndSkills(t *testing.T) {
	ctx := context.Background()
	session, cleanup := startTestSession(t)
	defer cleanup()

	// 1. Verify all expected tools are registered.
	toolsRes, err := session.ListTools(ctx, nil)
	if err != nil {
		t.Fatalf("ListTools: %v", err)
	}
	toolNames := make(map[string]bool, len(toolsRes.Tools))
	toolsByName := make(map[string]*mcp.Tool, len(toolsRes.Tools))
	for _, tool := range toolsRes.Tools {
		toolNames[tool.Name] = true
		toolsByName[tool.Name] = tool
	}
	coreAlwaysLoad := []string{
		"list_previews",
		"render_preview",
		"render_all_previews",
		"edit_and_render",
		"compare_preview",
		"show_preview",
		"run_code_snippet",
	}
	for _, want := range append(append([]string(nil), coreAlwaysLoad...), "list_skills", "get_skill") {
		if !toolNames[want] {
			t.Errorf("missing tool %q in ListTools", want)
		}
	}
	for _, name := range coreAlwaysLoad {
		tool := toolsByName[name]
		if tool == nil {
			continue
		}
		if v, ok := tool.Meta["anthropic/alwaysLoad"].(bool); !ok || !v {
			t.Errorf("tool %q _meta[anthropic/alwaysLoad] = %v (%T), want true", name, tool.Meta["anthropic/alwaysLoad"], tool.Meta["anthropic/alwaysLoad"])
		}
	}
	for _, deferred := range []string{"list_skills", "get_skill"} {
		if tool := toolsByName[deferred]; tool != nil {
			if _, ok := tool.Meta["anthropic/alwaysLoad"]; ok {
				t.Errorf("deferred tool %q unexpectedly sets anthropic/alwaysLoad", deferred)
			}
		}
	}

	// 2. Verify prompts match skills.Catalog().
	catalog := skills.Catalog()
	if len(catalog) == 0 {
		t.Fatal("skills.Catalog() returned 0 skills")
	}

	promptsRes, err := session.ListPrompts(ctx, nil)
	if err != nil {
		t.Fatalf("ListPrompts: %v", err)
	}
	promptNames := make(map[string]bool, len(promptsRes.Prompts))
	for _, p := range promptsRes.Prompts {
		promptNames[p.Name] = true
	}
	for _, sk := range catalog {
		want := skillPromptName(sk.Name)
		if !promptNames[want] {
			t.Errorf("missing prompt %q for skill %q", want, sk.Name)
		}
	}

	promptRes, err := session.GetPrompt(ctx, &mcp.GetPromptParams{Name: "preview_rules"})
	if err != nil {
		t.Fatalf("GetPrompt(preview_rules): %v", err)
	}
	if len(promptRes.Messages) == 0 {
		t.Fatal("GetPrompt(preview_rules) returned no messages")
	}

	// 3. Verify resources and ReadResource.
	resourcesRes, err := session.ListResources(ctx, nil)
	if err != nil {
		t.Fatalf("ListResources: %v", err)
	}
	resourceURIs := make(map[string]bool, len(resourcesRes.Resources))
	for _, r := range resourcesRes.Resources {
		resourceURIs[r.URI] = true
	}
	wantURI := "skill://preview-rules/SKILL.md"
	if !resourceURIs[wantURI] {
		t.Errorf("missing resource %q in ListResources", wantURI)
	}

	readRes, err := session.ReadResource(ctx, &mcp.ReadResourceParams{URI: wantURI})
	if err != nil {
		t.Fatalf("ReadResource(%s): %v", wantURI, err)
	}
	wantFile, err := skills.ReadFile("preview-rules", "SKILL.md")
	if err != nil {
		t.Fatalf("skills.ReadFile: %v", err)
	}
	if len(readRes.Contents) != 1 || readRes.Contents[0].Text != string(wantFile) {
		t.Fatalf("ReadResource(%s) content mismatch", wantURI)
	}
	if readRes.Contents[0].MIMEType != "text/markdown" {
		t.Errorf("ReadResource MIME = %q, want text/markdown", readRes.Contents[0].MIMEType)
	}

	// 4. Verify list_skills and get_skill tools.
	listSkillsRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name:      "list_skills",
		Arguments: map[string]any{},
	})
	if err != nil {
		t.Fatalf("CallTool(list_skills): %v", err)
	}
	if listSkillsRes.IsError {
		t.Fatalf("list_skills returned tool error: %+v", listSkillsRes.Content)
	}

	getSkillRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name:      "get_skill",
		Arguments: map[string]any{"name": "preview_rules"},
	})
	if err != nil {
		t.Fatalf("CallTool(get_skill): %v", err)
	}
	if getSkillRes.IsError {
		t.Fatalf("get_skill returned tool error: %+v", getSkillRes.Content)
	}
	wantContent, err := skills.Read("preview-rules")
	if err != nil {
		t.Fatalf("skills.Read: %v", err)
	}
	var gotSkill GetSkillOutput
	unmarshalTextContent(t, getSkillRes, &gotSkill)
	if gotSkill.Name != "preview-rules" || gotSkill.Content != wantContent {
		t.Errorf("get_skill mismatch: got name=%q len=%d", gotSkill.Name, len(gotSkill.Content))
	}
}

func TestPreviewToolsEndToEnd(t *testing.T) {
	ctx := context.Background()
	session, cleanup := startTestSession(t)
	defer cleanup()

	workDir := t.TempDir()
	swiftPath := filepath.Join(workDir, "SampleCard.swift")
	if err := os.WriteFile(swiftPath, []byte(testPreviewSwift), 0o644); err != nil {
		t.Fatalf("write swift file: %v", err)
	}

	// 1. list_previews (cold compile)
	listRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name:      "list_previews",
		Arguments: map[string]any{"files": []string{swiftPath}},
	})
	if err != nil {
		t.Fatalf("list_previews: %v", err)
	}
	if listRes.IsError {
		t.Fatalf("list_previews error: %s", extractText(listRes))
	}
	var listOut ListPreviewsOutput
	unmarshalTextContent(t, listRes, &listOut)
	if len(listOut.Previews) != 2 {
		t.Fatalf("got %d previews, want 2: %+v", len(listOut.Previews), listOut.Previews)
	}
	if listOut.Previews[0].Name != "Primary Card" || listOut.Previews[1].Name != "Secondary Card" {
		t.Errorf("unexpected preview names: %+v", listOut.Previews)
	}
	if listOut.DylibPath == "" {
		t.Error("expected non-empty dylib_path")
	}

	// 2. render_preview (should hit bundle cache and return inline PNG)
	outPNG := filepath.Join(workDir, "primary.png")
	renderRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":        []string{swiftPath},
			"name":         "Primary Card",
			"width":        320,
			"height":       200,
			"scale":        1,
			"color_scheme": "dark",
			"out_path":     outPNG,
		},
	})
	if err != nil {
		t.Fatalf("render_preview: %v", err)
	}
	if renderRes.IsError {
		t.Fatalf("render_preview error: %s", extractText(renderRes))
	}
	var renderOut RenderPreviewOutput
	unmarshalTextContent(t, renderRes, &renderOut)
	if !renderOut.Cached {
		t.Errorf("expected second call on unchanged file to be cached")
	}
	if renderOut.Name != "Primary Card" || renderOut.PNGPath != outPNG {
		t.Errorf("unexpected render output: %+v", renderOut)
	}
	origPNGBytes := extractImagePNG(t, renderRes)
	img, err := png.Decode(bytes.NewReader(origPNGBytes))
	if err != nil {
		t.Fatalf("decode render_preview PNG: %v", err)
	}
	if img.Bounds().Dx() != 320 || img.Bounds().Dy() != 200 {
		t.Errorf("PNG dimensions = %dx%d, want 320x200", img.Bounds().Dx(), img.Bounds().Dy())
	}

	// 3. render_all_previews
	allDir := filepath.Join(workDir, "all")
	allRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_all_previews",
		Arguments: map[string]any{
			"files":   []string{swiftPath},
			"out_dir": allDir,
			"width":   320,
			"height":  200,
			"scale":   1,
		},
	})
	if err != nil {
		t.Fatalf("render_all_previews: %v", err)
	}
	if allRes.IsError {
		t.Fatalf("render_all_previews error: %s", extractText(allRes))
	}
	var allOut RenderAllPreviewsOutput
	unmarshalTextContent(t, allRes, &allOut)
	if len(allOut.Previews) != 2 {
		t.Fatalf("render_all_previews got %d items, want 2", len(allOut.Previews))
	}
	for _, p := range allOut.Previews {
		if p.Error != "" {
			t.Errorf("preview %q failed: %s", p.Name, p.Error)
		}
		data, err := os.ReadFile(p.PNGPath)
		if err != nil {
			t.Errorf("read %s: %v", p.PNGPath, err)
			continue
		}
		if _, err := png.Decode(bytes.NewReader(data)); err != nil {
			t.Errorf("decode %s: %v", p.PNGPath, err)
		}
	}

	// 4. edit_and_render: missing target does not corrupt file
	missingTargetRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "edit_and_render",
		Arguments: map[string]any{
			"file":        swiftPath,
			"target":      "THIS_DOES_NOT_EXIST",
			"replacement": "NOOP",
		},
	})
	if err != nil {
		t.Fatalf("edit_and_render (missing target): %v", err)
	}
	if !missingTargetRes.IsError {
		t.Fatal("expected IsError=true when target is missing")
	}
	afterMissing, err := os.ReadFile(swiftPath)
	if err != nil || string(afterMissing) != testPreviewSwift {
		t.Fatalf("file was modified despite missing target")
	}

	// 5. edit_and_render: valid edit changes rendered PNG
	editedRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "edit_and_render",
		Arguments: map[string]any{
			"file":         swiftPath,
			"target":       `SampleCard(title: "Hello", tint: .blue)`,
			"replacement":  `SampleCard(title: "Updated!", tint: .red)`,
			"preview_name": "Primary Card",
			"width":        320,
			"height":       200,
			"scale":        1,
		},
	})
	if err != nil {
		t.Fatalf("edit_and_render (valid): %v", err)
	}
	if editedRes.IsError {
		t.Fatalf("edit_and_render (valid) error: %s", extractText(editedRes))
	}
	editedPNGBytes := extractImagePNG(t, editedRes)
	if _, err := png.Decode(bytes.NewReader(editedPNGBytes)); err != nil {
		t.Fatalf("decode edited PNG: %v", err)
	}
	if bytes.Equal(origPNGBytes, editedPNGBytes) {
		t.Error("expected edited PNG to differ from original PNG")
	}

	// 6. edit_and_render: bad Swift syntax returns swiftc diagnostics
	badSyntaxRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "edit_and_render",
		Arguments: map[string]any{
			"file":        swiftPath,
			"target":      `SampleCard(title: "Updated!", tint: .red)`,
			"replacement": `SampleCard(title: undefinedIdentifier, tint: .red)`,
		},
	})
	if err != nil {
		t.Fatalf("edit_and_render (bad syntax): %v", err)
	}
	if !badSyntaxRes.IsError {
		t.Fatal("expected IsError=true on Swift compile error")
	}
	errText := extractText(badSyntaxRes)
	if !strings.Contains(errText, "undefinedIdentifier") {
		t.Errorf("expected swiftc diagnostic mentioning undefinedIdentifier, got:\n%s", errText)
	}
}

func TestShowPreviewTool(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	swiftPath := filepath.Join(dir, "ShowSample.swift")
	if err := os.WriteFile(swiftPath, []byte(testPreviewSwift), 0o644); err != nil {
		t.Fatal(err)
	}

	var calls int
	var gotIndex int
	var gotDark bool
	srv := NewServer(Options{
		CacheDir:     t.TempDir(),
		RenderOnMain: testDispatcher.Dispatch,
		OnShowPreview: func(b *preview.Bundle, index int, dark bool) (bool, error) {
			calls++
			gotIndex = index
			gotDark = dark
			return calls > 1, nil
		},
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "show-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	srvSess, err := srv.Connect(ctx, st, nil)
	if err != nil {
		t.Fatalf("server connect: %v", err)
	}
	defer func() { _ = srvSess.Close() }()
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	res, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "show_preview",
		Arguments: map[string]any{
			"files":        []string{swiftPath},
			"name":         "Secondary Card",
			"color_scheme": "light",
		},
	})
	if err != nil {
		t.Fatalf("show_preview: %v", err)
	}
	if res.IsError {
		t.Fatalf("show_preview returned error: %s", extractText(res))
	}
	var showOut ShowPreviewOutput
	unmarshalTextContent(t, res, &showOut)
	if showOut.Index != 1 || showOut.Name != "Secondary Card" || showOut.ColorScheme != "light" {
		t.Errorf("unexpected show_preview output: %+v", showOut)
	}
	if calls != 1 || gotIndex != 1 || gotDark {
		t.Errorf("OnShowPreview got calls=%d index=%d dark=%v, want 1, 1, false", calls, gotIndex, gotDark)
	}

	renderRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":       []string{swiftPath},
			"index":       0,
			"show_window": true,
		},
	})
	if err != nil {
		t.Fatalf("render_preview(show_window): %v", err)
	}
	if renderRes.IsError {
		t.Fatalf("render_preview(show_window) error: %s", extractText(renderRes))
	}
	var renderOut RenderPreviewOutput
	unmarshalTextContent(t, renderRes, &renderOut)
	if !renderOut.WindowShown || !renderOut.HotPatched {
		t.Errorf("expected WindowShown=true HotPatched=true, got %+v", renderOut)
	}
	if calls != 2 || gotIndex != 0 || !gotDark {
		t.Errorf("OnShowPreview got calls=%d index=%d dark=%v, want 2, 0, true", calls, gotIndex, gotDark)
	}
}

func TestCrashIsolatedRenderSubprocess(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()

	// Build the swiftpreview binary so RenderWorkerExe isolates ImageRenderer
	// traps in a child process.
	binPath := filepath.Join(dir, "swiftpreview")
	buildCmd := exec.Command("go", "build", "-o", binPath, "..")
	buildCmd.Env = append(os.Environ(), "CGO_ENABLED=0")
	if out, err := buildCmd.CombinedOutput(); err != nil {
		t.Fatalf("build swiftpreview worker: %v\n%s", err, string(out))
	}

	// Repro: Swift Charts .chartYScale(type: .log) with a 0 value triggers a
	// Swift runtime SIGTRAP inside ImageRenderer.cgImage.
	const logZeroSwift = `import SwiftUI
import Charts

#Preview("Log Zero Trap") {
    Chart {
        LineMark(x: .value("X", 0), y: .value("Y", 0.0))
        LineMark(x: .value("X", 1), y: .value("Y", 10.0))
    }
    .chartYScale(type: .log)
    .frame(width: 300, height: 200)
}

#Preview("Healthy Chart") {
    Chart {
        LineMark(x: .value("X", 0), y: .value("Y", 1.0))
        LineMark(x: .value("X", 1), y: .value("Y", 10.0))
    }
    .chartYScale(type: .log)
    .frame(width: 300, height: 200)
}
`
	swiftPath := filepath.Join(dir, "LogZero.swift")
	if err := os.WriteFile(swiftPath, []byte(logZeroSwift), 0o644); err != nil {
		t.Fatal(err)
	}

	srv := NewServer(Options{
		CacheDir:        t.TempDir(),
		RenderOnMain:    testDispatcher.Dispatch,
		RenderWorkerExe: binPath,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "crash-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	srvSess, err := srv.Connect(ctx, st, nil)
	if err != nil {
		t.Fatalf("server connect: %v", err)
	}
	defer func() { _ = srvSess.Close() }()
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	// 1. Trapping preview returns a clean MCP tool error instead of killing the server.
	trapRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files": []string{swiftPath},
			"name":  "Log Zero Trap",
		},
	})
	if err != nil {
		t.Fatalf("render_preview(Log Zero Trap) transport error (server died?): %v", err)
	}
	if !trapRes.IsError {
		t.Fatal("expected IsError=true when Swift Charts .log scale hits 0 value")
	}
	t.Logf("captured crash error cleanly: %s", extractText(trapRes))

	// 2. Server is still alive on the same session and renders the healthy preview cleanly.
	okRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files": []string{swiftPath},
			"name":  "Healthy Chart",
		},
	})
	if err != nil {
		t.Fatalf("render_preview(Healthy Chart) after trap: %v", err)
	}
	if okRes.IsError {
		t.Fatalf("render_preview(Healthy Chart) returned error: %s", extractText(okRes))
	}
	_ = extractImagePNG(t, okRes)
}

func TestHostingRendererFitColorSpaceAndDepFiles(t *testing.T) {
	ctx := context.Background()
	session, cleanup := startTestSession(t)
	defer cleanup()

	workDir := t.TempDir()
	depPath := filepath.Join(workDir, "Tokens.swift")
	const depSwift = `import SwiftUI

enum DesignTokens {
    static let accent = Color(red: 0.15, green: 0.45, blue: 0.90)
    static let cardWidth: CGFloat = 320
    static let cardHeight: CGFloat = 180
}
`
	if err := os.WriteFile(depPath, []byte(depSwift), 0o644); err != nil {
		t.Fatal(err)
	}

	viewPath := filepath.Join(workDir, "ToggleCard.swift")
	const viewSwift = `import SwiftUI

struct ToggleCard: View {
    @State private var enabled = true

    var body: some View {
        VStack(spacing: 12) {
            Text("Hosting Renderer")
                .font(.headline)
                .foregroundStyle(.white)
            Toggle("Active", isOn: $enabled)
                .toggleStyle(.switch)
        }
        .padding(16)
        .frame(width: DesignTokens.cardWidth, height: DesignTokens.cardHeight)
        .background(DesignTokens.accent)
    }
}

#Preview("Toggle Card") {
    ToggleCard()
}
`
	if err := os.WriteFile(viewPath, []byte(viewSwift), 0o644); err != nil {
		t.Fatal(err)
	}

	// 1. list_previews with dep_files and jobs
	listRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "list_previews",
		Arguments: map[string]any{
			"files":     []string{viewPath},
			"dep_files": []string{depPath},
			"jobs":      2,
		},
	})
	if err != nil {
		t.Fatalf("list_previews: %v", err)
	}
	if listRes.IsError {
		t.Fatalf("list_previews error: %s", extractText(listRes))
	}
	var listOut ListPreviewsOutput
	unmarshalTextContent(t, listRes, &listOut)
	if len(listOut.Previews) != 1 || listOut.Previews[0].Name != "Toggle Card" {
		t.Fatalf("unexpected previews: %+v", listOut.Previews)
	}

	// 2. render_preview with default hosting renderer, fit=true, p3 color space, at=20ms
	outPNG := filepath.Join(workDir, "fit-hosting.png")
	renderRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":       []string{viewPath},
			"dep_files":   []string{depPath},
			"jobs":        2,
			"name":        "Toggle Card",
			"fit":         true,
			"scale":       1,
			"color_space": "p3",
			"at":          "20ms",
			"out_path":    outPNG,
		},
	})
	if err != nil {
		t.Fatalf("render_preview(hosting+fit): %v", err)
	}
	if renderRes.IsError {
		t.Fatalf("render_preview(hosting+fit) error: %s", extractText(renderRes))
	}
	var renderOut RenderPreviewOutput
	unmarshalTextContent(t, renderRes, &renderOut)
	if renderOut.Width != 320 || renderOut.Height != 180 {
		t.Errorf("fit dimensions = %.0fx%.0f, want 320x180", renderOut.Width, renderOut.Height)
	}
	if renderOut.ColorSpace == "" {
		t.Errorf("expected non-empty color_space")
	}
	if renderOut.VisualLint == nil {
		t.Fatalf("expected visual_lint report")
	}
	if renderOut.VisualLint.BlankFrame {
		t.Errorf("expected non-blank frame, got %+v", renderOut.VisualLint)
	}
	if renderOut.VisualLint.PlaceholderPixels != 0 {
		t.Errorf("hosting renderer should not emit placeholder pixels, got %+v", renderOut.VisualLint)
	}
	_ = extractImagePNG(t, renderRes)

	// 3. render_preview with srgb color space and imagerenderer fallback
	srgbRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":       []string{viewPath},
			"dep_files":   []string{depPath},
			"name":        "Toggle Card",
			"width":       320,
			"height":      180,
			"scale":       1,
			"renderer":    "imagerenderer",
			"color_space": "srgb",
		},
	})
	if err != nil {
		t.Fatalf("render_preview(imagerenderer): %v", err)
	}
	if srgbRes.IsError {
		t.Fatalf("render_preview(imagerenderer) error: %s", extractText(srgbRes))
	}
	var srgbOut RenderPreviewOutput
	unmarshalTextContent(t, srgbRes, &srgbOut)
	if srgbOut.ColorSpace != "srgb" {
		t.Errorf("imagerenderer color_space = %q, want srgb", srgbOut.ColorSpace)
	}
}

func TestVisualLint(t *testing.T) {
	dir := t.TempDir()

	writePNG := func(name string, img image.Image) string {
		p := filepath.Join(dir, name)
		f, err := os.Create(p)
		if err != nil {
			t.Fatal(err)
		}
		if err := png.Encode(f, img); err != nil {
			_ = f.Close()
			t.Fatal(err)
		}
		if err := f.Close(); err != nil {
			t.Fatal(err)
		}
		return p
	}

	// 1. Blank frame
	blank := image.NewRGBA(image.Rect(0, 0, 16, 16))
	for y := 0; y < 16; y++ {
		for x := 0; x < 16; x++ {
			blank.SetRGBA(x, y, color.RGBA{R: 20, G: 20, B: 20, A: 255})
		}
	}
	rep := lintPNG(writePNG("blank.png", blank))
	if rep == nil || !rep.BlankFrame || len(rep.Warnings) == 0 {
		t.Errorf("blank frame lint = %+v, want BlankFrame=true with warning", rep)
	}

	// 2. Placeholder-yellow pixels
	ph := image.NewRGBA(image.Rect(0, 0, 16, 16))
	for y := 0; y < 16; y++ {
		for x := 0; x < 16; x++ {
			if x < 8 && y < 8 {
				ph.SetRGBA(x, y, color.RGBA{R: 255, G: 204, B: 0, A: 255})
			} else {
				ph.SetRGBA(x, y, color.RGBA{R: 10, G: 10, B: 10, A: 255})
			}
		}
	}
	rep = lintPNG(writePNG("placeholder.png", ph))
	if rep == nil || rep.BlankFrame || rep.PlaceholderPixels != 64 || len(rep.Warnings) == 0 {
		t.Errorf("placeholder lint = %+v, want PlaceholderPixels=64 with warning", rep)
	}

	// 3. Healthy frame
	okImg := image.NewRGBA(image.Rect(0, 0, 16, 16))
	for y := 0; y < 16; y++ {
		for x := 0; x < 16; x++ {
			okImg.SetRGBA(x, y, color.RGBA{R: uint8(x * 16), G: uint8(y * 16), B: 120, A: 255})
		}
	}
	rep = lintPNG(writePNG("healthy.png", okImg))
	if rep == nil || rep.BlankFrame || rep.PlaceholderPixels != 0 || len(rep.Warnings) != 0 {
		t.Errorf("healthy lint = %+v, want clean report", rep)
	}
}

func TestCompileListWorkerIsolation(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()

	// Write a tiny valid PNG fixture that the mock worker copies into -out.
	fixturePNG := filepath.Join(dir, "fixture.png")
	img := image.NewRGBA(image.Rect(0, 0, 16, 16))
	for y := 0; y < 16; y++ {
		for x := 0; x < 16; x++ {
			img.SetRGBA(x, y, color.RGBA{R: uint8(x * 10), G: 80, B: 200, A: 255})
		}
	}
	f, err := os.Create(fixturePNG)
	if err != nil {
		t.Fatal(err)
	}
	if err := png.Encode(f, img); err != nil {
		_ = f.Close()
		t.Fatal(err)
	}
	_ = f.Close()

	// Mock worker implementing _compile-list and _render-dylib JSON contracts.
	workerPath := filepath.Join(dir, "mock-worker.sh")
	script := `#!/bin/sh
cmd="$1"
shift
case "$cmd" in
  _compile-list)
    for arg in "$@"; do
      case "$arg" in
        *Crash.swift)
          exit 133
          ;;
      esac
    done
    printf '{"compile_ms":12,"dylib_path":"/tmp/mock.dylib","module_name":"MockMod","previews":[{"index":0,"name":"Mock View","location":"Mock.swift:1","file_id":"Mock.swift","line":1}]}\n'
    ;;
  _render-dylib)
    out=""
    while [ $# -gt 0 ]; do
      if [ "$1" = "-out" ]; then
        out="$2"
        shift 2
      else
        shift
      fi
    done
    cp "` + fixturePNG + `" "$out"
    printf '{"width":240,"height":120,"pixel_width":480,"pixel_height":240,"color_space":"p3"}\n'
    ;;
  *)
    echo "unexpected command $cmd" >&2
    exit 2
    ;;
esac
`
	if err := os.WriteFile(workerPath, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}

	okSwift := filepath.Join(dir, "Ok.swift")
	crashSwift := filepath.Join(dir, "Crash.swift")
	if err := os.WriteFile(okSwift, []byte("// ok\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(crashSwift, []byte("// crash\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	srv := NewServer(Options{
		CacheDir:        t.TempDir(),
		RenderOnMain:    testDispatcher.Dispatch,
		RenderWorkerExe: workerPath,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "worker-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	srvSess, err := srv.Connect(ctx, st, nil)
	if err != nil {
		t.Fatalf("server connect: %v", err)
	}
	defer func() { _ = srvSess.Close() }()
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	// 1. Crashing _compile-list returns clean tool error and server stays alive.
	crashRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name:      "list_previews",
		Arguments: map[string]any{"files": []string{crashSwift}},
	})
	if err != nil {
		t.Fatalf("list_previews(crash) transport error: %v", err)
	}
	if !crashRes.IsError {
		t.Fatal("expected IsError=true when _compile-list crashes")
	}

	// 2. Subsequent render_preview succeeds via _compile-list + _render-dylib JSON.
	renderRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files": []string{okSwift},
			"fit":   true,
		},
	})
	if err != nil {
		t.Fatalf("render_preview(ok): %v", err)
	}
	if renderRes.IsError {
		t.Fatalf("render_preview(ok) error: %s", extractText(renderRes))
	}
	var out RenderPreviewOutput
	unmarshalTextContent(t, renderRes, &out)
	if out.Width != 240 || out.Height != 120 || out.ColorSpace != "p3" {
		t.Errorf("unexpected worker render output: %+v", out)
	}
	if out.VisualLint == nil || out.VisualLint.BlankFrame {
		t.Errorf("unexpected visual_lint: %+v", out.VisualLint)
	}
}

func TestRenderPreviewTreesAndFrames(t *testing.T) {
	ctx := context.Background()
	session, cleanup := startTestSession(t)
	defer cleanup()

	workDir := t.TempDir()
	swiftPath := filepath.Join(workDir, "SampleCard.swift")
	if err := os.WriteFile(swiftPath, []byte(testPreviewSwift), 0o644); err != nil {
		t.Fatalf("write swift file: %v", err)
	}

	// 1. render_preview with include_accessibility_tree + include_view_hierarchy
	treeRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":                      []string{swiftPath},
			"name":                       "Primary Card",
			"width":                      320,
			"height":                     200,
			"scale":                      1,
			"include_accessibility_tree": true,
			"include_view_hierarchy":     true,
		},
	})
	if err != nil {
		t.Fatalf("render_preview(trees): %v", err)
	}
	if treeRes.IsError {
		t.Fatalf("render_preview(trees) error: %s", extractText(treeRes))
	}
	var treeOut RenderPreviewOutput
	unmarshalTextContent(t, treeRes, &treeOut)
	if strings.TrimSpace(treeOut.AccessibilityTree) == "" {
		t.Errorf("expected non-empty accessibility_tree, got empty")
	}
	if strings.TrimSpace(treeOut.ViewHierarchy) == "" {
		t.Errorf("expected non-empty view_hierarchy, got empty")
	}
	_ = extractImagePNG(t, treeRes)

	// 2. render_preview with frames: ["20ms", "60ms"]
	frameOutPath := filepath.Join(workDir, "anim.png")
	framesRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":    []string{swiftPath},
			"name":     "Primary Card",
			"width":    320,
			"height":   200,
			"scale":    1,
			"frames":   []string{"20ms", "60ms"},
			"out_path": frameOutPath,
		},
	})
	if err != nil {
		t.Fatalf("render_preview(frames): %v", err)
	}
	if framesRes.IsError {
		t.Fatalf("render_preview(frames) error: %s", extractText(framesRes))
	}
	var framesOut RenderPreviewOutput
	unmarshalTextContent(t, framesRes, &framesOut)
	if len(framesOut.FramePaths) != 2 {
		t.Fatalf("len(frame_paths) = %d, want 2: %+v", len(framesOut.FramePaths), framesOut.FramePaths)
	}
	for i, fp := range framesOut.FramePaths {
		data, err := os.ReadFile(fp)
		if err != nil {
			t.Errorf("read frame %d (%s): %v", i, fp, err)
			continue
		}
		if _, err := png.Decode(bytes.NewReader(data)); err != nil {
			t.Errorf("decode frame %d (%s): %v", i, fp, err)
		}
	}
	imgCount := 0
	for _, c := range framesRes.Content {
		if ic, ok := c.(*mcp.ImageContent); ok {
			if ic.MIMEType != "image/png" {
				t.Errorf("frame ImageContent MIMEType = %q, want image/png", ic.MIMEType)
			}
			if _, err := png.Decode(bytes.NewReader(ic.Data)); err != nil {
				t.Errorf("decode inline frame PNG %d: %v", imgCount, err)
			}
			imgCount++
		}
	}
	if imgCount != 2 {
		t.Errorf("inline ImageContent count = %d, want 2", imgCount)
	}
}

func TestRunCodeSnippet(t *testing.T) {
	ctx := context.Background()
	session, cleanup := startTestSession(t)
	defer cleanup()

	// 1. Valid Swift snippet
	okRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "run_code_snippet",
		Arguments: map[string]any{
			"code": "print(21 * 2)",
		},
	})
	if err != nil {
		t.Fatalf("run_code_snippet(valid): %v", err)
	}
	if okRes.IsError {
		t.Fatalf("run_code_snippet(valid) error: %s", extractText(okRes))
	}
	var okOut RunCodeSnippetOutput
	unmarshalTextContent(t, okRes, &okOut)
	if okOut.Stdout != "42\n" {
		t.Errorf("stdout = %q, want %q", okOut.Stdout, "42\n")
	}
	if okOut.ExitCode != 0 {
		t.Errorf("exit_code = %d, want 0", okOut.ExitCode)
	}

	// 2. Compile error returns clean swiftc diagnostics
	badRes, err := session.CallTool(ctx, &mcp.CallToolParams{
		Name: "run_code_snippet",
		Arguments: map[string]any{
			"code": `let x: Int = "not an int"`,
		},
	})
	if err != nil {
		t.Fatalf("run_code_snippet(compile error): %v", err)
	}
	if !badRes.IsError {
		t.Fatal("expected IsError=true on Swift compile error")
	}
	diag := extractText(badRes)
	if !strings.Contains(diag, "String") || !strings.Contains(diag, "Int") {
		t.Errorf("expected swiftc type error diagnostic, got:\n%s", diag)
	}
}

func TestAlwaysLoadExcludesAXTools(t *testing.T) {
	ctx := context.Background()
	srv := NewServer(Options{
		CacheDir:     t.TempDir(),
		RenderOnMain: testDispatcher.Dispatch,
		AXTools:      true,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "meta-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	srvSess, err := srv.Connect(ctx, st, nil)
	if err != nil {
		t.Fatalf("server connect: %v", err)
	}
	defer func() { _ = srvSess.Close() }()
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	toolsRes, err := sess.ListTools(ctx, nil)
	if err != nil {
		t.Fatalf("ListTools: %v", err)
	}
	axCount := 0
	for _, tool := range toolsRes.Tools {
		if strings.HasPrefix(tool.Name, "ax_") {
			axCount++
			if _, ok := tool.Meta["anthropic/alwaysLoad"]; ok {
				t.Errorf("ax tool %q should be deferred (no anthropic/alwaysLoad)", tool.Name)
			}
		}
	}
	if axCount == 0 {
		t.Fatal("expected ax_* tools to be registered when AXTools=true")
	}
}

func extractText(res *mcp.CallToolResult) string {
	for _, c := range res.Content {
		if tc, ok := c.(*mcp.TextContent); ok {
			return tc.Text
		}
	}
	return ""
}

func unmarshalTextContent(t *testing.T, res *mcp.CallToolResult, dst any) {
	t.Helper()
	text := extractText(res)
	if text == "" {
		t.Fatalf("expected non-empty TextContent in %+v", res.Content)
	}
	if err := json.Unmarshal([]byte(text), dst); err != nil {
		t.Fatalf("unmarshal %q: %v", text, err)
	}
}

func extractImagePNG(t *testing.T, res *mcp.CallToolResult) []byte {
	t.Helper()
	for _, c := range res.Content {
		if ic, ok := c.(*mcp.ImageContent); ok {
			if ic.MIMEType != "image/png" {
				t.Fatalf("ImageContent MIMEType = %q, want image/png", ic.MIMEType)
			}
			if len(ic.Data) < 8 || !bytes.Equal(ic.Data[:8], []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}) {
				t.Fatalf("ImageContent data is not a valid PNG (len=%d)", len(ic.Data))
			}
			return ic.Data
		}
	}
	t.Fatalf("no ImageContent found in %+v", res.Content)
	return nil
}
