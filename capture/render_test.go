//go:build unix

package capture

import (
	"context"
	"errors"
	"fmt"
	"image"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func fake(t *testing.T, script string) string {
	p := filepath.Join(t.TempDir(), "swiftpreview")
	if err := os.WriteFile(p, []byte("#!/bin/sh\n"+script), 0700); err != nil {
		t.Fatal(err)
	}
	return p
}
func TestCancellation(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 150*time.Millisecond)
	defer cancel()
	start := time.Now()
	r, err := Render(ctx, "A.swift", Options{Binary: fake(t, "sleep 10 & wait")})
	if !errors.Is(err, context.DeadlineExceeded) || r.Failure != "timeout" || time.Since(start) > 3*time.Second {
		t.Fatal(err, r)
	}
	if r, err := Render(t.Context(), "A.swift", Options{Binary: filepath.Join(t.TempDir(), "missing")}); err == nil || r.Failure != "tool" {
		t.Fatal(r, err)
	}
}
func TestPartial(t *testing.T) {
	path := filepath.Join(t.TempDir(), "a.png")
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := png.Encode(f, image.NewRGBA(image.Rect(0, 0, 8, 8))); err != nil {
		t.Fatal(err)
	}
	f.Close()
	bin := fake(t, fmt.Sprintf(`echo '{"protocol":1,"previews":[{"name":"A","png_path":"%s"},{"name":"B","error":"worker crashed"}]}'
 exit 1`, path))
	r, err := Render(t.Context(), "A.swift", Options{Binary: bin, Names: []string{"A", "B"}})
	if err == nil || len(r.Previews) != 2 || len(r.Previews[0].PNG) == 0 || r.Previews[1].Failure != "crash" {
		t.Fatal(r, err)
	}
}
func TestRecipe(t *testing.T) {
	dir := t.TempDir()
	for p, v := range map[string]string{"A.swift": "// swiftpreview:dep B.swift", "B.swift": "unchanged"} {
		if err := os.WriteFile(filepath.Join(dir, p), []byte(v), 0600); err != nil {
			t.Fatal(err)
		}
	}
	r, err := NewRecipe(dir, "A.swift", Options{})
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "record.json")
	if err := r.WriteRecord(t.Context(), path, Result{Stderr: "SECRET", Previews: []Preview{{PNGPath: filepath.Join(dir, "out.png")}}}); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(path)
	if err != nil || strings.Contains(string(b), dir) || strings.Contains(string(b), "SECRET") {
		t.Fatal(err, string(b))
	}
	if err := os.WriteFile(filepath.Join(dir, "B.swift"), []byte("changed"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = r.Replay(t.Context(), dir, "", ""); err == nil || !strings.Contains(err.Error(), "input changed") {
		t.Fatal(err)
	}
}
