package previewdeps

import (
	"bytes"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// Metals extracts `//swiftpreview:metal <path>` (or
// `// swiftpreview:metal <path>`) directives from the given Swift files,
// resolving relative paths against each declaring file's directory.
func Metals(files []string) ([]string, error) {
	visited := make(map[string]bool, len(files))
	added := make(map[string]bool)
	var metals []string

	for _, f := range files {
		abs, err := filepath.Abs(f)
		if err != nil {
			abs = f
		}
		if visited[abs] {
			continue
		}
		visited[abs] = true

		data, err := os.ReadFile(abs)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return nil, fmt.Errorf("parse metal directives %s: %w", f, err)
		}

		dir := filepath.Dir(abs)
		for raw := range bytes.Lines(data) {
			line := strings.TrimSpace(string(raw))
			if !strings.HasPrefix(line, "//") {
				continue
			}
			rest := strings.TrimSpace(strings.TrimPrefix(line, "//"))
			if !strings.HasPrefix(rest, "swiftpreview:") {
				continue
			}
			dirBody := strings.TrimSpace(strings.TrimPrefix(rest, "swiftpreview:"))
			key, val, ok := strings.Cut(dirBody, " ")
			if !ok || !strings.EqualFold(strings.TrimSpace(key), "metal") {
				continue
			}
			for _, tok := range strings.Fields(val) {
				metalPath := tok
				if !filepath.IsAbs(metalPath) {
					metalPath = filepath.Join(dir, metalPath)
				}
				metalAbs, err := filepath.Abs(metalPath)
				if err != nil {
					metalAbs = metalPath
				}
				if added[metalAbs] {
					continue
				}
				added[metalAbs] = true
				metals = append(metals, metalAbs)
			}
		}
	}
	return metals, nil
}

// Module collects all .swift files in moduleDir (excluding @main
// entry points, build/VCS directories, and targetFiles themselves) so the
// directory can be compiled as one Swift module while rendering targetFiles.
func Module(moduleDir string, targetFiles []string) ([]string, error) {
	absMod, err := filepath.Abs(moduleDir)
	if err != nil {
		return nil, fmt.Errorf("module dir %q: %w", moduleDir, err)
	}
	info, err := os.Stat(absMod)
	if err != nil {
		return nil, fmt.Errorf("module dir %q: %w", moduleDir, err)
	}
	if !info.IsDir() {
		return nil, fmt.Errorf("module dir %q is not a directory", moduleDir)
	}

	targetSet := make(map[string]bool, len(targetFiles))
	for _, f := range targetFiles {
		if abs, err := filepath.Abs(f); err == nil {
			targetSet[abs] = true
			if eval, err := filepath.EvalSymlinks(abs); err == nil {
				targetSet[eval] = true
			}
		}
	}

	var deps []string
	err = filepath.WalkDir(absMod, func(p string, d fs.DirEntry, wErr error) error {
		if wErr != nil {
			return wErr
		}
		if d.IsDir() {
			name := d.Name()
			if name == ".git" || name == ".build" || name == "DerivedData" || name == "node_modules" {
				return filepath.SkipDir
			}
			return nil
		}
		if !strings.HasSuffix(p, ".swift") {
			return nil
		}
		abs, err := filepath.Abs(p)
		if err != nil {
			return err
		}
		if targetSet[abs] {
			return nil
		}
		if eval, err := filepath.EvalSymlinks(abs); err == nil && targetSet[eval] {
			return nil
		}
		data, rErr := os.ReadFile(abs)
		if rErr == nil && HasMain(string(data)) {
			return nil
		}
		deps = append(deps, abs)
		return nil
	})
	if err != nil {
		return nil, fmt.Errorf("scan module dir %q: %w", moduleDir, err)
	}
	sort.Strings(deps)
	return deps, nil
}

func HasMain(src string) bool {
	for raw := range strings.Lines(src) {
		line := strings.TrimSpace(raw)
		if strings.HasPrefix(line, "//") {
			continue
		}
		if line == "@main" || strings.HasPrefix(line, "@main ") || strings.HasPrefix(line, "@main\t") {
			return true
		}
	}
	return false
}
