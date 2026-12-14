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
	"strings"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	ui "github.com/tmc/swiftui"
)

func writeSolidPNG(t *testing.T, path string, w, h int, c color.RGBA) {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.SetRGBA(x, y, c)
		}
	}
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if err := png.Encode(f, img); err != nil {
		t.Fatal(err)
	}
}

func TestComparePreviewTool(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	refPath := filepath.Join(dir, "ref.png")
	samePath := filepath.Join(dir, "same.png")
	diffPath := filepath.Join(dir, "diff.png")

	writeSolidPNG(t, refPath, 64, 64, color.RGBA{R: 30, G: 60, B: 120, A: 255})
	writeSolidPNG(t, samePath, 64, 64, color.RGBA{R: 30, G: 60, B: 120, A: 255})
	writeSolidPNG(t, diffPath, 64, 64, color.RGBA{R: 220, G: 40, B: 40, A: 255})

	srv := NewServer(Options{
		CacheDir:     t.TempDir(),
		RenderOnMain: testDispatcher.Dispatch,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "compare-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	if _, err := srv.Connect(ctx, st, nil); err != nil {
		t.Fatalf("server Connect: %v", err)
	}
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client Connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	// Identical PNGs with image_policy=on_fail should pass and omit image content.
	res, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "compare_preview",
		Arguments: map[string]any{
			"reference_png": refPath,
			"candidate_png": samePath,
			"assert":        []string{"ssim >= 0.99", "delta_e <= 1.0"},
			"image_policy":  "on_fail",
		},
	})
	if err != nil {
		t.Fatalf("compare_preview(same): %v", err)
	}
	if res.IsError {
		t.Fatalf("compare_preview(same) returned error: %+v", res.Content)
	}
	var out ComparePreviewOutput
	if err := json.Unmarshal([]byte(res.Content[0].(*mcp.TextContent).Text), &out); err != nil {
		t.Fatalf("unmarshal output: %v", err)
	}
	if !out.Passed || out.ChangedPct > 0.01 || out.SSIM < 0.99 {
		t.Errorf("unexpected same diff: %+v", out)
	}
	if len(res.Content) != 1 {
		t.Errorf("image_policy=on_fail attached %d content items on pass, want 1", len(res.Content))
	}

	// Differing PNGs with image_policy=on_fail should fail and attach heatmap image.
	res2, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "compare_preview",
		Arguments: map[string]any{
			"reference_png": refPath,
			"candidate_png": diffPath,
			"assert":        []string{"ssim >= 0.99"},
			"image_policy":  "on_fail",
		},
	})
	if err != nil {
		t.Fatalf("compare_preview(diff): %v", err)
	}
	var out2 ComparePreviewOutput
	if err := json.Unmarshal([]byte(res2.Content[0].(*mcp.TextContent).Text), &out2); err != nil {
		t.Fatalf("unmarshal diff output: %v", err)
	}
	if out2.Passed {
		t.Errorf("expected Passed=false for differing PNGs, got true")
	}
	if out2.HeatmapPath == "" {
		t.Errorf("expected HeatmapPath to be populated")
	}
	if len(res2.Content) < 2 {
		t.Errorf("expected heatmap ImageContent on failure, got %d content items", len(res2.Content))
	}
}

func TestHumanSelectionResourceAndAnnotations(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	annPath := filepath.Join(dir, "annotations.json")

	sample := []HumanAnnotation{{
		ID:          "ann-1",
		CreatedAt:   time.Now().UTC(),
		PreviewName: "Revenue Card",
		TileID:      "revenue-card",
		File:        "/tmp/Card.swift",
		Rect:        [4]float64{10, 20, 120, 44},
		Note:        "Make the button contrast stronger",
		CropPNGPath: filepath.Join(dir, "crop.png"),
		HitNode: &ui.AccessibilityNode{
			Role:  "AXButton",
			Label: "Export",
			X:     12, Y: 22, Width: 100, Height: 36,
		},
	}}
	data, err := json.Marshal(sample)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(annPath, data, 0o644); err != nil {
		t.Fatal(err)
	}

	srv := NewServer(Options{
		CacheDir:        t.TempDir(),
		RenderOnMain:    testDispatcher.Dispatch,
		AnnotationsPath: annPath,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "ann-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	if _, err := srv.Connect(ctx, st, nil); err != nil {
		t.Fatalf("server Connect: %v", err)
	}
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client Connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	res, err := sess.ReadResource(ctx, &mcp.ReadResourceParams{URI: humanSelectionResourceURI})
	if err != nil {
		t.Fatalf("ReadResource(%s): %v", humanSelectionResourceURI, err)
	}
	if len(res.Contents) != 1 {
		t.Fatalf("got %d contents, want 1", len(res.Contents))
	}
	var payload HumanSelectionPayload
	if err := json.Unmarshal([]byte(res.Contents[0].Text), &payload); err != nil {
		t.Fatalf("unmarshal human-selection payload: %v", err)
	}
	if payload.Count != 1 || payload.Latest == nil {
		t.Fatalf("unexpected payload: %+v", payload)
	}
	if payload.Latest.Note != "Make the button contrast stronger" {
		t.Errorf("latest.note = %q", payload.Latest.Note)
	}
	if payload.Latest.HitNode == nil || payload.Latest.HitNode.Role != "AXButton" {
		t.Errorf("latest.hit_node = %+v, want AXButton", payload.Latest.HitNode)
	}
}

func TestGalleryTileAutoPublish(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	sockPath := filepath.Join(dir, "gallery.sock")

	ln, err := net.Listen("unix", sockPath)
	if err != nil {
		t.Fatalf("listen unix: %v", err)
	}
	defer ln.Close()

	received := make(chan galleryCtlReq, 1)
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		var req galleryCtlReq
		if err := json.NewDecoder(conn).Decode(&req); err == nil {
			received <- req
		}
		_ = json.NewEncoder(conn).Encode(galleryCtlResp{OK: true})
	}()

	st := &state{opts: Options{GallerySocket: sockPath}}
	ok := st.publishGalleryTile("card-1", galleryTilePayload{
		Component: "Revenue Card",
		File:      "/tmp/Card.swift",
		PNGPath:   "/tmp/card.png",
		CompileMS: 120,
		RenderMS:  45,
	})
	if !ok {
		t.Fatal("publishGalleryTile returned false, want true")
	}

	select {
	case req := <-received:
		if req.Command != "tile_upsert" || req.Tile == nil || req.Tile.TileID != "card-1" || req.Tile.Component != "Revenue Card" {
			t.Errorf("unexpected gallery request: %+v", req)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for gallery tile_upsert")
	}
	_ = ctx
}

func TestEditAndRenderRollbackOnError(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	swiftFile := filepath.Join(dir, "Rollback.swift")
	origSrc := `import SwiftUI
#Preview("Good") {
    Text("Hello").padding()
}
`
	if err := os.WriteFile(swiftFile, []byte(origSrc), 0o644); err != nil {
		t.Fatal(err)
	}

	srv := NewServer(Options{
		CacheDir:     t.TempDir(),
		RenderOnMain: testDispatcher.Dispatch,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "rollback-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	if _, err := srv.Connect(ctx, st, nil); err != nil {
		t.Fatalf("server Connect: %v", err)
	}
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client Connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	res, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "edit_and_render",
		Arguments: map[string]any{
			"file":              swiftFile,
			"target":            `Text("Hello")`,
			"replacement":       `NonExistentType123()`,
			"rollback_on_error": true,
		},
	})
	if err != nil {
		t.Fatalf("edit_and_render transport error: %v", err)
	}
	if !res.IsError {
		t.Fatal("expected IsError=true on compile failure")
	}

	afterBytes, err := os.ReadFile(swiftFile)
	if err != nil {
		t.Fatal(err)
	}
	if string(afterBytes) != origSrc {
		t.Errorf("file was not rolled back:\ngot:\n%s\nwant:\n%s", string(afterBytes), origSrc)
	}
}

func TestRenderPreviewWave2bFeatures(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	swiftFile := filepath.Join(dir, "FeatureCard.swift")
	src := `import SwiftUI
#Preview("Feature Card") {
    VStack(spacing: 8) {
        Text("Revenue")
            .font(.headline)
            .foregroundStyle(.white)
        Text("$12,340")
            .font(.title)
            .foregroundStyle(.green)
    }
    .padding(20)
    .frame(width: 240, height: 140)
    .background(Color.black)
}
`
	if err := os.WriteFile(swiftFile, []byte(src), 0o644); err != nil {
		t.Fatal(err)
	}

	srv := NewServer(Options{
		CacheDir:     t.TempDir(),
		RenderOnMain: testDispatcher.Dispatch,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "wave2b-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	if _, err := srv.Connect(ctx, st, nil); err != nil {
		t.Fatalf("server Connect: %v", err)
	}
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client Connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	// 1. Audit + Assert + SpatialGraph + ProfileGraph + image_policy=never + virtual_files
	virtualSrc := strings.ReplaceAll(src, "$12,340", "$99,999")
	res, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":         []string{swiftFile},
			"virtual_files": map[string]string{swiftFile: virtualSrc},
			"width":         240,
			"height":        140,
			"audit":         true,
			"assert":        []string{"not_blank", "no_placeholders"},
			"spatial_graph": true,
			"profile_graph": true,
			"image_policy":  "never",
		},
	})
	if err != nil {
		t.Fatalf("render_preview(features): %v", err)
	}
	if res.IsError {
		t.Fatalf("render_preview(features) error: %+v", res.Content)
	}
	if len(res.Content) != 1 {
		t.Errorf("image_policy=never returned %d content items, want 1", len(res.Content))
	}
	var out RenderPreviewOutput
	if err := json.Unmarshal([]byte(res.Content[0].(*mcp.TextContent).Text), &out); err != nil {
		t.Fatalf("unmarshal: %v", err)
	}
	if out.Audit == nil {
		t.Error("expected Audit report")
	}
	if out.AssertionsPassed == nil || !*out.AssertionsPassed {
		t.Errorf("expected assertions to pass, got %+v", out.Assertions)
	}
	if len(out.AppliedOverrides) == 0 {
		t.Error("expected applied_overrides to include size=240x140")
	}
	if !strings.Contains(filepath.Base(out.PNGPath), "240x140") {
		t.Errorf("expected override-tagged filename containing 240x140, got %q", out.PNGPath)
	}

	// 2. Variants contact sheet
	vRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":        []string{swiftFile},
			"width":        240,
			"height":       140,
			"variants":     []string{"light", "dark"},
			"assert":       []string{"colored_pixels > 9999999"},
			"image_policy": "never",
		},
	})
	if err != nil {
		t.Fatalf("render_preview(variants): %v", err)
	}
	if vRes.IsError {
		t.Fatalf("render_preview(variants) error: %+v", vRes.Content)
	}
	var vOut RenderPreviewOutput
	if err := json.Unmarshal([]byte(vRes.Content[0].(*mcp.TextContent).Text), &vOut); err != nil {
		t.Fatalf("unmarshal variants: %v", err)
	}
	if vOut.AssertionsPassed == nil || *vOut.AssertionsPassed || len(vOut.Assertions) != 2 || vOut.Assertions[0].Variant != "light" || vOut.Assertions[1].Variant != "dark" {
		t.Errorf("missing per-variant failures: %+v", vOut.Assertions)
	}
	if vOut.ContactSheetPath == "" {
		t.Error("expected ContactSheetPath")
	}
	if len(vOut.FramePaths) != 2 {
		t.Errorf("expected 2 variant frame paths, got %d", len(vOut.FramePaths))
	}

	// 3. Export PDF
	pdfRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name: "render_preview",
		Arguments: map[string]any{
			"files":         []string{swiftFile},
			"width":         240,
			"height":        140,
			"export_format": "pdf",
			"image_policy":  "never",
		},
	})
	if err != nil {
		t.Fatalf("render_preview(pdf): %v", err)
	}
	if pdfRes.IsError {
		t.Fatalf("render_preview(pdf) error: %+v", pdfRes.Content)
	}
	var pdfOut RenderPreviewOutput
	if err := json.Unmarshal([]byte(pdfRes.Content[0].(*mcp.TextContent).Text), &pdfOut); err != nil {
		t.Fatalf("unmarshal pdf: %v", err)
	}
	if pdfOut.ExportFormat != "pdf" || pdfOut.ExportPath == "" {
		t.Errorf("expected pdf export_path, got %+v", pdfOut)
	}
	pdfBytes, err := os.ReadFile(pdfOut.ExportPath)
	if err != nil || !strings.HasPrefix(string(pdfBytes), "%PDF-") {
		t.Errorf("expected valid PDF header at %q, err=%v", pdfOut.ExportPath, err)
	}
}

func TestXcodeSkillsDiscovery(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	skDir := filepath.Join(dir, "xcode-sample-skill")
	if err := os.MkdirAll(skDir, 0o755); err != nil {
		t.Fatal(err)
	}
	skBody := "---\nname: xcode-sample-skill\ndescription: \"Sample exported Xcode skill. Use when testing.\"\n---\n\n# Xcode Sample\n\nHello from Xcode.\n"
	if err := os.WriteFile(filepath.Join(skDir, "SKILL.md"), []byte(skBody), 0o644); err != nil {
		t.Fatal(err)
	}
	defer defaultXcodeSkills.configure(false, "")

	srv := NewServer(Options{
		CacheDir:       t.TempDir(),
		RenderOnMain:   testDispatcher.Dispatch,
		XcodeSkills:    true,
		XcodeSkillsDir: dir,
	})
	client := mcp.NewClient(&mcp.Implementation{Name: "xcode-skills-test", Version: "0.0.1"}, nil)
	st, ct := mcp.NewInMemoryTransports()
	if _, err := srv.Connect(ctx, SkillsTransport(st), nil); err != nil {
		t.Fatalf("server Connect: %v", err)
	}
	sess, err := client.Connect(ctx, ct, nil)
	if err != nil {
		t.Fatalf("client Connect: %v", err)
	}
	defer func() { _ = sess.Close() }()

	listRes, err := sess.CallTool(ctx, &mcp.CallToolParams{Name: "list_skills"})
	if err != nil {
		t.Fatalf("list_skills: %v", err)
	}
	var listOut ListSkillsOutput
	if err := json.Unmarshal([]byte(listRes.Content[0].(*mcp.TextContent).Text), &listOut); err != nil {
		t.Fatalf("unmarshal list_skills: %v", err)
	}
	found := false
	for _, sk := range listOut.Skills {
		if sk.Name == "xcode-sample-skill" {
			found = true
			break
		}
	}
	if !found {
		t.Fatalf("xcode-sample-skill not found in list_skills: %+v", listOut.Skills)
	}

	getRes, err := sess.CallTool(ctx, &mcp.CallToolParams{
		Name:      "get_skill",
		Arguments: map[string]any{"name": "xcode-sample-skill"},
	})
	if err != nil {
		t.Fatalf("get_skill: %v", err)
	}
	var getOut GetSkillOutput
	if err := json.Unmarshal([]byte(getRes.Content[0].(*mcp.TextContent).Text), &getOut); err != nil {
		t.Fatalf("unmarshal get_skill: %v", err)
	}
	if !strings.Contains(getOut.Content, "Hello from Xcode.") {
		t.Errorf("unexpected get_skill content: %q", getOut.Content)
	}
}
