// Package skills embeds built-in SwiftUI preview and charting guidance.
//
// The skills use the Agent Skills layout: each skill is a directory whose
// SKILL.md begins with YAML frontmatter naming the skill and describing
// when to use it. The frontmatter parser accepts only flat "key: value"
// lines with optionally quoted scalar values.
package skills

import (
	"bytes"
	"embed"
	"fmt"
	"io/fs"
	"sort"
	"strconv"
	"strings"
	"sync"
)

//go:embed */*.md
var files embed.FS

// Skill describes one embedded skill.
type Skill struct {
	Name        string            `json:"name"`
	Description string            `json:"description"`
	Frontmatter map[string]string `json:"frontmatter"`
	// Files lists the skill's files relative to its directory,
	// with SKILL.md first.
	Files []string `json:"files"`
}

var loadOnce = sync.OnceValues(load)

// Catalog returns all embedded skills sorted by name.
func Catalog() []Skill {
	cat, _ := loadOnce()
	return cat
}

// Lookup returns the skill with the given name. It accepts a trailing
// ".md" and underscores in place of hyphens, as in MCP prompt names.
func Lookup(name string) (Skill, bool) {
	name = strings.TrimSuffix(strings.TrimSpace(name), ".md")
	name = strings.ReplaceAll(name, "_", "-")
	for _, sk := range Catalog() {
		if sk.Name == name {
			return sk, true
		}
	}
	return Skill{}, false
}

// Read returns the markdown body of the named skill's SKILL.md, without
// its frontmatter and with surrounding space trimmed.
func Read(name string) (string, error) {
	data, err := ReadFile(name, "SKILL.md")
	if err != nil {
		return "", err
	}
	_, body, err := parseFrontmatter(data)
	if err != nil {
		return "", fmt.Errorf("skills: %s: %w", name, err)
	}
	return strings.TrimSpace(string(body)), nil
}

// ReadFile returns the exact bytes of file within the named skill.
func ReadFile(name, file string) ([]byte, error) {
	p := name + "/" + file
	if name == "" || strings.Contains(name, "/") || !fs.ValidPath(p) {
		return nil, fmt.Errorf("skills: invalid path %q", p)
	}
	data, err := files.ReadFile(p)
	if err != nil {
		return nil, fmt.Errorf("skills: %w", err)
	}
	return data, nil
}

func load() ([]Skill, error) {
	dirs, err := files.ReadDir(".")
	if err != nil {
		return nil, err
	}
	var cat []Skill
	for _, d := range dirs {
		if !d.IsDir() {
			continue
		}
		sk, err := loadSkill(d.Name())
		if err != nil {
			return nil, err
		}
		cat = append(cat, sk)
	}
	sort.Slice(cat, func(i, j int) bool { return cat[i].Name < cat[j].Name })
	return cat, nil
}

func loadSkill(dir string) (Skill, error) {
	data, err := ReadFile(dir, "SKILL.md")
	if err != nil {
		return Skill{}, err
	}
	fm, _, err := parseFrontmatter(data)
	if err != nil {
		return Skill{}, fmt.Errorf("skills: %s: %w", dir, err)
	}
	if fm["name"] != dir {
		return Skill{}, fmt.Errorf("skills: %s: frontmatter name %q does not match directory", dir, fm["name"])
	}
	if fm["description"] == "" {
		return Skill{}, fmt.Errorf("skills: %s: missing description", dir)
	}
	list := []string{"SKILL.md"}
	err = fs.WalkDir(files, dir, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel := strings.TrimPrefix(p, dir+"/")
		if !d.IsDir() && rel != "SKILL.md" {
			list = append(list, rel)
		}
		return nil
	})
	if err != nil {
		return Skill{}, err
	}
	sort.Strings(list[1:])
	return Skill{
		Name:        dir,
		Description: fm["description"],
		Frontmatter: fm,
		Files:       list,
	}, nil
}

// parseFrontmatter splits data into its YAML frontmatter fields and the
// body that follows.
func parseFrontmatter(data []byte) (map[string]string, []byte, error) {
	rest, ok := bytes.CutPrefix(data, []byte("---\n"))
	if !ok {
		return nil, nil, fmt.Errorf("missing frontmatter")
	}
	head, body, ok := bytes.Cut(rest, []byte("\n---\n"))
	if !ok {
		return nil, nil, fmt.Errorf("unterminated frontmatter")
	}
	fm := make(map[string]string)
	for i, line := range strings.Split(string(head), "\n") {
		if strings.TrimSpace(line) == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, val, ok := strings.Cut(line, ":")
		if !ok || key == "" || strings.ContainsAny(key, " \t") {
			return nil, nil, fmt.Errorf("frontmatter line %d: want key: value", i+1)
		}
		val, err := unquote(strings.TrimSpace(val))
		if err != nil {
			return nil, nil, fmt.Errorf("frontmatter line %d: %w", i+1, err)
		}
		fm[key] = val
	}
	return fm, body, nil
}

func unquote(s string) (string, error) {
	switch {
	case len(s) >= 2 && s[0] == '"' && s[len(s)-1] == '"':
		return strconv.Unquote(s)
	case len(s) >= 2 && s[0] == '\'' && s[len(s)-1] == '\'':
		return strings.ReplaceAll(s[1:len(s)-1], "''", "'"), nil
	}
	return s, nil
}
