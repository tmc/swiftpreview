//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"encoding/json"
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
	for _, tool := range toolsRes.Tools {
		toolNames[tool.Name] = true
	}
	for _, want := range []string{
		"list_previews",
		"render_preview",
		"render_all_previews",
		"edit_and_render",
		"list_skills",
		"get_skill",
	} {
		if !toolNames[want] {
			t.Errorf("missing tool %q in ListTools", want)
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
