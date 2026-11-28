// Package skills embeds built-in SwiftUI preview and charting guidance for
// exposure over MCP prompts, resources, and tools.
package skills

import (
	"embed"
	"fmt"
	"sort"
	"strings"
)

//go:embed *.md
var fs embed.FS

// Skill describes one embedded markdown skill document.
type Skill struct {
	Name        string `json:"name"`
	File        string `json:"file"`
	Description string `json:"description"`
	Content     string `json:"content,omitempty"`
}

// Catalog returns metadata for all embedded skills in deterministic order.
func Catalog() []Skill {
	entries, err := fs.ReadDir(".")
	if err != nil {
		return nil
	}
	var out []Skill
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".md") {
			continue
		}
		name := strings.TrimSuffix(e.Name(), ".md")
		out = append(out, Skill{
			Name:        name,
			File:        e.Name(),
			Description: firstHeadingOrLine(e.Name()),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

// Read returns the trimmed markdown content of the named skill (with or
// without the ".md" suffix).
func Read(name string) (string, error) {
	file := strings.TrimSpace(name)
	if !strings.HasSuffix(file, ".md") {
		file += ".md"
	}
	data, err := fs.ReadFile(file)
	if err != nil {
		return "", fmt.Errorf("skills: %q not found: %w", name, err)
	}
	return strings.TrimSpace(string(data)), nil
}

func firstHeadingOrLine(file string) string {
	data, err := fs.ReadFile(file)
	if err != nil {
		return ""
	}
	for _, line := range strings.Split(string(data), "\n") {
		s := strings.TrimSpace(strings.TrimLeft(line, "#"))
		if s != "" {
			return s
		}
	}
	return file
}
