//go:build darwin && arm64

package workbench

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/tmc/swiftpreview/internal/annotation"
	ui "github.com/tmc/swiftui"
)

// Annotate adds a note to the selection.
func (w *Session) Annotate(ann Annotation) error {
	// Only the UI can create a crop owned by the session.
	ann.CropPNGPath = ""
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
		return err
	}
	w.justUpdated.Set(true)
	w.status.Set("Annotation saved")
	return nil
}

// Select accepts an index or unambiguous preview name.
func (w *Session) Select(arg string) error {
	w.mu.Lock()
	defer w.mu.Unlock()
	entries := w.entries
	if len(entries) == 0 {
		return fmt.Errorf("no previews loaded")
	}
	arg = strings.TrimSpace(arg)
	if arg == "" {
		return fmt.Errorf("select requires an index or preview name")
	}

	idx := -1
	if parsed, err := strconv.Atoi(arg); err == nil {
		if parsed < 0 || parsed >= len(entries) {
			return fmt.Errorf("index %d out of range (0..%d)", parsed, len(entries)-1)
		}
		idx = parsed
	} else {
		for _, exact := range []bool{true, false} {
			var matches []string
			for i, e := range entries {
				if (exact && e.Name == arg) || (!exact && strings.Contains(strings.ToLower(e.Name), strings.ToLower(arg))) {
					matches = append(matches, fmt.Sprintf("%d %s (%s)", i, e.Name, e.Location))
					idx = i
				}
			}
			if len(matches) > 1 {
				return fmt.Errorf("ambiguous preview %q: %s", arg, strings.Join(matches, ", "))
			}
			if idx >= 0 {
				break
			}
		}
		if idx < 0 {
			return fmt.Errorf("preview %q not found", arg)
		}
	}

	w.selected.Set(idx)
	return nil
}

// Capture renders a fresh instance of the selection to a PNG file.
func (w *Session) Capture(outPath string) error {
	outPath = strings.TrimSpace(outPath)
	if outPath == "" {
		return fmt.Errorf("screenshot requires an output PNG path")
	}
	if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
		return fmt.Errorf("create output dir: %w", err)
	}
	var renderErr error
	if err := w.opts.Dispatch(func() { renderErr = w.capture(outPath) }); err != nil {
		return fmt.Errorf("dispatch screenshot: %w", err)
	}
	return renderErr
}

// capture runs on the main thread. Read the selection here, after dispatch.
func (w *Session) capture(outPath string) error {
	if err := w.ctx.Err(); err != nil {
		return err
	}
	entries := w.bundle.Peek().Entries()
	i := w.selected.Peek()
	if i < 0 || i >= len(entries) {
		return fmt.Errorf("no previews loaded")
	}
	dark := w.darkMode.Peek()
	scheme := ui.ColorSchemeLight
	if dark {
		scheme = ui.ColorSchemeDark
	}
	width, height := w.width.Peek(), w.height.Peek()
	_, err := ui.RenderHostingPNG(outPath, entries[i].View().ColorScheme(scheme), ui.RenderOptions{
		Fit: width == 0 && height == 0, Width: width, Height: height, Dark: dark, Scale: 1,
	})
	return err
}

// Annotation describes a selection in preview points and a human note.
type Annotation = annotation.Annotation

// Annotations returns notes in creation order.
func (w *Session) Annotations() []Annotation { return w.annotations.List() }

// ClearAnnotations removes the session's notes and generated crops.
func (w *Session) ClearAnnotations() error { return w.annotations.Clear() }

// SetDark changes only this session's color scheme unless OnScheme is set.
func (w *Session) SetDark(dark bool) { w.darkMode.Set(dark); w.appearance(dark) }

func (w *Session) appearance(dark bool) {
	if w.opts.OnScheme != nil {
		w.opts.OnScheme(dark)
	}
}
