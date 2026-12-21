//go:build darwin && arm64

package workbench

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/tmc/swiftpreview/internal/annotation"
)

func TestFeedback(t *testing.T) {
	path := filepath.Join(t.TempDir(), "notes.json")
	var calls []Annotation
	s, err := Open(t.Context(), Options{
		Dark: true, AnnotationsPath: path,
		OnFeedback: func(a Annotation) {
			notes, err := annotation.Read(path)
			if err != nil || len(notes) != 1 || notes[0] != a {
				t.Errorf("snapshot at notification = %+v, %v, want [%+v]", notes, err, a)
			}
			calls = append(calls, a)
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	s.annotateNote.Set("  More space  ")
	s.selRect.Set([4]float64{1, 2, 3, 4})
	if err := os.Mkdir(path, 0700); err != nil {
		t.Fatal(err)
	}
	s.submitAnnotation()
	if len(calls) != 0 || len(s.Annotations()) != 0 || s.annotateNote.Peek() == "" {
		t.Fatal("failed save delivered or lost feedback")
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	s.submitAnnotation()
	if len(calls) != 1 {
		t.Fatalf("got %d callbacks", len(calls))
	}
	a := calls[0]
	if a.Note != "More space" || a.ID == "" || a.CreatedAt.IsZero() || a.Scheme != "dark" || a.Rect != s.selRect.Peek() {
		t.Fatalf("feedback = %+v", a)
	}
	if err := s.Annotate(Annotation{Note: "agent reply"}); err != nil {
		t.Fatal(err)
	}
	if err := s.ClearAnnotations(); err != nil {
		t.Fatal(err)
	}
	if len(calls) != 1 {
		t.Fatal("programmatic change triggered feedback")
	}
}
