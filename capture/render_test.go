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
