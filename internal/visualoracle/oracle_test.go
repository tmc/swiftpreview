package visualoracle

import (
	"bytes"
	"encoding/binary"
	"hash/crc32"
	"image"
	"image/color"
	"image/gif"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func makeSolidNRGBA(w, h int, c color.NRGBA) *image.NRGBA {
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	fillRect(img, img.Bounds(), c)
	return img
}

func encodePNGWithOptionalP3(t *testing.T, img image.Image, displayP3 bool) []byte {
	t.Helper()
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatalf("png.Encode: %v", err)
	}
	raw := buf.Bytes()
	if !displayP3 {
		return raw
	}
	// Inject a synthetic Display-P3 iCCP chunk right after IHDR.
	// IHDR is at offset 8: 4-byte len (13) + 4-byte "IHDR" + 13 data + 4 CRC = 25 bytes -> ends at 33.
	var out bytes.Buffer
	out.Write(raw[:33])
	iccpPayload := append([]byte("Display P3\x00\x00"), []byte{0x78, 0x9c, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01}...)
	writePNGChunk(&out, "iCCP", iccpPayload)
	out.Write(raw[33:])
	return out.Bytes()
}

func hasIssueCode(issues []AuditIssue, code string) (AuditIssue, bool) {
	for _, iss := range issues {
		if iss.Code == code {
			return iss, true
		}
	}
	return AuditIssue{}, false
}

func TestAuditCleanCardAndDisplayP3(t *testing.T) {
	img := makeSolidNRGBA(400, 300, color.NRGBA{R: 28, G: 30, B: 36, A: 255})
	// High-contrast card + white text block + blue button.
	fillRect(img, image.Rect(40, 40, 360, 260), color.NRGBA{R: 42, G: 46, B: 54, A: 255})
	// Simulate crisp white text strokes inside (60, 60, 140, 22).
	for x := 64; x < 190; x += 4 {
		fillRect(img, image.Rect(x, 64, x+2, 78), color.NRGBA{R: 250, G: 250, B: 252, A: 255})
	}
	// High-contrast Save button (60, 120, 100, 32): dark blue bg with white text strokes.
	fillRect(img, image.Rect(60, 120, 160, 152), color.NRGBA{R: 15, G: 82, B: 186, A: 255})
	for x := 76; x < 144; x += 4 {
		fillRect(img, image.Rect(x, 128, x+2, 144), color.NRGBA{R: 255, G: 255, B: 255, A: 255})
	}

	nodes := []Node{
		{Role: "AXGroup", X: 0, Y: 0, Width: 400, Height: 300, Depth: 0},
		{Role: "AXStaticText", Label: "Settings", X: 60, Y: 60, Width: 140, Height: 22, Depth: 1},
		{Role: "AXButton", Label: "Save", X: 60, Y: 120, Width: 100, Height: 32, Depth: 1},
	}

	p3Bytes := encodePNGWithOptionalP3(t, img, true)
	rep := Audit(img, p3Bytes, nodes, 1.0, "full")

	if rep.Blank {
		t.Fatalf("expected non-blank clean card, got Blank=true")
	}
	if rep.PlaceholderYellowPixels != 0 {
		t.Fatalf("expected 0 placeholder yellow pixels, got %d", rep.PlaceholderYellowPixels)
	}
	if rep.ColorSpace != "display-p3" {
		t.Fatalf("expected display-p3 color space, got %q", rep.ColorSpace)
	}
	if len(rep.Issues) != 0 {
		t.Fatalf("expected 0 audit issues on clean card, got %+v", rep.Issues)
	}
	if rep.ContentCoveragePct < 50 {
		t.Fatalf("expected >50%% content coverage, got %.2f%%", rep.ContentCoveragePct)
	}

	summary := SpatialSummary(nodes, 400, 300)
	if strings.Contains(summary, "Group") {
		t.Fatalf("expected empty AXGroup to be pruned from SpatialSummary:\n%s", summary)
	}
	if !strings.Contains(summary, `Button "Save"`) || !strings.Contains(summary, `StaticText "Settings"`) {
		t.Fatalf("SpatialSummary missing expected nodes:\n%s", summary)
	}
}

func TestAuditBlankAndPlaceholderYellow(t *testing.T) {
	blank := makeSolidNRGBA(200, 150, color.NRGBA{R: 255, G: 255, B: 255, A: 255})
	repBlank := Audit(blank, nil, nil, 1.0, "basic")
	if !repBlank.Blank {
		t.Fatalf("expected Blank=true for solid white frame")
	}
	if repBlank.ColorSpace != "srgb" {
		t.Fatalf("expected srgb default, got %q", repBlank.ColorSpace)
	}
	if _, ok := hasIssueCode(repBlank.Issues, "blank_frame"); !ok {
		t.Fatalf("expected blank_frame issue, got %+v", repBlank.Issues)
	}

	// Placeholder-yellow (255, 204, 0) block.
	yellow := makeSolidNRGBA(200, 150, color.NRGBA{R: 20, G: 20, B: 20, A: 255})
	fillRect(yellow, image.Rect(20, 20, 40, 40), color.NRGBA{R: 255, G: 204, B: 0, A: 255})
	repY := Audit(yellow, nil, nil, 1.0, "basic")
	if repY.PlaceholderYellowPixels != 400 {
		t.Fatalf("expected 400 placeholder-yellow pixels, got %d", repY.PlaceholderYellowPixels)
	}
	if _, ok := hasIssueCode(repY.Issues, "placeholder_yellow"); !ok {
		t.Fatalf("expected placeholder_yellow issue, got %+v", repY.Issues)
	}
}

func TestAuditHIGContrastHitTargetOverlapClippingUnlabeled(t *testing.T) {
	img := makeSolidNRGBA(300, 200, color.NRGBA{R: 240, G: 240, B: 240, A: 255})
	// Low-contrast gray text on light gray background inside (20, 20, 120, 20).
	for x := 24; x < 130; x += 4 {
		fillRect(img, image.Rect(x, 24, x+2, 36), color.NRGBA{R: 185, G: 185, B: 185, A: 255})
	}
	// Make image non-blank.
	fillRect(img, image.Rect(10, 150, 290, 190), color.NRGBA{R: 30, G: 30, B: 40, A: 255})

	nodes := []Node{
		// Low contrast text.
		{Role: "AXStaticText", Label: "Muted", X: 20, Y: 20, Width: 120, Height: 20, Depth: 1},
		// Tiny hit target (< 20pt error) + unlabeled.
		{Role: "AXButton", X: 20, Y: 60, Width: 16, Height: 16, Depth: 1},
		// Overlapping siblings at depth 2.
		{Role: "AXButton", Label: "A", X: 100, Y: 80, Width: 60, Height: 28, Depth: 2},
		{Role: "AXButton", Label: "B", X: 120, Y: 80, Width: 60, Height: 28, Depth: 2},
		// Clipped out of bounds (X+Width = 340 > 300).
		{Role: "AXStaticText", Label: "Clipped", X: 260, Y: 10, Width: 80, Height: 20, Depth: 3},
	}

	rep := Audit(img, nil, nodes, 1.0, "hig")

	if iss, ok := hasIssueCode(rep.Issues, "low_contrast"); !ok {
		t.Errorf("expected low_contrast issue, got %+v", rep.Issues)
	} else if iss.Severity != "error" {
		t.Errorf("expected low_contrast severity=error for very low contrast, got %q (%s)", iss.Severity, iss.Message)
	}

	if iss, ok := hasIssueCode(rep.Issues, "small_hit_target"); !ok {
		t.Errorf("expected small_hit_target issue, got %+v", rep.Issues)
	} else if iss.Severity != "error" {
		t.Errorf("expected small_hit_target severity=error for 16x16pt, got %q", iss.Severity)
	}

	if _, ok := hasIssueCode(rep.Issues, "unlabeled_control"); !ok {
		t.Errorf("expected unlabeled_control issue, got %+v", rep.Issues)
	}
	if _, ok := hasIssueCode(rep.Issues, "sibling_overlap"); !ok {
		t.Errorf("expected sibling_overlap issue, got %+v", rep.Issues)
	}
	if _, ok := hasIssueCode(rep.Issues, "out_of_bounds"); !ok {
		t.Errorf("expected out_of_bounds issue, got %+v", rep.Issues)
	}
}

func TestCompareImagesAndHeatmap(t *testing.T) {
	ref := makeSolidNRGBA(200, 120, color.NRGBA{R: 30, G: 32, B: 38, A: 255})
	fillRect(ref, image.Rect(20, 20, 90, 50), color.NRGBA{R: 50, G: 120, B: 220, A: 255})
	fillRect(ref, image.Rect(110, 20, 180, 50), color.NRGBA{R: 80, G: 85, B: 95, A: 255})

	nodes := []Node{
		{Role: "AXButton", Label: "Primary", X: 20, Y: 20, Width: 70, Height: 30, Depth: 1},
		{Role: "AXButton", Label: "Secondary", X: 110, Y: 20, Width: 70, Height: 30, Depth: 1},
	}

	// Identical comparison.
	same := CompareImages(ref, ref, nodes, 1.0, 2, 1.0)
	if !same.Passed || same.SSIM < 0.9999 || same.MeanDeltaE != 0 || same.ChangedPct != 0 {
		t.Fatalf("identical CompareImages mismatch: %+v", same)
	}

	// Recolor Secondary button to bright yellow (strong luma + chroma shift).
	cand := toNRGBACopy(ref)
	fillRect(cand, image.Rect(110, 20, 180, 50), color.NRGBA{R: 245, G: 235, B: 80, A: 255})

	diff := CompareImages(ref, cand, nodes, 1.0, 2, 1.0)
	if diff.Passed {
		t.Fatalf("expected diff.Passed=false when 8.75%% changed > 1.0%% max, got %+v", diff)
	}
	if diff.SSIM >= 0.99 {
		t.Fatalf("expected SSIM < 0.99 on recolored button, got %.4f", diff.SSIM)
	}
	if diff.MeanDeltaE <= 1.0 {
		t.Fatalf("expected MeanDeltaE > 1.0, got %.4f", diff.MeanDeltaE)
	}
	if len(diff.Hotspots) == 0 || diff.Hotspots[0].Label != "Secondary" {
		t.Fatalf("expected top hotspot to be Secondary button, got %+v", diff.Hotspots)
	}
	if diff.ChangedRect != ([4]int{110, 20, 70, 30}) {
		t.Fatalf("unexpected ChangedRect: got %v, want [110 20 70 30]", diff.ChangedRect)
	}

	heat := RenderDiffHeatmap(ref, cand)
	if heat.Bounds().Dx() != 200 || heat.Bounds().Dy() != 120 {
		t.Fatalf("unexpected heatmap bounds: %v", heat.Bounds())
	}
	// Changed pixel should be vivid red/orange (R == 255).
	chgPix := heat.NRGBAAt(140, 35)
	if chgPix.R != 255 || chgPix.G > 140 {
		t.Fatalf("expected red/orange heatmap pixel on large diff, got %+v", chgPix)
	}
	// Unchanged pixel should be dimmed grayscale (R == G == B).
	unchgPix := heat.NRGBAAt(5, 5)
	if unchgPix.R != unchgPix.G || unchgPix.G != unchgPix.B {
		t.Fatalf("expected grayscale backdrop on unchanged pixel, got %+v", unchgPix)
	}
}

func TestEvaluateAssertions(t *testing.T) {
	audit := AuditReport{
		Blank:                   false,
		PlaceholderYellowPixels: 0,
		ColoredPixels:           5000,
		contrasts:               []contrastSample{{2.10, [4]int{10, 20, 80, 18}}},
		Issues: []AuditIssue{
			{
				Code:     "low_contrast",
				Severity: "error",
				Message:  `low contrast 2.10:1 (min 4.5:1) on AXStaticText "Hint"`,
				Rect:     [4]int{10, 20, 80, 18},
			},
		},
	}
	diff := &DiffReport{
		SSIM:        0.97,
		MeanDeltaE:  1.4,
		ChangedPct:  2.5,
		ChangedRect: [4]int{10, 10, 50, 50},
	}
	nodes := []Node{
		{Role: "AXButton", Label: "Save Changes", X: 20, Y: 40, Width: 100, Height: 30},
	}

	exprs := []string{
		"not_blank",
		"no_placeholders",
		"no_overlaps",
		"no_clipping",
		"changed_from_prev",
		"text 'Save' visible",
		"role 'Button' exists",
		"ssim >= 0.95",
		"contrast >= 4.5",
		"text 'Missing' visible",
	}

	results := EvaluateAssertions(exprs, audit, diff, nodes, 1.0)
	if len(results) != len(exprs) {
		t.Fatalf("expected %d results, got %d", len(exprs), len(results))
	}

	wantPass := []bool{true, true, true, true, true, true, true, true, false, false}
	for i, want := range wantPass {
		if results[i].Passed != want {
			t.Errorf("assertion %q: got Passed=%v (reason=%q), want %v", exprs[i], results[i].Passed, results[i].Reason, want)
		}
	}
	if results[8].FailRect == nil || *results[8].FailRect != ([4]int{10, 20, 80, 18}) {
		t.Errorf("expected contrast failure to report FailRect [10 20 80 18], got %v", results[8].FailRect)
	}
}

func TestCheckOverflowAndAssertion(t *testing.T) {
	tests := []struct {
		name                         string
		renderW, renderH, fitW, fitH float64
		wantIssue                    bool
	}{
		{"fits_exactly", 400, 300, 400, 300, false},
		{"within_tolerance", 400, 300, 401, 300.5, false},
		{"exceeds_width", 400, 300, 450, 280, true},
		{"exceeds_height", 400, 300, 380, 350, true},
		{"non_positive_ignored", 400, 300, 0, 350, false},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			iss, ok := CheckOverflow(tt.renderW, tt.renderH, tt.fitW, tt.fitH)
			if ok != tt.wantIssue {
				t.Fatalf("CheckOverflow = %v (%+v), want %v", ok, iss, tt.wantIssue)
			}
			if tt.wantIssue && (iss.Code != "intrinsic_overflow" || iss.Severity != "warning") {
				t.Fatalf("unexpected issue: %+v", iss)
			}

			var rep AuditReport
			rep.RecordOverflow(tt.renderW, tt.renderH, tt.fitW, tt.fitH)
			res := EvaluateAssertions([]string{"no_clipping"}, rep, nil, nil, 1.0)
			if res[0].Passed == tt.wantIssue {
				t.Fatalf("no_clipping Passed=%v, want %v (reason=%q)", res[0].Passed, !tt.wantIssue, res[0].Reason)
			}
		})
	}
}

func TestDetectLargeBlackRegionAndNoBlackBarsAssertion(t *testing.T) {
	tests := []struct {
		name      string
		build     func() *image.NRGBA
		wantIssue bool
	}{
		{
			name: "dark_gray_bg_with_selection_black_bar",
			build: func() *image.NRGBA {
				img := makeSolidNRGBA(240, 140, color.NRGBA{R: 30, G: 30, B: 30, A: 255})
				fillRect(img, image.Rect(16, 48, 224, 72), color.NRGBA{R: 0, G: 0, B: 0, A: 255})
				return img
			},
			wantIssue: true,
		},
		{
			name: "light_bg_with_over_25pct_scattered_black",
			build: func() *image.NRGBA {
				img := makeSolidNRGBA(200, 100, color.NRGBA{R: 250, G: 250, B: 250, A: 255})
				// Two 30%-wide full-height black columns = 60% of frame (> 25%).
				fillRect(img, image.Rect(10, 0, 70, 100), color.NRGBA{R: 1, G: 1, B: 1, A: 255})
				fillRect(img, image.Rect(120, 0, 180, 100), color.NRGBA{R: 1, G: 1, B: 1, A: 255})
				return img
			},
			wantIssue: true,
		},
		{
			name: "normal_dark_mode_card",
			build: func() *image.NRGBA {
				img := makeSolidNRGBA(240, 140, color.NRGBA{R: 30, G: 30, B: 30, A: 255})
				fillRect(img, image.Rect(20, 20, 220, 120), color.NRGBA{R: 46, G: 48, B: 54, A: 255})
				// Small dark icon badge (30x24 < 40% width).
				fillRect(img, image.Rect(30, 30, 60, 54), color.NRGBA{R: 0, G: 0, B: 0, A: 255})
				return img
			},
			wantIssue: false,
		},
		{
			name: "thin_black_divider_under_18px",
			build: func() *image.NRGBA {
				img := makeSolidNRGBA(240, 140, color.NRGBA{R: 245, G: 245, B: 245, A: 255})
				fillRect(img, image.Rect(0, 70, 240, 74), color.NRGBA{R: 0, G: 0, B: 0, A: 255})
				return img
			},
			wantIssue: false,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			img := tt.build()
			rep := Audit(img, nil, nil, 1.0, "basic")
			_, got := hasIssueCode(rep.Issues, "large_black_region")
			if got != tt.wantIssue {
				t.Fatalf("large_black_region present=%v, want %v (issues=%+v)", got, tt.wantIssue, rep.Issues)
			}
			asserts := EvaluateAssertions([]string{"no_black_bars"}, rep, nil, nil, 1.0)
			if asserts[0].Passed == tt.wantIssue {
				t.Fatalf("no_black_bars Passed=%v, want %v (reason=%q)", asserts[0].Passed, !tt.wantIssue, asserts[0].Reason)
			}
			if tt.wantIssue && asserts[0].FailRect == nil {
				t.Fatalf("expected no_black_bars failure to include FailRect")
			}
		})
	}
}

func TestComposerFunctions(t *testing.T) {
	p1 := makeSolidNRGBA(160, 100, color.NRGBA{R: 40, G: 60, B: 90, A: 255})
	p2 := makeSolidNRGBA(160, 100, color.NRGBA{R: 90, G: 40, B: 60, A: 255})
	passTrue := true
	passFalse := false

	sheet := StitchContactSheet([]SheetPanel{
		{Image: p1, Label: "t=0.51s · Δ=14.2%", Badge: "Dark", Pass: &passTrue},
		{Image: p2, Label: "Rendered", Badge: "Diff", Pass: &passFalse},
	}, 2)
	if sheet.Bounds().Dx() < 320 || sheet.Bounds().Dy() < 126 {
		t.Fatalf("unexpected contact sheet size: %v", sheet.Bounds())
	}

	zoomed := CropAndZoom(p1, [4]int{20, 20, 30, 20}, 5, 2, color.NRGBA{R: 255, G: 0, B: 0, A: 255})
	if zoomed.Bounds().Dx() != (30+10)*2 || zoomed.Bounds().Dy() != (20+10)*2 {
		t.Fatalf("unexpected CropAndZoom size: %v", zoomed.Bounds())
	}
	// Border should be red at (5*2, 5*2) = (10, 10).
	if got := zoomed.NRGBAAt(10, 10); got.R != 255 || got.G != 0 || got.B != 0 {
		t.Fatalf("expected red border at zoomed (10,10), got %+v", got)
	}

	annotated := DrawAnnotations(p1, []AnnotatedBox{
		{Rect: [4]int{15, 25, 60, 30}, Label: "AXButton", Kind: "ax_boxes"},
		{Rect: [4]int{90, 25, 50, 30}, Label: "lint", Kind: "lint"},
	})
	if annotated.Bounds() != p1.Bounds() {
		t.Fatalf("expected DrawAnnotations to preserve bounds, got %v", annotated.Bounds())
	}
	if got := annotated.NRGBAAt(15, 25); got != annotationColor("ax_boxes") {
		t.Fatalf("expected ax_boxes color at box corner, got %+v", got)
	}
}

func TestEncodeGIFAndDisplayP3APNG(t *testing.T) {
	dir := t.TempDir()
	f0 := makeSolidNRGBA(64, 48, color.NRGBA{R: 30, G: 100, B: 200, A: 255})
	f1 := makeSolidNRGBA(64, 48, color.NRGBA{R: 200, G: 100, B: 30, A: 255})

	// Test GIF encoding.
	gifPath := filepath.Join(dir, "anim.gif")
	if err := EncodeGIF(gifPath, []image.Image{f0, f1}, 12); err != nil {
		t.Fatalf("EncodeGIF: %v", err)
	}
	gifBytes, err := os.ReadFile(gifPath)
	if err != nil {
		t.Fatalf("read gif: %v", err)
	}
	decodedGIF, err := gif.DecodeAll(bytes.NewReader(gifBytes))
	if err != nil {
		t.Fatalf("gif.DecodeAll: %v", err)
	}
	if len(decodedGIF.Image) != 2 || decodedGIF.Delay[0] != 12 {
		t.Fatalf("unexpected decoded GIF frames=%d delay=%v", len(decodedGIF.Image), decodedGIF.Delay)
	}

	// Test lossless Display-P3 APNG encoding.
	png0 := encodePNGWithOptionalP3(t, f0, true)
	png1 := encodePNGWithOptionalP3(t, f1, true)

	apngPath := filepath.Join(dir, "anim.apng")
	if err := EncodeAPNG(apngPath, [][]byte{png0, png1}, 80); err != nil {
		t.Fatalf("EncodeAPNG: %v", err)
	}
	apngBytes, err := os.ReadFile(apngPath)
	if err != nil {
		t.Fatalf("read apng: %v", err)
	}

	// Verify Display-P3 iCCP profile preserved.
	if cs := DetectColorSpace(apngBytes); cs != "display-p3" {
		t.Fatalf("expected APNG to preserve display-p3 iCCP, got %q", cs)
	}

	// Verify frame 0 is still valid standard PNG.
	decoded0, err := png.Decode(bytes.NewReader(apngBytes))
	if err != nil {
		t.Fatalf("png.Decode on APNG failed: %v", err)
	}
	if decoded0.Bounds().Dx() != 64 || decoded0.Bounds().Dy() != 48 {
		t.Fatalf("unexpected decoded APNG frame 0 bounds: %v", decoded0.Bounds())
	}

	// Verify chunk structure, CRCs, acTL, fcTL, fdAT, iCCP, and sequence numbers.
	chunks := inspectPNGChunks(t, apngBytes)
	counts := make(map[string]int)
	var seqs []uint32
	for _, c := range chunks {
		counts[c.typ]++
		if c.typ == "fcTL" || c.typ == "fdAT" {
			seqs = append(seqs, binary.BigEndian.Uint32(c.data[0:4]))
		}
	}
	for _, want := range []string{"IHDR", "iCCP", "acTL", "fcTL", "IDAT", "fdAT", "IEND"} {
		if counts[want] == 0 {
			t.Errorf("APNG missing required chunk %s (counts=%v)", want, counts)
		}
	}
	if counts["fcTL"] != 2 {
		t.Errorf("expected 2 fcTL chunks, got %d", counts["fcTL"])
	}
	for i, s := range seqs {
		if s != uint32(i) {
			t.Errorf("APNG sequence_number[%d] = %d, want %d", i, s, i)
		}
	}
}

func inspectPNGChunks(t *testing.T, b []byte) []pngChunk {
	t.Helper()
	if len(b) < 8 || !bytes.Equal(b[:8], pngSignature) {
		t.Fatalf("invalid PNG signature")
	}
	var out []pngChunk
	off := 8
	for off+12 <= len(b) {
		length := int(binary.BigEndian.Uint32(b[off : off+4]))
		typ := string(b[off+4 : off+8])
		data := b[off+8 : off+8+length]
		gotCRC := binary.BigEndian.Uint32(b[off+8+length : off+12+length])

		h := crc32.NewIEEE()
		_, _ = h.Write([]byte(typ))
		_, _ = h.Write(data)
		if h.Sum32() != gotCRC {
			t.Fatalf("chunk %s CRC mismatch: got %#x, want %#x", typ, gotCRC, h.Sum32())
		}
		out = append(out, pngChunk{typ: typ, data: data})
		off += 12 + length
		if typ == "IEND" {
			break
		}
	}
	return out
}

func TestDiffDimensions(t *testing.T) {
	for _, tt := range []struct {
		w, h int
		rect [4]int
		pct  float64
	}{
		{4, 2, [4]int{2, 0, 2, 2}, 50},
		{2, 4, [4]int{0, 2, 2, 2}, 50},
		{4, 4, [4]int{0, 0, 4, 4}, 75},
		{1, 4, [4]int{0, 0, 2, 4}, 4.0 / 6 * 100},
	} {
		a, b := image.NewNRGBA(image.Rect(0, 0, 2, 2)), image.NewNRGBA(image.Rect(0, 0, tt.w, tt.h))
		for range 2 {
			d := CompareImages(a, b, nil, 1, 0, 0)
			if d.ChangedRect != tt.rect || math.Abs(d.ChangedPct-tt.pct) > 1e-9 || len(d.Hotspots) != 1 || d.Hotspots[0].ChangedPct != d.ChangedPct {
				t.Errorf("%v vs %v: %+v, want rect %v and %g%%", a.Bounds(), b.Bounds(), d, tt.rect, tt.pct)
			}
			a, b = b, a
		}
	}
}

func TestDiffTransparency(t *testing.T) {
	a := image.NewNRGBA(image.Rect(0, 0, 1, 1))
	b := makeSolidNRGBA(1, 1, color.NRGBA{A: 255})
	if d := CompareImages(a, b, nil, 1, 0, 0); d.Passed || d.MeanDeltaE < 99 {
		t.Errorf("opaque black vs transparent: %+v", d)
	}
	b.SetNRGBA(0, 0, color.NRGBA{R: 255})
	if d := CompareImages(a, b, nil, 1, 0, 0); !d.Passed || d.MeanDeltaE != 0 {
		t.Errorf("hidden color: %+v", d)
	}
}

func TestSSIMIncludesPartialBlocks(t *testing.T) {
	a := image.NewNRGBA(image.Rect(0, 0, 9, 9))
	b := image.NewNRGBA(a.Bounds())
	b.SetNRGBA(8, 8, color.NRGBA{A: 255})
	if d := CompareImages(a, b, nil, 1, 0, 0); d.SSIM >= 1 || d.SSIM < 80.0/81 {
		t.Errorf("last pixel change: SSIM = %g", d.SSIM)
	}
}

func TestAuditLevelsAndAssertions(t *testing.T) {
	img := makeSolidNRGBA(40, 20, color.NRGBA{255, 255, 255, 255})
	fillRect(img, image.Rect(0, 0, 10, 20), color.NRGBA{105, 105, 105, 255})
	nodes := []Node{
		{Role: "AXStaticText", Width: 40, Height: 20},
		{Role: "AXImage", X: 5, Width: 40, Height: 20},
	}
	for _, level := range []string{"AA", "AAA"} {
		rep := Audit(img, nil, nodes, 1, level)
		// The text measures about 5.5:1. The stricter assertion must
		// fail even when the selected audit level emits no issue.
		iss := findIssue(rep.Issues, "low_contrast")
		if (iss != nil) != (level == "AAA") || iss != nil && iss.Severity != "error" {
			t.Errorf("%s: issues %+v", level, rep.Issues)
		}
		results := EvaluateAssertions([]string{"contrast >= 4.5", "contrast >= 7", "no_clipping", "no_overlaps"}, rep, nil, nodes, 1)
		for i, r := range results {
			if r.Passed != (i == 0) {
				t.Errorf("%s: %+v", level, r)
			}
		}
	}
	rep := Audit(img, nil, nil, 1, "AA")
	if r := EvaluateAssertions([]string{"contrast >= 4.5"}, rep, nil, nil, 1)[0]; r.Passed || !strings.Contains(r.Reason, "no contrast") {
		t.Errorf("missing measurements: %+v", r)
	}
}
