// Package previewdeps resolves swiftpreview:dep comments for the CLI and MCP.
package previewdeps

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Files returns explicit and transitive Swift dependencies in discovery order.
// Virtual sources use absolute filenames and take precedence over disk.
func Files(targets, explicit []string, virtual map[string]string) ([]string, error) {
	var paths []string
	seen := make(map[string]bool)
	add := func(path string) error {
		abs, err := filepath.Abs(path)
		if err != nil {
			return err
		}
		if !seen[abs] {
			seen[abs] = true
			paths = append(paths, abs)
		}
		return nil
	}
	for _, f := range targets {
		if err := add(f); err != nil {
			return nil, err
		}
	}
	n := len(paths)
	for _, f := range explicit {
		if err := add(f); err != nil {
			return nil, err
		}
	}
	for i := 0; i < len(paths); i++ {
		path := paths[i]
		src, ok := virtual[path]
		if !ok {
			data, err := os.ReadFile(path)
			if os.IsNotExist(err) {
				continue // Report missing sources with the other compiler errors.
			}
			if err != nil {
				return nil, fmt.Errorf("read preview directives: %w", err)
			}
			src = string(data)
		}
		for line := range strings.Lines(src) {
			comment, ok := strings.CutPrefix(strings.TrimSpace(line), "//")
			if !ok {
				continue
			}
			body, ok := strings.CutPrefix(strings.TrimSpace(comment), "swiftpreview:")
			if !ok {
				continue
			}
			fields := strings.Fields(body)
			if len(fields) < 2 || !strings.EqualFold(fields[0], "dep") {
				continue
			}
			for _, dep := range fields[1:] {
				if !filepath.IsAbs(dep) {
					dep = filepath.Join(filepath.Dir(path), dep)
				}
				if err := add(dep); err != nil {
					return nil, err
				}
			}
		}
	}
	return paths[n:], nil
}
