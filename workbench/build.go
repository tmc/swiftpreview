//go:build darwin && arm64

package workbench

import (
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/tmc/swiftpreview/internal/previewdeps"
	"github.com/tmc/swiftui/preview"
)

func (w *Session) inputs() ([]string, []string, error) {
	o := w.opts
	deps, metal := slices.Clone(o.Deps), slices.Clone(o.Metal)
	if o.Module != "" {
		extra, err := previewdeps.Module(o.Module, w.files)
		if err != nil {
			return deps, metal, err
		}
		deps = append(deps, extra...)
		err = filepath.WalkDir(o.Module, func(path string, d fs.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if d.IsDir() && path != o.Module && (strings.HasPrefix(d.Name(), ".") || d.Name() == "DerivedData" || d.Name() == "node_modules") {
				return filepath.SkipDir
			}
			if strings.HasSuffix(path, ".metal") {
				metal = append(metal, path)
			}
			return nil
		})
		if err != nil {
			return deps, metal, err
		}
	}
	all, err := previewdeps.Files(w.files, deps, nil)
	if err != nil {
		return deps, metal, err
	}
	more, err := previewdeps.Metals(append(slices.Clone(w.files), all...))
	return all, append(metal, more...), err
}

func (w *Session) build(rev uint64) (*preview.Bundle, error) {
	if w.opts.MaxLoads > 0 && w.loads >= w.opts.MaxLoads {
		return nil, fmt.Errorf("native load budget reached, restart host")
	}
	deps, metal, err := w.inputs()
	if err != nil {
		return nil, err
	}
	opts := preview.CompileOptions{
		CacheDir:   w.opts.CacheDir,
		Jobs:       w.opts.Jobs,
		ModuleName: w.module,
		Salt:       fmt.Sprint(rev),
		DepFiles:   deps,
		MetalFiles: metal,
	}
	files := w.files
	if w.opts.LiveData {
		path := filepath.Join(w.dir, "SwiftPreviewInputs.swift")
		opts.VirtualFiles = map[string]string{path: strings.ReplaceAll(adapter, "__INPUT__", filepath.Join(w.dir, "input.json"))}
		files = append(slices.Clone(files), path)
	}
	if err := w.ctx.Err(); err != nil {
		return nil, err
	}
	b, err := w.compile(opts, files...)
	if b != nil {
		w.loads++
	}
	return b, err
}

// Watch files by identity as well as mtime and size. A rename over an
// existing file can preserve both timestamps and length. Re-read source
// directives only after an input or the module membership changes.
func (w *Session) watch(ready chan struct{}) {
	paths := w.watchPaths()
	prev := stamps(paths)
	close(ready)
	t := time.NewTicker(120 * time.Millisecond)
	defer t.Stop()
	var paused bool
	for {
		select {
		case <-w.ctx.Done():
			return
		case <-t.C:
		}
		if !w.watching.Peek() {
			paused = true
			continue
		}
		if !paused && !changed(prev) {
			continue
		}
		paused = false
		paths = w.watchPaths()
		next := stamps(paths)
		if !sameInputs(prev, next) {
			w.Reload()
		}
		prev = next
	}
}

func (w *Session) watchPaths() []string {
	deps, metal, _ := w.inputs()
	paths := append(append(deps, metal...), w.files...)
	// Directory mtimes let us rescan only when a member may have changed.
	if w.opts.Module != "" {
		_ = filepath.WalkDir(w.opts.Module, func(path string, d fs.DirEntry, err error) error {
			if err != nil {
				return err
			}
			if d.IsDir() {
				if path != w.opts.Module && (strings.HasPrefix(d.Name(), ".") || d.Name() == "DerivedData" || d.Name() == "node_modules") {
					return filepath.SkipDir
				}
				paths = append(paths, path)
			}
			return nil
		})
	}
	return paths
}

func stamps(paths []string) map[string]os.FileInfo {
	m := make(map[string]os.FileInfo, len(paths))
	for _, path := range paths {
		m[path], _ = os.Stat(path)
	}
	return m
}

func sameStamp(a, b os.FileInfo) bool {
	if a == nil || b == nil {
		return a == b
	}
	return os.SameFile(a, b) && a.ModTime().Equal(b.ModTime()) && a.Size() == b.Size()
}

func changed(prev map[string]os.FileInfo) bool {
	for path, old := range prev {
		st, _ := os.Stat(path)
		if !sameStamp(old, st) {
			return true
		}
	}
	return false
}

func sameInputs(prev, next map[string]os.FileInfo) bool {
	for path, old := range prev {
		if old != nil && !old.IsDir() && !sameStamp(old, next[path]) {
			return false
		}
	}
	for path, st := range next {
		if st != nil && !st.IsDir() && prev[path] == nil {
			return false
		}
	}
	return true
}
