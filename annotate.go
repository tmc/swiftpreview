//go:build darwin && arm64

package main

import (
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"sync"
	"time"

	ui "github.com/tmc/swiftui"
)

// HumanAnnotation records a human click or marquee selection and note on a
// rendered preview or gallery tile for consumption by agents.
type HumanAnnotation struct {
	ID          string                `json:"id"`
	CreatedAt   time.Time             `json:"created_at"`
	PreviewName string                `json:"preview_name"`
	TileID      string                `json:"tile_id,omitempty"`
	File        string                `json:"file,omitempty"`
	Rect        [4]float64            `json:"rect"` // top-left x, y, w, h in preview points
	Note        string                `json:"note"`
	CropPNGPath string                `json:"crop_png_path,omitempty"`
	HitNode     *ui.AccessibilityNode `json:"hit_node,omitempty"`
}

func defaultAnnotationsPath() string {
	return filepath.Join(os.TempDir(), "swiftpreview-annotations.json")
}

// annotationStore holds human annotations in memory and mirrors them
// atomically to disk so external MCP servers can read them without a socket.
type annotationStore struct {
	mu          sync.Mutex
	items       []HumanAnnotation
	persistPath string
	seq         uint64
}

func newAnnotationStore(persistPath string) *annotationStore {
	if persistPath == "" {
		persistPath = defaultAnnotationsPath()
	}
	return &annotationStore{
		persistPath: persistPath,
	}
}

// Add appends ann to the store, assigning an ID and CreatedAt timestamp if
// unset, and persists the updated list atomically.
func (s *annotationStore) Add(ann HumanAnnotation) (HumanAnnotation, error) {
	s.mu.Lock()
	defer s.mu.Unlock()

	s.seq++
	if ann.CreatedAt.IsZero() {
		ann.CreatedAt = time.Now().UTC()
	}
	if ann.ID == "" {
		ann.ID = fmt.Sprintf("ann-%d-%d", ann.CreatedAt.UnixMilli(), s.seq)
	}
	if ann.HitNode != nil {
		cp := *ann.HitNode
		ann.HitNode = &cp
	}
	s.items = append(s.items, ann)
	if err := writeAnnotationsAtomic(s.persistPath, s.items); err != nil {
		return ann, err
	}
	return ann, nil
}

// List returns a copy of all stored annotations in chronological order.
func (s *annotationStore) List() []HumanAnnotation {
	s.mu.Lock()
	defer s.mu.Unlock()

	out := make([]HumanAnnotation, len(s.items))
	for i, item := range s.items {
		if item.HitNode != nil {
			cp := *item.HitNode
			item.HitNode = &cp
		}
		out[i] = item
	}
	return out
}

// Latest returns the most recently added annotation, if any.
func (s *annotationStore) Latest() (HumanAnnotation, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if len(s.items) == 0 {
		return HumanAnnotation{}, false
	}
	item := s.items[len(s.items)-1]
	if item.HitNode != nil {
		cp := *item.HitNode
		item.HitNode = &cp
	}
	return item, true
}

// Clear removes all stored annotations, deletes any generated crop PNG files
// they referenced, and persists an empty JSON array.
func (s *annotationStore) Clear() error {
	s.mu.Lock()
	defer s.mu.Unlock()

	var crops []string
	for _, item := range s.items {
		if item.CropPNGPath != "" {
			crops = append(crops, item.CropPNGPath)
		}
	}
	s.items = nil
	err := writeAnnotationsAtomic(s.persistPath, []HumanAnnotation{})
	for _, p := range crops {
		_ = os.Remove(p)
	}
	return err
}

func writeAnnotationsAtomic(path string, items []HumanAnnotation) error {
	if path == "" {
		return nil
	}
	if items == nil {
		items = []HumanAnnotation{}
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return fmt.Errorf("annotations: mkdir %s: %w", dir, err)
	}
	data, err := json.MarshalIndent(items, "", "  ")
	if err != nil {
		return fmt.Errorf("annotations: marshal: %w", err)
	}
	data = append(data, '\n')

	tmp, err := os.CreateTemp(dir, ".swiftpreview-annotations-*.tmp")
	if err != nil {
		return fmt.Errorf("annotations: create temp: %w", err)
	}
	tmpPath := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpPath)
		}
	}()

	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("annotations: write temp: %w", err)
	}
	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("annotations: chmod temp: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("annotations: close temp: %w", err)
	}
	if err := os.Rename(tmpPath, path); err != nil {
		return fmt.Errorf("annotations: rename to %s: %w", path, err)
	}
	cleanup = false
	return nil
}

func readAnnotationsFile(path string) ([]HumanAnnotation, error) {
	if path == "" {
		path = defaultAnnotationsPath()
	}
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, fmt.Errorf("annotations: read %s: %w", path, err)
	}
	var items []HumanAnnotation
	if err := json.Unmarshal(data, &items); err != nil {
		return nil, fmt.Errorf("annotations: decode %s: %w", path, err)
	}
	return items, nil
}

// normalizeSelectionRect converts a drag start/end pair into a top-left
// [x, y, w, h] rectangle. Tiny drags (<8pt) are expanded into a 48x48 click box.
func normalizeSelectionRect(start, end ui.Point) [4]float64 {
	x := math.Min(start.X, end.X)
	y := math.Min(start.Y, end.Y)
	w := math.Abs(end.X - start.X)
	h := math.Abs(end.Y - start.Y)
	if w < 8 && h < 8 {
		const clickSize = 48
		x = math.Max(0, end.X-clickSize/2)
		y = math.Max(0, end.Y-clickSize/2)
		w = clickSize
		h = clickSize
	}
	if x < 0 {
		x = 0
	}
	if y < 0 {
		y = 0
	}
	return [4]float64{x, y, w, h}
}

// hitTestAccessibilityNodes returns a copy of the smallest accessibility node
// containing the center of rect (or intersecting rect if none contains the center).
func hitTestAccessibilityNodes(nodes []ui.AccessibilityNode, rect [4]float64) *ui.AccessibilityNode {
	if len(nodes) == 0 {
		return nil
	}
	cx := rect[0] + rect[2]/2
	cy := rect[1] + rect[3]/2

	bestIdx := -1
	bestArea := math.MaxFloat64
	for i, n := range nodes {
		if n.Width <= 0 || n.Height <= 0 {
			continue
		}
		if cx >= n.X && cx <= n.X+n.Width && cy >= n.Y && cy <= n.Y+n.Height {
			area := n.Width * n.Height
			if area < bestArea {
				bestArea = area
				bestIdx = i
			}
		}
	}
	if bestIdx >= 0 {
		cp := nodes[bestIdx]
		return &cp
	}

	// Fallback: smallest node intersecting rect.
	rx2 := rect[0] + rect[2]
	ry2 := rect[1] + rect[3]
	for i, n := range nodes {
		if n.Width <= 0 || n.Height <= 0 {
			continue
		}
		if n.X < rx2 && n.X+n.Width > rect[0] && n.Y < ry2 && n.Y+n.Height > rect[1] {
			area := n.Width * n.Height
			if area < bestArea {
				bestArea = area
				bestIdx = i
			}
		}
	}
	if bestIdx >= 0 {
		cp := nodes[bestIdx]
		return &cp
	}
	return nil
}

// cropAnnotationPNG crops srcPNG around rect (in top-left preview points scaled
// by scale), zooms the crop 2x with crisp nearest-neighbor scaling, draws a red
// highlight border around the selected region and outer frame, and writes outPath.
func cropAnnotationPNG(srcPNG string, rect [4]float64, scale float64, outPath string) error {
	if srcPNG == "" {
		return fmt.Errorf("crop annotation: empty source PNG path")
	}
	if outPath == "" {
		return fmt.Errorf("crop annotation: empty output PNG path")
	}
	if scale <= 0 {
		scale = 1
	}

	f, err := os.Open(srcPNG)
	if err != nil {
		return fmt.Errorf("crop annotation: open %s: %w", srcPNG, err)
	}
	src, err := png.Decode(f)
	_ = f.Close()
	if err != nil {
		return fmt.Errorf("crop annotation: decode %s: %w", srcPNG, err)
	}

	bounds := src.Bounds()
	if bounds.Empty() {
		return fmt.Errorf("crop annotation: empty source image")
	}

	selX := int(math.Round(rect[0] * scale))
	selY := int(math.Round(rect[1] * scale))
	selW := int(math.Round(rect[2] * scale))
	selH := int(math.Round(rect[3] * scale))

	if selW <= 0 || selH <= 0 {
		defaultSpan := int(math.Round(48 * scale))
		if defaultSpan < 16 {
			defaultSpan = 16
		}
		selX -= defaultSpan / 2
		selY -= defaultSpan / 2
		selW = defaultSpan
		selH = defaultSpan
	}

	// Clamp selection into source bounds.
	selRect := image.Rect(
		bounds.Min.X+selX,
		bounds.Min.Y+selY,
		bounds.Min.X+selX+selW,
		bounds.Min.Y+selY+selH,
	).Intersect(bounds)
	if selRect.Empty() {
		selRect = bounds
	}

	// Add modest surrounding context around the selection.
	padX := max(16, selRect.Dx()/4)
	padY := max(16, selRect.Dy()/4)
	cropRect := image.Rect(
		selRect.Min.X-padX,
		selRect.Min.Y-padY,
		selRect.Max.X+padX,
		selRect.Max.Y+padY,
	).Intersect(bounds)
	if cropRect.Empty() {
		cropRect = bounds
	}

	const zoom = 2
	outW := cropRect.Dx() * zoom
	outH := cropRect.Dy() * zoom
	dst := image.NewRGBA(image.Rect(0, 0, outW, outH))

	for y := 0; y < cropRect.Dy(); y++ {
		sy := cropRect.Min.Y + y
		dy := y * zoom
		for x := 0; x < cropRect.Dx(); x++ {
			c := src.At(cropRect.Min.X+x, sy)
			dx := x * zoom
			dst.Set(dx, dy, c)
			dst.Set(dx+1, dy, c)
			dst.Set(dx, dy+1, c)
			dst.Set(dx+1, dy+1, c)
		}
	}

	red := color.RGBA{R: 255, G: 59, B: 48, A: 255}

	// Draw outer 2px red border around the zoomed crop.
	drawRectBorder(dst, image.Rect(0, 0, outW, outH), 2, red)

	// Draw 3px red highlight box around the exact annotated selection inside the crop.
	inner := image.Rect(
		(selRect.Min.X-cropRect.Min.X)*zoom,
		(selRect.Min.Y-cropRect.Min.Y)*zoom,
		(selRect.Max.X-cropRect.Min.X)*zoom,
		(selRect.Max.Y-cropRect.Min.Y)*zoom,
	)
	drawRectBorder(dst, inner, 3, red)

	if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
		return fmt.Errorf("crop annotation: mkdir: %w", err)
	}
	out, err := os.Create(outPath)
	if err != nil {
		return fmt.Errorf("crop annotation: create %s: %w", outPath, err)
	}
	if err := png.Encode(out, dst); err != nil {
		_ = out.Close()
		_ = os.Remove(outPath)
		return fmt.Errorf("crop annotation: encode %s: %w", outPath, err)
	}
	if err := out.Close(); err != nil {
		return fmt.Errorf("crop annotation: close %s: %w", outPath, err)
	}
	return nil
}

func drawRectBorder(img *image.RGBA, r image.Rectangle, thickness int, c color.RGBA) {
	b := img.Bounds()
	r = r.Intersect(b)
	if r.Empty() || thickness <= 0 {
		return
	}
	for t := 0; t < thickness; t++ {
		minX, maxX := r.Min.X+t, r.Max.X-1-t
		minY, maxY := r.Min.Y+t, r.Max.Y-1-t
		if minX > maxX || minY > maxY {
			break
		}
		for x := minX; x <= maxX; x++ {
			img.SetRGBA(x, minY, c)
			img.SetRGBA(x, maxY, c)
		}
		for y := minY; y <= maxY; y++ {
			img.SetRGBA(minX, y, c)
			img.SetRGBA(maxX, y, c)
		}
	}
}

func formatRectLabel(rect [4]float64) string {
	if rect[2] <= 0 || rect[3] <= 0 {
		return "Click or drag preview to select region"
	}
	return fmt.Sprintf("(%.0f, %.0f · %.0f×%.0f)", rect[0], rect[1], rect[2], rect[3])
}

// buildAnnotationOverlay constructs the interactive marquee-drag overlay for a
// preview canvas. When active is false, it is invisible and passes hit-testing
// through so live preview controls remain interactive and @State stays intact.
func buildAnnotationOverlay(active bool, rect [4]float64, onUpdate func([4]float64)) ui.View {
	drag := ui.NewDragGesture().
		MinimumDistance(0).
		OnChanged(func(v ui.DragGestureValue) {
			onUpdate(normalizeSelectionRect(v.StartLocation, v.Location))
		}).
		OnEnded(func(v ui.DragGestureValue) {
			onUpdate(normalizeSelectionRect(v.StartLocation, v.Location))
		})

	selOpacity := 0.0
	selW := rect[2]
	selH := rect[3]
	if active && selW > 0 && selH > 0 {
		selOpacity = 1.0
	}
	if selW <= 0 {
		selW = 1
	}
	if selH <= 0 {
		selH = 1
	}

	box := ui.RoundedRectangle(4).
		Stroke(ui.ColorBlue, 2).
		BackgroundColor(ui.ColorBlue.Opacity(0.14)).
		CornerRadius(4).
		FrameSize(selW, selH).
		Offset(rect[0], rect[1]).
		Opacity(selOpacity).
		AllowsHitTesting(false)

	opacity := 0.0
	if active {
		opacity = 1.0
	}
	return ui.Rectangle().
		ForegroundStyle(ui.ColorClear).
		FillSize().
		ContentShapeRectangle().
		Gesture(drag).
		OverlayAligned(box, ui.AlignTopLeading).
		Opacity(opacity).
		AllowsHitTesting(active)
}

// buildAnnotationBar constructs the floating bottom annotation composer bar.
func buildAnnotationBar(active, dark bool, rect [4]float64, note *ui.State[string], onSend, onClear func()) ui.View {
	barBg := ui.ColorWhite.Opacity(0.96)
	borderCol := ui.ColorGray.Opacity(0.28)
	if dark {
		barBg = ui.ColorRGB(0.16, 0.16, 0.19).Opacity(0.96)
		borderCol = ui.ColorWhite.Opacity(0.14)
	}

	opacity := 0.0
	if active {
		opacity = 1.0
	}

	coordPill := ui.HStack(
		ui.ImageSystem("scope").Font(ui.FontCaption).ForegroundStyle(ui.ColorBlue),
		ui.Text(formatRectLabel(rect)).
			Font(ui.FontSystemDesign(11, ui.WeightMedium, ui.FontDesignMonospaced)).
			ForegroundStyleNamed("secondary").
			LineLimit(1),
	).Spacing(5).
		PaddingEdges(ui.EdgeHorizontal, 8).
		PaddingEdges(ui.EdgeVertical, 4).
		BackgroundRoundedRect(ui.ColorBlue.Opacity(0.12), 6)

	input := ui.TextFieldCallbacks(
		"Add note for agent (e.g. 'tighten legend padding')...",
		note.Binding(),
		nil,
		onSend,
	).TextFieldStyle(ui.TextFieldStyleRoundedBorder)

	return ui.HStack(
		coordPill,
		input,
		ui.Button("Send to Agent", onSend).
			ButtonStyle(ui.ButtonStyleBorderedProminent),
		ui.Button("Clear", onClear).
			ButtonStyle(ui.ButtonStyleBordered),
	).Spacing(10).
		PaddingEdges(ui.EdgeHorizontal, 12).
		PaddingEdges(ui.EdgeVertical, 10).
		BackgroundRoundedRect(barBg, 12).
		Overlay(ui.RoundedRectangle(12).Stroke(borderCol, 1).AllowsHitTesting(false)).
		Shadow(ui.ColorBlack.Opacity(0.22), 12, 0, 4).
		Padding(12).
		Opacity(opacity).
		AllowsHitTesting(active)
}
