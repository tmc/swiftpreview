// Package visualoracle provides fast visual linting, WCAG/HIG auditing,
// perceptual image diffing, declarative visual assertions, contact-sheet
// composition, and lossless Display-P3 APNG/GIF encoding.
package visualoracle

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"image"
	"math"
	"strings"
)

// Node describes a UI accessibility element in top-left root-relative points.
type Node struct {
	Role   string  `json:"role"`
	Label  string  `json:"label,omitempty"`
	Title  string  `json:"title,omitempty"`
	Value  string  `json:"value,omitempty"`
	X      float64 `json:"x"`
	Y      float64 `json:"y"`
	Width  float64 `json:"width"`
	Height float64 `json:"height"`
	Depth  int     `json:"depth"`
}

// AuditIssue describes a single visual, accessibility, or HIG finding.
type AuditIssue struct {
	Code     string `json:"code"`
	Severity string `json:"severity"` // "error" or "warning"
	Message  string `json:"message"`
	Node     *Node  `json:"node,omitempty"`
	Rect     [4]int `json:"rect,omitempty"` // x, y, w, h in image pixels
}

type contrastSample struct {
	ratio float64
	rect  [4]int
}

// AuditReport summarizes pixel-level and structural visual-audit checks.
type AuditReport struct {
	contrasts               []contrastSample
	Blank                   bool         `json:"blank"`
	PlaceholderYellowPixels int          `json:"placeholder_yellow_pixels"`
	ColoredPixels           int          `json:"colored_pixels"`
	ContentCoveragePct      float64      `json:"content_coverage_pct"`
	ColorSpace              string       `json:"color_space"` // "display-p3" or "srgb"
	Issues                  []AuditIssue `json:"issues,omitempty"`
	Warnings                []string     `json:"warnings,omitempty"`
}

var pngSignature = []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}

// DetectColorSpace inspects raw PNG bytes for a Display-P3 iCCP or cICP chunk.
// It returns "display-p3" when detected and "srgb" otherwise.
func DetectColorSpace(pngBytes []byte) string {
	if len(pngBytes) < 8 || !bytes.Equal(pngBytes[:8], pngSignature) {
		return "srgb"
	}
	off := 8
	for off+12 <= len(pngBytes) {
		length := int(binary.BigEndian.Uint32(pngBytes[off : off+4]))
		chunkType := string(pngBytes[off+4 : off+8])
		dataStart := off + 8
		dataEnd := dataStart + length
		if length < 0 || dataEnd+4 > len(pngBytes) {
			break
		}
		data := pngBytes[dataStart:dataEnd]
		switch chunkType {
		case "iCCP":
			// Profile name is a null-terminated Latin-1 string (1..79 bytes).
			if nul := bytes.IndexByte(data, 0); nul > 0 {
				name := strings.ToLower(string(data[:nul]))
				if strings.Contains(name, "p3") {
					return "display-p3"
				}
			}
		case "cICP":
			// ITU-T H.273 colour primaries code 12 is Display P3 (D65).
			if len(data) >= 1 && data[0] == 12 {
				return "display-p3"
			}
		case "IDAT", "IEND":
			return "srgb"
		}
		off = dataEnd + 4
	}
	return "srgb"
}

// Audit inspects img (and optional raw pngBytes) for blank frames,
// placeholder-yellow pixels, content coverage, color space, and — when level
// is "AA", "AAA", "hig", or "full" — WCAG 2.1 contrast, macOS HIG hit targets, sibling
// overlaps, out-of-bounds clipping, and unlabeled interactive controls.
func Audit(img image.Image, pngBytes []byte, nodes []Node, scale float64, level string) AuditReport {
	if scale <= 0 {
		scale = 1.0
	}
	report := AuditReport{
		ColorSpace: DetectColorSpace(pngBytes),
	}

	if img == nil || img.Bounds().Empty() {
		report.Blank = true
		msg := "frame appears blank or near-empty (0 non-background pixels)"
		report.Warnings = append(report.Warnings, msg)
		report.Issues = append(report.Issues, AuditIssue{
			Code:     "blank_frame",
			Severity: "error",
			Message:  msg,
		})
		return report
	}

	bounds := img.Bounds()
	w, h := bounds.Dx(), bounds.Dy()
	totalPixels := w * h

	placeholderYellow, colored := scanPixelsFast(img)
	report.PlaceholderYellowPixels = placeholderYellow
	report.ColoredPixels = colored
	if totalPixels > 0 {
		report.ContentCoveragePct = float64(colored) / float64(totalPixels) * 100.0
	}

	if placeholderYellow > 40 {
		msg := fmt.Sprintf("detected %d placeholder-yellow pixels (possible unsupported view)", placeholderYellow)
		report.Warnings = append(report.Warnings, msg)
		report.Issues = append(report.Issues, AuditIssue{
			Code:     "placeholder_yellow",
			Severity: "error",
			Message:  msg,
		})
	}
	if colored < 100 {
		report.Blank = true
		msg := fmt.Sprintf("frame appears blank or near-empty (%d non-background pixels)", colored)
		report.Warnings = append(report.Warnings, msg)
		report.Issues = append(report.Issues, AuditIssue{
			Code:     "blank_frame",
			Severity: "error",
			Message:  msg,
		})
	}
	if iss, ok := DetectLargeBlackRegion(img); ok {
		report.Warnings = append(report.Warnings, iss.Message)
		report.Issues = append(report.Issues, iss)
	}

	lvl := strings.ToLower(strings.TrimSpace(level))
	switch lvl {
	case "aa", "aaa", "hig", "full":
		rootW := float64(w) / scale
		rootH := float64(h) / scale
		displayP3 := report.ColorSpace == "display-p3"
		auditHIG(img, nodes, scale, rootW, rootH, displayP3, lvl, &report)
	}

	return report
}

// CheckOverflow reports an "intrinsic_overflow" warning issue when the view's
// intrinsic fitting size exceeds the rendered frame by more than 1pt along
// either axis.
func CheckOverflow(renderW, renderH, fittingW, fittingH float64) (AuditIssue, bool) {
	if renderW <= 0 || renderH <= 0 || fittingW <= 0 || fittingH <= 0 {
		return AuditIssue{}, false
	}
	if fittingW > renderW+1 || fittingH > renderH+1 {
		msg := fmt.Sprintf("intrinsic size %.0fx%.0fpt exceeds rendered frame %.0fx%.0fpt (possible overflow/clipping)",
			fittingW, fittingH, renderW, renderH)
		return AuditIssue{
			Code:     "intrinsic_overflow",
			Severity: "warning",
			Message:  msg,
		}, true
	}
	return AuditIssue{}, false
}

// RecordOverflow checks whether fittingW x fittingH exceeds renderW x renderH
// by more than 1pt and, when it does, appends the issue and warning to r.
func (r *AuditReport) RecordOverflow(renderW, renderH, fittingW, fittingH float64) bool {
	iss, ok := CheckOverflow(renderW, renderH, fittingW, fittingH)
	if !ok {
		return false
	}
	r.Issues = append(r.Issues, iss)
	r.Warnings = append(r.Warnings, iss.Message)
	return true
}

// DetectLargeBlackRegion checks img for large pure-black (R<=4, G<=4, B<=4,
// A>=250) bar or region artifacts such as macOS selected List row black bars
// or segmented Picker black rows. It flags either:
//   - a contiguous horizontal pure-black band >= 40% of image width and >= 18px
//     tall on a non-pure-black background (including dark gray #1E1E1E), or
//   - pure-black pixels exceeding 25% of a non-dark frame.
func DetectLargeBlackRegion(img image.Image) (AuditIssue, bool) {
	if img == nil || img.Bounds().Empty() {
		return AuditIssue{}, false
	}
	b := img.Bounds()
	w, h := b.Dx(), b.Dy()
	totalPixels := w * h
	if totalPixels == 0 {
		return AuditIssue{}, false
	}

	bgR, bgG, bgB, bgA := pixelAtUnpremul(img, b.Min.X, b.Min.Y)
	if isPureBlack(bgR, bgG, bgB, bgA) {
		return AuditIssue{}, false
	}
	bgIsDark := int(bgR)+int(bgG)+int(bgB) <= 180

	minBandW := int(math.Ceil(float64(w) * 0.40))
	if minBandW < 1 {
		minBandW = 1
	}
	const minBandH = 18

	var (
		pureBlackPixels int
		pbMinX, pbMinY  = w, h
		pbMaxX, pbMaxY  = -1, -1

		activeStartY, activeX0, activeX1, activeH int
		bestX0, bestY0, bestW, bestH              int
	)

	flushBand := func() {
		if activeH >= minBandH {
			bw := activeX1 - activeX0
			if bw*activeH > bestW*bestH {
				bestX0, bestY0, bestW, bestH = activeX0, activeStartY, bw, activeH
			}
		}
		activeH = 0
	}

	for y := 0; y < h; y++ {
		var (
			curStart, curLen   int
			bestStart, bestLen int
		)
		for x := 0; x < w; x++ {
			r, g, bl, a := pixelAtUnpremul(img, b.Min.X+x, b.Min.Y+y)
			if isPureBlack(r, g, bl, a) {
				pureBlackPixels++
				if x < pbMinX {
					pbMinX = x
				}
				if y < pbMinY {
					pbMinY = y
				}
				if x > pbMaxX {
					pbMaxX = x
				}
				if y > pbMaxY {
					pbMaxY = y
				}
				if curLen == 0 {
					curStart = x
				}
				curLen++
				if curLen > bestLen {
					bestStart, bestLen = curStart, curLen
				}
			} else {
				curLen = 0
			}
		}

		if bestLen >= minBandW {
			runX0, runX1 := bestStart, bestStart+bestLen
			if activeH > 0 {
				ix0 := maxInt(activeX0, runX0)
				ix1 := minInt(activeX1, runX1)
				if ix1-ix0 >= minBandW {
					activeX0, activeX1 = ix0, ix1
					activeH++
				} else {
					flushBand()
					activeStartY, activeX0, activeX1, activeH = y, runX0, runX1, 1
				}
			} else {
				activeStartY, activeX0, activeX1, activeH = y, runX0, runX1, 1
			}
		} else if activeH > 0 {
			flushBand()
		}
	}
	if activeH > 0 {
		flushBand()
	}

	if bestH >= minBandH {
		rect := [4]int{bestX0, bestY0, bestW, bestH}
		msg := fmt.Sprintf("detected large pure-black region (%dx%dpx at %d,%d; possible selection bar or rendering artifact)",
			bestW, bestH, bestX0, bestY0)
		return AuditIssue{
			Code:     "large_black_region",
			Severity: "warning",
			Message:  msg,
			Rect:     rect,
		}, true
	}

	if !bgIsDark && float64(pureBlackPixels)/float64(totalPixels) > 0.25 {
		rect := [4]int{pbMinX, pbMinY, pbMaxX - pbMinX + 1, pbMaxY - pbMinY + 1}
		pct := float64(pureBlackPixels) / float64(totalPixels) * 100.0
		msg := fmt.Sprintf("detected large pure-black area (%.1f%% of non-dark frame; possible rendering artifact)", pct)
		return AuditIssue{
			Code:     "large_black_region",
			Severity: "warning",
			Message:  msg,
			Rect:     rect,
		}, true
	}

	return AuditIssue{}, false
}

func isPureBlack(r, g, b, a uint8) bool {
	return r <= 4 && g <= 4 && b <= 4 && a >= 250
}

func pixelAtUnpremul(img image.Image, x, y int) (uint8, uint8, uint8, uint8) {
	switch m := img.(type) {
	case *image.NRGBA:
		off := m.PixOffset(x, y)
		return m.Pix[off], m.Pix[off+1], m.Pix[off+2], m.Pix[off+3]
	case *image.RGBA:
		off := m.PixOffset(x, y)
		return unpremul(m.Pix[off], m.Pix[off+1], m.Pix[off+2], m.Pix[off+3])
	default:
		r16, g16, b16, a16 := img.At(x, y).RGBA()
		return unpremul16(r16, g16, b16, a16)
	}
}

// scanPixelsFast performs a direct Pix-slice scan on *image.NRGBA and *image.RGBA
// images (falling back to img.At for other types).
func scanPixelsFast(img image.Image) (placeholderYellow, colored int) {
	b := img.Bounds()
	switch m := img.(type) {
	case *image.NRGBA:
		baseOff := m.PixOffset(b.Min.X, b.Min.Y)
		bgR, bgG, bgB, bgA := m.Pix[baseOff], m.Pix[baseOff+1], m.Pix[baseOff+2], m.Pix[baseOff+3]
		w, h := b.Dx(), b.Dy()
		for y := 0; y < h; y++ {
			row := m.Pix[baseOff+y*m.Stride : baseOff+y*m.Stride+w*4]
			for i := 0; i < len(row); i += 4 {
				r, g, bl, a := row[i], row[i+1], row[i+2], row[i+3]
				if a > 200 && r >= 240 && g >= 190 && g <= 220 && bl <= 30 {
					placeholderYellow++
				}
				if absDiffU8(r, bgR) > 6 || absDiffU8(g, bgG) > 6 || absDiffU8(bl, bgB) > 6 || absDiffU8(a, bgA) > 6 {
					colored++
				}
			}
		}
		return placeholderYellow, colored

	case *image.RGBA:
		baseOff := m.PixOffset(b.Min.X, b.Min.Y)
		bgR, bgG, bgB, bgA := unpremul(m.Pix[baseOff], m.Pix[baseOff+1], m.Pix[baseOff+2], m.Pix[baseOff+3])
		w, h := b.Dx(), b.Dy()
		for y := 0; y < h; y++ {
			row := m.Pix[baseOff+y*m.Stride : baseOff+y*m.Stride+w*4]
			for i := 0; i < len(row); i += 4 {
				r, g, bl, a := unpremul(row[i], row[i+1], row[i+2], row[i+3])
				if a > 200 && r >= 240 && g >= 190 && g <= 220 && bl <= 30 {
					placeholderYellow++
				}
				if absDiffU8(r, bgR) > 6 || absDiffU8(g, bgG) > 6 || absDiffU8(bl, bgB) > 6 || absDiffU8(a, bgA) > 6 {
					colored++
				}
			}
		}
		return placeholderYellow, colored

	default:
		bgR16, bgG16, bgB16, bgA16 := img.At(b.Min.X, b.Min.Y).RGBA()
		bgR, bgG, bgB, bgA := unpremul16(bgR16, bgG16, bgB16, bgA16)
		for y := b.Min.Y; y < b.Max.Y; y++ {
			for x := b.Min.X; x < b.Max.X; x++ {
				r16, g16, b16, a16 := img.At(x, y).RGBA()
				r, g, bl, a := unpremul16(r16, g16, b16, a16)
				if a > 200 && r >= 240 && g >= 190 && g <= 220 && bl <= 30 {
					placeholderYellow++
				}
				if absDiffU8(r, bgR) > 6 || absDiffU8(g, bgG) > 6 || absDiffU8(bl, bgB) > 6 || absDiffU8(a, bgA) > 6 {
					colored++
				}
			}
		}
		return placeholderYellow, colored
	}
}

func auditHIG(img image.Image, nodes []Node, scale, rootW, rootH float64, displayP3 bool, level string, report *AuditReport) {
	// 1. Per-node checks: WCAG contrast, hit-target size, clipping, unlabeled controls.
	for i := range nodes {
		n := nodes[i]
		if n.Width <= 0 || n.Height <= 0 {
			continue
		}
		rect := nodeRectPx(n, scale)

		// WCAG 2.1 contrast on text and buttons.
		if n.Role == "AXStaticText" || n.Role == "AXButton" {
			if ratio, ok := BoxContrast(img, rect, displayP3); ok {
				report.contrasts = append(report.contrasts, contrastSample{ratio, rect})
				minRatio, largeRatio := 4.5, 3.0
				if level == "aaa" {
					minRatio, largeRatio = 7, 4.5
				}
				// AX frames give a height estimate, not the font size.
				if n.Height >= 24 {
					minRatio = largeRatio
				}
				if ratio < minRatio {
					sev := "warning"
					if ratio < 3.0 || level == "aa" || level == "aaa" {
						sev = "error"
					}
					nodeCopy := n
					msg := fmt.Sprintf("low contrast %.2f:1 (min %.1f:1) on %s %q", ratio, minRatio, n.Role, nodeDisplayName(n))
					report.Issues = append(report.Issues, AuditIssue{
						Code:     "low_contrast",
						Severity: sev,
						Message:  msg,
						Node:     &nodeCopy,
						Rect:     rect,
					})
					report.Warnings = append(report.Warnings, msg)
				}
			}
		}

		// macOS HIG hit-target check.
		if n.Role == "AXButton" || n.Role == "AXCheckBox" || n.Role == "AXSlider" {
			minDim := math.Min(n.Width, n.Height)
			if minDim < 20 {
				nodeCopy := n
				msg := fmt.Sprintf("hit target too small (%.0fx%.0fpt < 20pt) on %s %q", n.Width, n.Height, n.Role, nodeDisplayName(n))
				report.Issues = append(report.Issues, AuditIssue{
					Code:     "small_hit_target",
					Severity: "error",
					Message:  msg,
					Node:     &nodeCopy,
					Rect:     rect,
				})
				report.Warnings = append(report.Warnings, msg)
			} else if minDim < 24 {
				nodeCopy := n
				msg := fmt.Sprintf("hit target tight (%.0fx%.0fpt < 24pt) on %s %q", n.Width, n.Height, n.Role, nodeDisplayName(n))
				report.Issues = append(report.Issues, AuditIssue{
					Code:     "small_hit_target",
					Severity: "warning",
					Message:  msg,
					Node:     &nodeCopy,
					Rect:     rect,
				})
				report.Warnings = append(report.Warnings, msg)
			}
		}

		// Out-of-bounds clipping check (skip root AXWindow).
		if n.Role != "AXWindow" && n.Role != "AXApplication" {
			const tol = 1.0
			if n.X < -tol || n.Y < -tol || n.X+n.Width > rootW+tol || n.Y+n.Height > rootH+tol {
				nodeCopy := n
				msg := fmt.Sprintf("%s %q clipped outside root %.0fx%.0fpt (at %.0f,%.0f %.0fx%.0f)",
					n.Role, nodeDisplayName(n), rootW, rootH, n.X, n.Y, n.Width, n.Height)
				report.Issues = append(report.Issues, AuditIssue{
					Code:     "out_of_bounds",
					Severity: "warning",
					Message:  msg,
					Node:     &nodeCopy,
					Rect:     rect,
				})
				report.Warnings = append(report.Warnings, msg)
			}
		}

		// Unlabeled interactive controls.
		if isInteractiveRole(n.Role) && nodeDisplayName(n) == "" {
			nodeCopy := n
			msg := fmt.Sprintf("unlabeled interactive control %s at (%.0f,%.0f)", n.Role, n.X, n.Y)
			report.Issues = append(report.Issues, AuditIssue{
				Code:     "unlabeled_control",
				Severity: "warning",
				Message:  msg,
				Node:     &nodeCopy,
				Rect:     rect,
			})
			report.Warnings = append(report.Warnings, msg)
		}
	}

	// 2. Sibling overlap check (IoU > 0.15 among non-container nodes at the same depth).
	byDepth := make(map[int][]int)
	for i, n := range nodes {
		if n.Width <= 0 || n.Height <= 0 || isContainerRole(n.Role) {
			continue
		}
		byDepth[n.Depth] = append(byDepth[n.Depth], i)
	}
	for _, idxs := range byDepth {
		for a := 0; a < len(idxs); a++ {
			na := nodes[idxs[a]]
			for b := a + 1; b < len(idxs); b++ {
				nb := nodes[idxs[b]]
				iou := rectIoU(na, nb)
				if iou > 0.15 {
					nodeCopy := nb
					rect := nodeRectPx(nb, scale)
					msg := fmt.Sprintf("sibling overlap (IoU=%.2f) between %s %q and %s %q",
						iou, na.Role, nodeDisplayName(na), nb.Role, nodeDisplayName(nb))
					report.Issues = append(report.Issues, AuditIssue{
						Code:     "sibling_overlap",
						Severity: "warning",
						Message:  msg,
						Node:     &nodeCopy,
						Rect:     rect,
					})
					report.Warnings = append(report.Warnings, msg)
				}
			}
		}
	}
}

// SpatialSummary prunes empty AXGroup wrappers and emits a compact, structured
// text representation of visible UI roles, text, and top-left frames.
func SpatialSummary(nodes []Node, rootW, rootH float64) string {
	var visible []Node
	for _, n := range nodes {
		if n.Width <= 0 || n.Height <= 0 {
			continue
		}
		if n.Role == "AXGroup" && nodeDisplayName(n) == "" {
			continue
		}
		visible = append(visible, n)
	}

	var sb strings.Builder
	fmt.Fprintf(&sb, "root %.0fx%.0fpt (%d nodes)\n", rootW, rootH, len(visible))
	const maxLines = 40
	limit := len(visible)
	if limit > maxLines {
		limit = maxLines
	}
	for i := 0; i < limit; i++ {
		n := visible[i]
		depth := n.Depth
		if depth < 0 {
			depth = 0
		}
		if depth > 6 {
			depth = 6
		}
		indent := strings.Repeat(" ", depth)
		role := strings.TrimPrefix(n.Role, "AX")
		name := nodeDisplayName(n)
		if len(name) > 36 {
			name = name[:33] + "..."
		}
		if name != "" {
			fmt.Fprintf(&sb, "%s%s %q @(%.0f,%.0f %.0fx%.0f)\n", indent, role, name, n.X, n.Y, n.Width, n.Height)
		} else {
			fmt.Fprintf(&sb, "%s%s @(%.0f,%.0f %.0fx%.0f)\n", indent, role, n.X, n.Y, n.Width, n.Height)
		}
	}
	if len(visible) > maxLines {
		fmt.Fprintf(&sb, "... (+%d more)\n", len(visible)-maxLines)
	}
	return sb.String()
}

func nodeRectPx(n Node, scale float64) [4]int {
	if scale <= 0 {
		scale = 1.0
	}
	return [4]int{
		int(math.Round(n.X * scale)),
		int(math.Round(n.Y * scale)),
		int(math.Round(n.Width * scale)),
		int(math.Round(n.Height * scale)),
	}
}

func nodeDisplayName(n Node) string {
	if s := strings.TrimSpace(n.Label); s != "" {
		return s
	}
	if s := strings.TrimSpace(n.Title); s != "" {
		return s
	}
	return strings.TrimSpace(n.Value)
}

func isInteractiveRole(role string) bool {
	switch role {
	case "AXButton", "AXCheckBox", "AXSlider", "AXPopUpButton",
		"AXTextField", "AXSecureTextField", "AXRadioButton",
		"AXSegmentedControl", "AXMenuButton", "AXComboBox", "AXLink":
		return true
	}
	return false
}

func isContainerRole(role string) bool {
	switch role {
	case "AXApplication", "AXWindow", "AXGroup", "AXScrollArea",
		"AXSplitGroup", "AXSheet", "AXPopover", "AXToolbar",
		"AXTabGroup", "AXList", "AXTable", "AXOutline":
		return true
	}
	return false
}

func rectIoU(a, b Node) float64 {
	x1 := math.Max(a.X, b.X)
	y1 := math.Max(a.Y, b.Y)
	x2 := math.Min(a.X+a.Width, b.X+b.Width)
	y2 := math.Min(a.Y+a.Height, b.Y+b.Height)
	if x2 <= x1 || y2 <= y1 {
		return 0
	}
	inter := (x2 - x1) * (y2 - y1)
	union := a.Width*a.Height + b.Width*b.Height - inter
	if union <= 0 {
		return 0
	}
	return inter / union
}

func absDiffU8(a, b uint8) uint8 {
	if a > b {
		return a - b
	}
	return b - a
}

func unpremul(r, g, b, a uint8) (uint8, uint8, uint8, uint8) {
	if a == 255 || a == 0 {
		return r, g, b, a
	}
	af := uint32(a)
	return uint8(minU32(uint32(r)*255/af, 255)),
		uint8(minU32(uint32(g)*255/af, 255)),
		uint8(minU32(uint32(b)*255/af, 255)),
		a
}

func unpremul16(r16, g16, b16, a16 uint32) (uint8, uint8, uint8, uint8) {
	a := uint8(a16 >> 8)
	if a16 == 0xffff || a16 == 0 {
		return uint8(r16 >> 8), uint8(g16 >> 8), uint8(b16 >> 8), a
	}
	return uint8(minU32(r16*255/a16, 255)),
		uint8(minU32(g16*255/a16, 255)),
		uint8(minU32(b16*255/a16, 255)),
		a
}

func minU32(a, b uint32) uint32 {
	if a < b {
		return a
	}
	return b
}
