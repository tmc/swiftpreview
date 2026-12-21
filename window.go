//go:build darwin && arm64

package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/tmc/swiftpreview/internal/annotation"

	"github.com/ebitengine/purego/objc"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

// applyAppAppearance sets NSApplication.sharedApplication.appearance so the
// native macOS window titlebar, backing surface, and scrollbars match the
// requested dark/light scheme (preventing white-on-white chrome when toggling
// dark mode on a light-mode system).
func applyAppAppearance(dark bool) {
	name := "NSAppearanceNameAqua"
	if dark {
		name = "NSAppearanceNameDarkAqua"
	}
	set := func() {
		nsStr := objc.ID(objc.GetClass("NSString")).Send(objc.RegisterName("stringWithUTF8String:"), name)
		app := objc.ID(objc.GetClass("NSApplication")).Send(objc.RegisterName("sharedApplication"))
		if app == 0 {
			return
		}
		appearance := objc.ID(objc.GetClass("NSAppearance")).Send(objc.RegisterName("appearanceNamed:"), nsStr)
		if appearance != 0 {
			app.Send(objc.RegisterName("setAppearance:"), appearance)
		}
	}
	if err := ui.RunOnMain(set); err != nil {
		set()
	}
}

type HumanAnnotation = annotation.Annotation

type liveWindow struct {
	files         []string
	depFiles      []string
	metalFiles    []string
	cacheDir      string
	jobs          int
	mu            sync.Mutex
	baseBundle    *preview.Bundle
	reloadSeq     atomic.Int64
	swapSeq       atomic.Int64
	reloading     atomic.Bool
	pendingReload atomic.Bool

	// statusMu guards a lock-free-from-main-thread snapshot for ctlStatus().
	statusMu     sync.RWMutex
	snapSelected int
	snapDark     bool
	snapFiles    []string
	snapPreviews []ctlPreviewInfo

	bundle       *ui.State[*preview.Bundle]
	selected     *ui.State[int]
	darkMode     *ui.State[bool]
	watching     *ui.State[bool]
	isReloading  *ui.State[bool]
	justUpdated  *ui.State[bool]
	status       *ui.State[string]
	loadError    *ui.State[string]
	annotations  *annotation.Store
	annotateMode *ui.State[bool]
	selRect      *ui.State[[4]float64]
	annotateNote *ui.State[string]
}

func newLiveWindow(files []string, cacheDir string, dark, watch bool) *liveWindow {
	initialStatus := "Waiting for MCP show_preview…"
	if len(files) > 0 {
		initialStatus = "Compiling…"
	}
	return &liveWindow{
		files:        files,
		cacheDir:     cacheDir,
		snapDark:     dark,
		snapFiles:    append([]string(nil), files...),
		bundle:       ui.NewState[*preview.Bundle](nil),
		selected:     ui.NewState(0),
		darkMode:     ui.NewState(dark),
		watching:     ui.NewState(watch),
		isReloading:  ui.NewState(false),
		justUpdated:  ui.NewState(false),
		status:       ui.NewState(initialStatus),
		loadError:    ui.NewState(""),
		annotations:  annotation.New(annotation.DefaultPath()),
		annotateMode: ui.NewState(false),
		selRect:      ui.NewState([4]float64{}),
		annotateNote: ui.NewState(""),
	}
}

func (w *liveWindow) syncBundleSnapshot(b *preview.Bundle) {
	var infos []ctlPreviewInfo
	if b != nil {
		entries := b.Entries()
		infos = make([]ctlPreviewInfo, 0, len(entries))
		for i, e := range entries {
			infos = append(infos, ctlPreviewInfo{
				Index:    i,
				Name:     e.Name,
				Location: e.Location(),
			})
		}
	}
	w.statusMu.Lock()
	w.snapPreviews = infos
	if len(infos) > 0 && (w.snapSelected < 0 || w.snapSelected >= len(infos)) {
		w.snapSelected = 0
	}
	w.statusMu.Unlock()
}

func (w *liveWindow) setSelectedSnapshot(idx int) {
	w.statusMu.Lock()
	w.snapSelected = idx
	w.statusMu.Unlock()
}

func (w *liveWindow) setDarkSnapshot(dark bool) {
	w.statusMu.Lock()
	w.snapDark = dark
	w.statusMu.Unlock()
}

func animateWindowState(anim ui.Animation, update func()) {
	if err := ui.WithAnimation(anim, update); err != nil {
		update()
	}
}

// ShowBundle displays b in the live window, hot-patching in place when b is
// compatible with the currently loaded bundle so @State stays intact.
func (w *liveWindow) ShowBundle(b *preview.Bundle, index int, dark bool) (bool, error) {
	if b == nil {
		return false, fmt.Errorf("nil preview bundle")
	}
	w.mu.Lock()
	hotPatched := false
	if w.baseBundle != nil && w.baseBundle.CanHotPatch(b) {
		if n, err := w.baseBundle.ApplyHotPatch(b); err == nil && n > 0 {
			hotPatched = true
		}
	}
	if !hotPatched {
		w.baseBundle = b
	}
	w.mu.Unlock()

	entries := b.Entries()
	if index < 0 || index >= len(entries) {
		index = 0
	}
	w.syncBundleSnapshot(b)
	w.setSelectedSnapshot(index)
	w.setDarkSnapshot(dark)
	seq := w.reloadSeq.Add(1)

	animateWindowState(ui.EaseInOutAnimation(0.18), func() {
		if !hotPatched {
			w.swapSeq.Add(1)
			w.bundle.Set(b)
		}
		w.selected.Set(index)
		w.darkMode.Set(dark)
		w.loadError.Set("")
		w.isReloading.Set(false)
		w.justUpdated.Set(seq > 1)
		if hotPatched {
			w.status.Set("Hot reload · state kept")
		} else {
			w.status.Set(fmt.Sprintf("%d previews", len(entries)))
		}
	})
	applyAppAppearance(dark)
	if hotPatched {
		_ = preview.InvalidateAllGraphs()
	}
	return hotPatched, nil
}

func (w *liveWindow) reloadAsync() {
	if len(w.files) == 0 {
		return
	}
	w.pendingReload.Store(true)
	if !w.reloading.CompareAndSwap(false, true) {
		return
	}
	go func() {
		for {
			w.pendingReload.Store(false)
			_ = w.reload()
			if w.pendingReload.Load() {
				continue
			}
			w.reloading.Store(false)
			if !w.pendingReload.Load() || !w.reloading.CompareAndSwap(false, true) {
				return
			}
		}
	}()
}

func (w *liveWindow) reload() error {
	if len(w.files) == 0 {
		return nil
	}
	start := time.Now()
	seq := w.reloadSeq.Add(1)
	animateWindowState(ui.EaseInOutAnimation(0.18), func() {
		w.isReloading.Set(true)
		w.justUpdated.Set(false)
		w.status.Set("Compiling…")
	})

	w.mu.Lock()
	modName := ""
	if w.baseBundle != nil {
		modName = w.baseBundle.ModuleName
	}
	w.mu.Unlock()

	b, err := preview.CompileAndLoadWithOptions(preview.CompileOptions{
		CacheDir:   w.cacheDir,
		ModuleName: modName,
		Salt:       fmt.Sprintf("w%d", seq),
		DepFiles:   w.depFiles,
		MetalFiles: w.metalFiles,
		Jobs:       w.jobs,
	}, w.files...)
	if err != nil {
		animateWindowState(ui.EaseInOutAnimation(0.18), func() {
			w.isReloading.Set(false)
			w.justUpdated.Set(false)
			w.loadError.Set(err.Error())
			w.status.Set("Build failed")
		})
		return err
	}

	elapsed := time.Since(start)
	w.mu.Lock()
	hotPatched := false
	if w.baseBundle != nil && w.baseBundle.CanHotPatch(b) {
		if n, patchErr := w.baseBundle.ApplyHotPatch(b); patchErr == nil && n > 0 {
			hotPatched = true
		}
	}
	if !hotPatched {
		w.baseBundle = b
	}
	w.mu.Unlock()

	entries := b.Entries()
	if !hotPatched {
		w.syncBundleSnapshot(b)
	}
	showUpdated := seq > 1
	animateWindowState(ui.EaseInOutAnimation(0.18), func() {
		if !hotPatched {
			w.swapSeq.Add(1)
			w.bundle.Set(b)
			if sel := w.selected.Peek(); sel >= len(entries) {
				w.selected.Set(0)
			}
		}
		w.loadError.Set("")
		w.isReloading.Set(false)
		w.justUpdated.Set(showUpdated)
		if hotPatched {
			w.status.Set(fmt.Sprintf("Hot reload · %s · state kept", formatDuration(elapsed)))
		} else {
			w.status.Set(fmt.Sprintf("%d previews · %s", len(entries), formatDuration(elapsed)))
		}
	})
	if hotPatched {
		_ = preview.InvalidateAllGraphs()
	}
	return nil
}

func (w *liveWindow) exportPNG() {
	b := w.bundle.Peek()
	if b == nil {
		return
	}
	entries := b.Entries()
	sel := w.selected.Peek()
	if sel < 0 || sel >= len(entries) {
		return
	}
	outPath := filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-%d.png", time.Now().Unix()))
	dark := w.darkMode.Peek()
	scheme := ui.ColorSchemeLight
	if dark {
		scheme = ui.ColorSchemeDark
	}
	if _, err := ui.RenderHostingPNG(outPath, entries[sel].View().ColorScheme(scheme), ui.RenderOptions{
		Fit:  true,
		Dark: dark,
	}); err != nil {
		w.status.Set(fmt.Sprintf("Export failed: %v", err))
		return
	}
	w.status.Set("Saved " + filepath.Base(outPath))
}

func (w *liveWindow) submitAnnotation() {
	note := strings.TrimSpace(w.annotateNote.Peek())
	rect := w.selRect.Peek()
	if note == "" && rect[2] <= 0 && rect[3] <= 0 {
		w.status.Set("Select a region or enter a note")
		return
	}

	ann := HumanAnnotation{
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
			dark := w.darkMode.Peek()
			scheme := ui.ColorSchemeLight
			if dark {
				scheme = ui.ColorSchemeDark
			}
			ts := time.Now().UnixNano()
			snapPath := filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-ann-src-%d.png", ts))
			cropPath := filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-ann-crop-%d.png", ts))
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

	if _, err := w.annotations.Add(ann); err != nil {
		if ann.CropPNGPath != "" {
			_ = os.Remove(ann.CropPNGPath)
		}
		w.status.Set(fmt.Sprintf("Annotation failed: %v", err))
		return
	}
	w.annotateNote.Set("")
	w.justUpdated.Set(true)
	w.status.Set("Annotation sent to agent")
}

func (w *liveWindow) clearAnnotationSelection() {
	w.selRect.Set([4]float64{})
	w.annotateNote.Set("")
}

func (w *liveWindow) ctlAnnotations() ctlResponse {
	resp := w.ctlStatus()
	resp.Annotations = w.annotations.List()
	return resp
}

func (w *liveWindow) ctlAnnotate(ann HumanAnnotation) (ctlResponse, error) {
	if ann.PreviewName == "" {
		if b := w.bundle.Peek(); b != nil {
			entries := b.Entries()
			sel := w.selected.Peek()
			if sel >= 0 && sel < len(entries) {
				ann.PreviewName = entries[sel].Name
			}
		}
		if ann.PreviewName == "" {
			ann.PreviewName = "swiftpreview"
		}
	}
	if ann.File == "" && len(w.files) > 0 {
		ann.File = w.files[0]
	}
	if _, err := w.annotations.Add(ann); err != nil {
		return ctlResponse{}, err
	}
	w.justUpdated.Set(true)
	w.status.Set("Annotation sent to agent")
	return w.ctlAnnotations(), nil
}

func (w *liveWindow) ctlClearAnnotations() (ctlResponse, error) {
	if err := w.annotations.Clear(); err != nil {
		return ctlResponse{}, err
	}
	return w.ctlAnnotations(), nil
}

func (w *liveWindow) ctlStatus() ctlResponse {
	w.statusMu.RLock()
	sel := w.snapSelected
	dark := w.snapDark
	files := append([]string(nil), w.snapFiles...)
	previews := make([]ctlPreviewInfo, len(w.snapPreviews))
	copy(previews, w.snapPreviews)
	w.statusMu.RUnlock()

	resp := ctlResponse{
		PID:           os.Getpid(),
		SelectedIndex: sel,
		DarkMode:      dark,
		Files:         files,
		Previews:      previews,
	}
	if sel >= 0 && sel < len(previews) {
		resp.SelectedName = previews[sel].Name
	}
	return resp
}

func (w *liveWindow) ctlSelect(arg string) (ctlResponse, error) {
	b := w.bundle.Peek()
	if b == nil || len(b.Entries()) == 0 {
		return ctlResponse{}, fmt.Errorf("no previews loaded")
	}
	entries := b.Entries()
	arg = strings.TrimSpace(arg)
	if arg == "" {
		return ctlResponse{}, fmt.Errorf("select requires an index or preview name")
	}

	idx := -1
	if parsed, err := strconv.Atoi(arg); err == nil {
		if parsed < 0 || parsed >= len(entries) {
			return ctlResponse{}, fmt.Errorf("index %d out of range (0..%d)", parsed, len(entries)-1)
		}
		idx = parsed
	} else {
		idx = findPreviewByName(entries, arg)
		if idx < 0 {
			return ctlResponse{}, fmt.Errorf("preview %q not found", arg)
		}
	}

	w.setSelectedSnapshot(idx)
	animateWindowState(ui.EaseInOutAnimation(0.15), func() {
		w.selected.Set(idx)
	})
	resp := w.ctlStatus()
	resp.SelectedIndex = idx
	resp.SelectedName = entries[idx].Name
	return resp, nil
}

func (w *liveWindow) ctlScheme(arg string) (ctlResponse, error) {
	var dark bool
	switch strings.ToLower(strings.TrimSpace(arg)) {
	case "dark":
		dark = true
	case "light":
		dark = false
	default:
		return ctlResponse{}, fmt.Errorf("invalid scheme %q (must be dark or light)", arg)
	}
	w.setDarkSnapshot(dark)
	animateWindowState(ui.EaseInOutAnimation(0.15), func() {
		w.darkMode.Set(dark)
	})
	applyAppAppearance(dark)
	resp := w.ctlStatus()
	resp.DarkMode = dark
	return resp, nil
}

func (w *liveWindow) ctlReload() (ctlResponse, error) {
	if len(w.files) == 0 {
		return ctlResponse{}, fmt.Errorf("no files configured for reload")
	}
	w.reloadAsync()
	return w.ctlStatus(), nil
}

func (w *liveWindow) ctlScreenshot(outPath string) (ctlResponse, error) {
	outPath = strings.TrimSpace(outPath)
	if outPath == "" {
		return ctlResponse{}, fmt.Errorf("screenshot requires an output PNG path")
	}
	b := w.bundle.Peek()
	if b == nil || len(b.Entries()) == 0 {
		return ctlResponse{}, fmt.Errorf("no previews loaded")
	}
	entries := b.Entries()
	sel := w.selected.Peek()
	if sel < 0 || sel >= len(entries) {
		sel = 0
	}
	if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
		return ctlResponse{}, fmt.Errorf("create output dir: %w", err)
	}
	dark := w.darkMode.Peek()
	scheme := ui.ColorSchemeLight
	if dark {
		scheme = ui.ColorSchemeDark
	}
	var renderErr error
	if err := ui.RunOnMain(func() {
		_, renderErr = ui.RenderHostingPNG(outPath, entries[sel].View().ColorScheme(scheme), ui.RenderOptions{
			Fit:  true,
			Dark: dark,
		})
	}); err != nil {
		return ctlResponse{}, fmt.Errorf("dispatch screenshot: %w", err)
	}
	if renderErr != nil {
		return ctlResponse{}, renderErr
	}
	resp := w.ctlStatus()
	resp.PNGPath = outPath
	return resp, nil
}

func findPreviewByName(entries []*preview.Entry, query string) int {
	for i, e := range entries {
		if e.Name == query {
			return i
		}
	}
	for i, e := range entries {
		if strings.EqualFold(e.Name, query) {
			return i
		}
	}
	q := strings.ToLower(query)
	for i, e := range entries {
		if strings.Contains(strings.ToLower(e.Name), q) {
			return i
		}
	}
	return -1
}

func (w *liveWindow) view() ui.View {
	b := w.bundle.Get()
	sel := w.selected.Get()
	dark := w.darkMode.Get()
	w.setSelectedSnapshot(sel)
	w.setDarkSnapshot(dark)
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
				w.setSelectedSnapshot(idx)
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
		ui.Text(title).Font(ui.FontHeadline),
		ui.Spacer(),
		statusView,
		liveToggle,
		annotateToggle,
		ui.ButtonView(ui.ImageSystem(schemeIcon), func() {
			nextDark := !w.darkMode.Peek()
			w.setDarkSnapshot(nextDark)
			w.darkMode.Set(nextDark)
			applyAppAppearance(nextDark)
		}).
			ButtonStyle(ui.ButtonStyleBorderless).
			Help("Toggle Light / Dark appearance"),
		ui.ButtonView(ui.ImageSystem("arrow.clockwise"), w.reloadAsync).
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
	var diagnosticHeight float64
	if errText != "" && hasPreview {
		diagnosticHeight = 96
	}
	switch {
	case errText != "" && !hasPreview:
		stage = diagnostic.FillSize()
	case hasPreview:
		preview := entries[sel].View().ID(fmt.Sprintf("preview-%d-%d", w.swapSeq.Load(), sel))
		// A scroll view proposes no size along its axes, which would shrink
		// flexible previews (maxWidth/maxHeight .infinity) to their ideal
		// size. Give the content at least the visible stage size so they
		// fill it, while larger fixed-size previews still scroll.
		stage = ui.GeometryReader(func(geo ui.GeometryProxy) ui.Viewable {
			size := geo.Size()
			return ui.ScrollView(
				preview.Padding(16).Frame(ui.FrameOptions{
					MinWidth:  size.Width,
					MinHeight: size.Height,
				}),
			).Axes(ui.AxisHorizontal | ui.AxisVertical)
		}).FillSize()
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
		stage,
		diagnostic.FrameHeight(diagnosticHeight).Clipped(),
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

type fileStamp struct {
	modTime time.Time
	size    int64
	exists  bool
}

func statStamp(path string) (fileStamp, bool) {
	st, err := os.Stat(path)
	if err != nil {
		return fileStamp{}, false
	}
	return fileStamp{modTime: st.ModTime(), size: st.Size(), exists: true}, true
}

func watchPreviewFiles(paths []string, shouldReload func() bool, onChange func()) {
	watchPreviewFilesUntil(nil, paths, shouldReload, onChange)
}

func watchPreviewFilesUntil(stop <-chan struct{}, paths []string, shouldReload func() bool, onChange func()) {
	stamps := make(map[string]fileStamp, len(paths))
	for _, p := range paths {
		if st, ok := statStamp(p); ok {
			stamps[p] = st
		}
	}
	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-stop:
			return
		case <-ticker.C:
			changed := false
			for _, p := range paths {
				cur, ok := statStamp(p)
				if !ok {
					continue
				}
				prev := stamps[p]
				if !prev.exists || !cur.modTime.Equal(prev.modTime) || cur.size != prev.size {
					stamps[p] = cur
					changed = true
				}
			}
			if changed && (shouldReload == nil || shouldReload()) {
				onChange()
			}
		}
	}
}
