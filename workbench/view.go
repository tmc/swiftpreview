//go:build darwin && arm64

package workbench

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/tmc/swiftpreview/internal/annotation"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

func animateWindowState(anim ui.Animation, update func()) {
	if err := ui.WithAnimation(anim, update); err != nil {
		update()
	}
}

func (w *Session) exportPNG() {
	outPath := filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-%d.png", time.Now().UnixNano()))
	if err := w.capture(outPath); err != nil {
		w.status.Set(fmt.Sprintf("Export failed: %v", err))
		return
	}
	w.status.Set("Saved " + filepath.Base(outPath))
}

func (w *Session) submitAnnotation() {
	note := strings.TrimSpace(w.annotateNote.Peek())
	rect := w.selRect.Peek()
	if note == "" && rect[2] <= 0 && rect[3] <= 0 {
		w.status.Set("Select a region or enter a note")
		return
	}

	st := w.Status()
	schemeName := "light"
	if st.Dark {
		schemeName = "dark"
	}
	ann := annotation.Annotation{
		Revision:    st.Revision,
		Scheme:      schemeName,
		PreviewName: "swiftpreview",
		Rect:        rect,
		Note:        note,
	}
	if len(w.files) > 0 {
		ann.File = w.files[0]
	}

	b := w.bundle.Peek()
	sel := w.selected.Peek()
	if b != nil {
		entries := b.Entries()
		if sel >= 0 && sel < len(entries) {
			entry := entries[sel]
			ann.PreviewName = entry.Name
			if loc := entry.Location(); loc != "" {
				if file, _, ok := strings.Cut(loc, ":"); ok && file != "" {
					ann.File = file
				}
			}
			dark := st.Dark
			scheme := ui.ColorSchemeLight
			if dark {
				scheme = ui.ColorSchemeDark
			}
			ts := time.Now().UnixNano()
			snapPath := filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-ann-src-%d.png", ts))
			dir := w.dir
			if w.opts.AnnotationsPath != "" {
				dir = filepath.Dir(w.opts.AnnotationsPath)
			}
			cropPath := filepath.Join(dir, fmt.Sprintf("swiftpreview-ann-crop-%d.png", ts))
			if res, err := ui.RenderHostingPNG(snapPath, entry.View().ColorScheme(scheme), ui.RenderOptions{
				Fit:                      true,
				Dark:                     dark,
				Scale:                    2,
				IncludeAccessibilityTree: true,
			}); err == nil {
				defer os.Remove(snapPath)
				ann.HitNode = annotation.HitTest(res.AccessibilityNodes, rect)
				if err := annotation.Crop(snapPath, rect, 2.0, cropPath); err == nil {
					ann.CropPNGPath = cropPath
				}
			}
		}
	}

	saved, err := w.annotations.Add(ann)
	if err != nil {
		if ann.CropPNGPath != "" {
			_ = os.Remove(ann.CropPNGPath)
		}
		w.status.Set(fmt.Sprintf("Annotation failed: %v", err))
		return
	}
	w.annotateNote.Set("")
	w.justUpdated.Set(true)
	w.status.Set("Annotation saved")
	if notify := w.opts.OnFeedback; notify != nil {
		notify(saved)
	}
}

func (w *Session) clearAnnotationSelection() {
	w.selRect.Set([4]float64{})
	w.annotateNote.Set("")
}

// View builds the full workbench on the host UI thread.
func (w *Session) View() ui.View {
	b := w.bundle.Get()
	sel := w.selected.Get()
	dark := w.darkMode.Get()

	isWatching := w.watching.Get()
	reloading := w.isReloading.Get()
	updated := w.justUpdated.Get()
	statusText := w.status.Get()
	errText := w.loadError.Get()
	annotateOn := w.annotateMode.Get()
	rect := w.selRect.Get()

	var entries []*preview.Entry
	if b != nil {
		entries = b.Entries()
	}

	sidebarBg := ui.ColorRGB(0.95, 0.95, 0.96)
	detailBg := ui.ColorWhite
	scheme := ui.ColorSchemeLight
	schemeIcon := "sun.max.fill"
	if dark {
		sidebarBg = ui.ColorRGB(0.13, 0.13, 0.15)
		detailBg = ui.ColorRGB(0.10, 0.10, 0.11)
		scheme = ui.ColorSchemeDark
		schemeIcon = "moon.fill"
	}

	sidebarHeader := ui.HStack(
		ui.ImageSystem("eye.fill").ForegroundStyle(ui.ColorBlue),
		ui.Text("Previews").Font(ui.FontHeadline),
		ui.Spacer(),
	).Spacing(6).PaddingEdges(ui.EdgeHorizontal, 12).PaddingEdges(ui.EdgeTop, 12).PaddingEdges(ui.EdgeBottom, 6)

	sidebarListRows := make([]ui.Viewable, 0, len(entries)+1)
	for i, entry := range entries {
		idx := i
		active := idx == sel
		row := ui.HStack(
			ui.VStack(
				ui.Text(entry.Name).Font(ui.FontBody).FontWeight(ui.WeightMedium).LineLimit(1),
				ui.Text(entry.Location()).Font(ui.FontCaption2).ForegroundStyleNamed("secondary").LineLimit(1),
			).Alignment(ui.HorizontalLeading).Spacing(2),
			ui.Spacer(),
		).PaddingEdges(ui.EdgeHorizontal, 10).PaddingEdges(ui.EdgeVertical, 8).FillWidth()
		if active {
			row = row.BackgroundColor(ui.ColorBlue.Opacity(0.28)).CornerRadius(8)
		}
		sidebarListRows = append(sidebarListRows,
			ui.ButtonView(row, func() {

				w.selected.Set(idx)
			}).
				ButtonStyle(ui.ButtonStylePlain),
		)
	}
	if len(entries) == 0 {
		sidebarListRows = append(sidebarListRows,
			ui.Text("No #Preview loaded yet.").
				Font(ui.FontCaption).
				ForegroundStyleNamed("secondary"),
		)
	}

	sidebar := ui.VStack(
		sidebarHeader,
		ui.ScrollView(
			ui.VStack(sidebarListRows...).
				Alignment(ui.HorizontalLeading).
				Spacing(4).
				PaddingEdges(ui.EdgeHorizontal, 10).
				PaddingEdges(ui.EdgeBottom, 12).
				FillWidth(),
		).Axes(ui.AxisVertical),
	).Alignment(ui.HorizontalLeading).
		Spacing(0).
		FrameWidth(230).
		FillHeight().
		BackgroundColor(sidebarBg).
		Clipped()

	statusIcon := "checkmark.circle.fill"
	statusIconColor := ui.ColorGreen
	statusIconOpacity := 0.0
	if reloading {
		statusIcon = "arrow.triangle.2.circlepath"
		statusIconColor = ui.ColorBlue
		statusIconOpacity = 1.0
	} else if updated && errText == "" {
		statusIconOpacity = 1.0
	}
	statusView := ui.HStack(
		ui.ImageSystem(statusIcon).
			Font(ui.FontCaption).
			ForegroundStyle(statusIconColor).
			Opacity(statusIconOpacity),
		ui.Text(statusText).Font(ui.FontCaption).ForegroundStyleNamed("secondary").LineLimit(1),
	).Spacing(5)

	liveDot := ui.ColorGray.Opacity(0.55)
	liveLabel := "Paused"
	liveBg := ui.ColorGray.Opacity(0.14)
	if isWatching {
		liveDot = ui.ColorGreen
		liveLabel = "Live"
		liveBg = ui.ColorGreen.Opacity(0.14)
	}
	liveToggle := ui.ButtonView(
		ui.HStack(
			ui.Circle().ForegroundStyle(liveDot).FrameSize(7, 7),
			ui.Text(liveLabel).Font(ui.FontCaption).FontWeight(ui.WeightMedium),
		).Spacing(5).
			PaddingEdges(ui.EdgeHorizontal, 8).
			PaddingEdges(ui.EdgeVertical, 3).
			BackgroundRoundedRect(liveBg, 10),
		func() {
			animateWindowState(ui.EaseInOutAnimation(0.15), func() {
				ui.ToggleState(w.watching)
			})
		},
	).ButtonStyle(ui.ButtonStylePlain).Help("Pause / resume live auto-reload")

	title := "swiftpreview"
	if sel >= 0 && sel < len(entries) {
		title = entries[sel].Name
	}

	annotateBg := ui.ColorGray.Opacity(0.14)
	annotateFg := ui.ColorGray
	if annotateOn {
		annotateBg = ui.ColorBlue.Opacity(0.24)
		annotateFg = ui.ColorBlue
	}
	annotateToggle := ui.ButtonView(
		ui.HStack(
			ui.ImageSystem("pencil.and.outline").Font(ui.FontCaption).ForegroundStyle(annotateFg),
			ui.Text("Annotate").Font(ui.FontCaption).FontWeight(ui.WeightMedium),
		).Spacing(5).
			PaddingEdges(ui.EdgeHorizontal, 8).
			PaddingEdges(ui.EdgeVertical, 3).
			BackgroundRoundedRect(annotateBg, 10),
		func() {
			animateWindowState(ui.EaseInOutAnimation(0.15), func() {
				ui.ToggleState(w.annotateMode)
			})
		},
	).ButtonStyle(ui.ButtonStylePlain).Help("Toggle click/drag annotation mode")

	toolbar := ui.HStack(
		ui.Text(title).Font(ui.FontHeadline).LineLimit(1),
		ui.Spacer(),
		statusView,
		ui.ButtonView(ui.ImageSystem("pin"), w.pin).ButtonStyle(ui.ButtonStyleBorderless).Help("Pin a reference render or clear it"),
		ui.ButtonView(ui.ImageSystem("sidebar.right"), func() { ui.ToggleState(w.inspector) }).ButtonStyle(ui.ButtonStyleBorderless).Help("Show viewport, controls and history"),
		liveToggle,
		annotateToggle,
		ui.ButtonView(ui.ImageSystem(schemeIcon), func() {
			nextDark := !w.darkMode.Peek()

			w.SetDark(nextDark)
		}).
			ButtonStyle(ui.ButtonStyleBorderless).
			Help("Toggle Light / Dark appearance"),
		ui.ButtonView(ui.ImageSystem("arrow.clockwise"), func() { w.Reload() }).
			ButtonStyle(ui.ButtonStyleBorderless).
			Help("Recompile & reload Swift files"),
		ui.ButtonView(ui.ImageSystem("camera"), w.exportPNG).
			ButtonStyle(ui.ButtonStyleBorderless).
			Help("Export PNG snapshot"),
	).Spacing(10).PaddingEdges(ui.EdgeHorizontal, 16).PaddingEdges(ui.EdgeVertical, 10)

	// Keep the last successful preview mounted while an edit fails. Use a
	// separate diagnostic pane so the preview's identity and @State survive.
	var stage ui.View
	hasPreview := sel >= 0 && sel < len(entries)
	diagnostic := ui.ScrollView(
		ui.Text(errText).
			Font(ui.FontSystemDesign(12, ui.WeightRegular, ui.FontDesignMonospaced)).
			ForegroundStyle(ui.ColorRed).
			Padding(12),
	)
	// A zero frame height is unconstrained. Keep a stable slot without a scroll view when there is no error.
	pane := ui.Empty()
	if errText != "" && hasPreview {
		pane = diagnostic.FrameHeight(96).Clipped()
	}
	switch {
	case errText != "" && !hasPreview:
		stage = diagnostic.FillSize()
	case hasPreview:
		stage = w.Canvas()
	default:
		stage = ui.VStack(
			ui.Spacer(),
			ui.Text("Pass .swift files or call show_preview over MCP.").
				ForegroundStyleNamed("secondary"),
			ui.Spacer(),
		).FillSize()
	}

	stageOpacity := 1.0
	stageScale := 1.0
	pillOpacity := 0.0
	if reloading {
		stageOpacity = 0.82
		stageScale = 0.992
		pillOpacity = 1.0
	}
	pillBg := ui.ColorBlack.Opacity(0.72)
	pillFg := ui.ColorWhite
	if !dark {
		pillBg = ui.ColorWhite.Opacity(0.92)
		pillFg = ui.ColorBlack
	}
	pill := ui.HStack(
		ui.ProgressView().ControlSize(ui.ControlSizeSmall),
		ui.Text("Compiling…").
			Font(ui.FontCaption).
			FontWeight(ui.WeightMedium).
			ForegroundStyle(pillFg),
	).Spacing(6).
		PaddingEdges(ui.EdgeHorizontal, 12).
		PaddingEdges(ui.EdgeVertical, 6).
		BackgroundRoundedRect(pillBg, 14).
		Shadow(ui.ColorBlack.Opacity(0.18), 8, 0, 2).
		Padding(12).
		Opacity(pillOpacity)

	annotationOverlay := annotation.Overlay(annotateOn, rect, func(r [4]float64) {
		w.selRect.Set(r)
	})
	annotationBar := annotation.Bar(
		annotateOn,
		dark,
		rect,
		w.annotateNote,
		w.submitAnnotation,
		w.clearAnnotationSelection,
	)

	stage = stage.
		Opacity(stageOpacity).
		ScaleEffect(stageScale).
		OverlayAligned(pill, ui.AlignTopTrailing).
		OverlayAligned(annotationOverlay, ui.AlignTopLeading).
		OverlayAligned(annotationBar, ui.AlignBottom)

	detail := ui.VStack(
		toolbar,
		ui.Divider(),
		ui.HStack(w.reference().Erased(), stage, w.controls().Erased()).Spacing(0),
		pane.Erased(),
	).Spacing(0).FillSize().BackgroundColor(detailBg)

	// HStack split keeps the preview in the same SwiftUI AttributeGraph across
	// Go state updates so @State stays intact during TX hot-patching.
	return ui.HStack(
		sidebar,
		ui.Divider(),
		detail,
	).Spacing(0).FillSize().BackgroundColor(detailBg).ColorScheme(scheme)
}

func formatDuration(d time.Duration) string {
	if d < time.Second {
		return fmt.Sprintf("%dms", d.Milliseconds())
	}
	return fmt.Sprintf("%.1fs", d.Seconds())
}

// Canvas builds only the interactive preview on the host UI thread.
func (w *Session) Canvas() ui.View {
	entries := w.bundle.Get().Entries()
	i := w.selected.Get()
	if i < 0 || i >= len(entries) {
		return ui.Text(w.status.Get())
	}
	scheme := ui.ColorSchemeLight
	if w.darkMode.Get() {
		scheme = ui.ColorSchemeDark
	}
	v := entries[i].View().ID(fmt.Sprintf("preview-%d-%d", w.swapSeq.Get(), i)).ColorScheme(scheme)
	width, height := w.width.Get(), w.height.Get()
	return ui.GeometryReader(func(geo ui.GeometryProxy) ui.Viewable {
		size := geo.Size()
		frame := ui.FrameOptions{Width: width, Height: height}
		if width == 0 {
			frame.MinWidth = max(1, size.Width-32)
		}
		if height == 0 {
			frame.MinHeight = max(1, size.Height-32)
		}
		return ui.ScrollView(v.Frame(frame).Padding(16)).Axes(ui.AxisHorizontal | ui.AxisVertical)
	}).FillSize()
}

func (w *Session) pin() {
	if path := w.baseline.Peek(); path != "" {
		w.baseline.Set("")
		os.Remove(path)
		return
	}
	path := filepath.Join(w.dir, "reference.png")
	if err := w.capture(path); err != nil {
		w.status.Set(err.Error())
		return
	}
	w.baseline.Set(path)
}

func (w *Session) reference() ui.View {
	path := w.baseline.Get()
	if path == "" {
		return ui.Empty()
	}
	return ui.VStack(ui.Text("Pinned render").Font(ui.FontHeadline), ui.ScrollView(ui.ImageFromFile(path)).Axes(ui.AxisHorizontal|ui.AxisVertical)).FillSize().Padding(8)
}

func (w *Session) controls() ui.View {
	if !w.inspector.Get() {
		return ui.Empty()
	}
	var rows []ui.Viewable
	add := func(v ...ui.Viewable) { rows = append(rows, v...) }
	add(ui.Text("Viewport").Font(ui.FontHeadline))
	for _, axis := range []struct {
		name  string
		value *ui.State[float64]
	}{{"Width", w.width}, {"Height", w.height}} {
		label := axis.name + " · Auto"
		if n := axis.value.Get(); n > 0 {
			label = fmt.Sprintf("%s · %.0f pt", axis.name, n)
		}
		add(ui.Text(label).Font(ui.FontCaption), ui.Slider(axis.name, axis.value.Binding(), 0, 1440))
	}
	add(ui.HStack(ui.Button("Fit", func() { w.width.Set(0); w.height.Set(0) }), ui.Button("Phone", func() { w.width.Set(390); w.height.Set(844) }), ui.Button("Reset", func() { w.swapSeq.Update(func(n int) int { return n + 1 }) })))
	add(w.knobControls()...)
	if w.opts.Inspector != nil {
		add(ui.Divider(), w.opts.Inspector())
	}
	add(ui.Divider(), ui.Text("Build history").Font(ui.FontHeadline))
	for _, row := range w.history.Get() {
		add(ui.Text(row).Font(ui.FontCaption).ForegroundStyleNamed("secondary"))
	}
	return ui.ScrollView(ui.VStack(rows...).Alignment(ui.HorizontalLeading).Spacing(9).Padding(12)).Axes(ui.AxisVertical).FrameWidth(210)
}
