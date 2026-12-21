//go:build darwin && arm64

package main

import (
	"context"
	"fmt"
	"os"
	"strings"

	"github.com/ebitengine/purego/objc"
	"github.com/tmc/swiftpreview/internal/annotation"
	"github.com/tmc/swiftpreview/workbench"
	ui "github.com/tmc/swiftui"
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

func animateWindowState(anim ui.Animation, update func()) {
	if err := ui.WithAnimation(anim, update); err != nil {
		update()
	}
}

type HumanAnnotation = workbench.Annotation
type liveWindow struct {
	*workbench.Session
	standalone bool
}

func openWindow(opts workbench.Options) (*liveWindow, error) {
	opts.OnScheme = applyAppAppearance
	opts.AnnotationsPath = annotation.DefaultPath()
	s, err := workbench.Open(context.Background(), opts)
	if err != nil {
		return nil, err
	}
	return &liveWindow{Session: s}, nil
}

func (w *liveWindow) ctlStatus() ctlResponse {
	return windowStatus(w.Status())
}

func windowStatus(st workbench.Status) ctlResponse {
	resp := ctlResponse{
		PID:            os.Getpid(),
		Files:          st.Files,
		SelectedIndex:  st.Selected,
		DarkMode:       st.Dark,
		Revision:       st.Revision,
		Requested:      st.Requested,
		FailedRevision: st.Failed,
		BuildError:     st.Error,
	}
	for i, e := range st.Entries {
		resp.Previews = append(resp.Previews, ctlPreviewInfo{Index: i, Name: e.Name, Location: e.Location})
		if i == st.Selected {
			resp.SelectedName = e.Name
		}
	}
	return resp
}

func (w *liveWindow) ctlSelect(arg string) (ctlResponse, error) {
	err := w.Select(arg)
	return w.ctlStatus(), err
}

func (w *liveWindow) ctlScheme(arg string) (ctlResponse, error) {
	switch strings.ToLower(strings.TrimSpace(arg)) {
	case "dark":
		w.SetDark(true)
	case "light":
		w.SetDark(false)
	default:
		return ctlResponse{}, fmt.Errorf("invalid scheme %q (must be dark or light)", arg)
	}
	return w.ctlStatus(), nil
}

func (w *liveWindow) ctlReload() (ctlResponse, error) {
	if w.Reload() == 0 {
		return ctlResponse{}, fmt.Errorf("no files configured for reload")
	}
	return w.ctlStatus(), nil
}

func (w *liveWindow) ctlScreenshot(path string) (ctlResponse, error) {
	if err := w.Capture(path); err != nil {
		return ctlResponse{}, err
	}
	resp := w.ctlStatus()
	resp.PNGPath = path
	return resp, nil
}

func (w *liveWindow) ctlAnnotations() ctlResponse {
	resp := w.ctlStatus()
	resp.Annotations = w.Annotations()
	return resp
}

func (w *liveWindow) ctlAnnotate(a HumanAnnotation) (ctlResponse, error) {
	err := w.Annotate(a)
	return w.ctlAnnotations(), err
}

func (w *liveWindow) ctlClearAnnotations() (ctlResponse, error) {
	err := w.ClearAnnotations()
	return w.ctlAnnotations(), err
}

func (w *liveWindow) closeWindow() error {
	var closed bool
	err := ui.RunOnMain(func() {
		app := objc.ID(objc.GetClass("NSApplication")).Send(objc.RegisterName("sharedApplication"))
		// mainWindow is nil when another application has focus.
		windows := app.Send(objc.RegisterName("windows"))
		title := objc.ID(objc.GetClass("NSString")).Send(objc.RegisterName("stringWithUTF8String:"), "swiftpreview")
		count := int(windows.Send(objc.RegisterName("count")))
		for i := 0; i < count; i++ {
			win := windows.Send(objc.RegisterName("objectAtIndex:"), i)
			if win.Send(objc.RegisterName("title")).Send(objc.RegisterName("isEqualToString:"), title) == 0 {
				continue
			}
			win.Send(objc.RegisterName("performClose:"), 0)
			closed = true
			return
		}
	})
	if err != nil {
		return err
	}
	if !closed {
		return fmt.Errorf("no main window")
	}
	return nil
}
