//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

type externalSkill struct {
	Name        string
	Description string
	Frontmatter map[string]string
	Files       []string
	Dir         string
}

type xcodeSkillsCache struct {
	mu      sync.Mutex
	enabled bool
	dir     string
	loaded  bool
	skills  []externalSkill
}

var defaultXcodeSkills xcodeSkillsCache

// EnableXcodeSkills enables lazy discovery of exported Xcode 27.3 skills
// (via `xcrun mcpbridge run-agent skills export` into a temp cache) so they
// are surfaced alongside built-in skills in list_skills, get_skill, and
// SkillsTransport. If dir is non-empty, skills are loaded from that directory
// directly without invoking xcrun (useful for tests).
func EnableXcodeSkills(dir string) {
	defaultXcodeSkills.configure(true, dir)
}

func (c *xcodeSkillsCache) configure(enabled bool, dir string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.enabled = enabled
	c.dir = dir
	c.loaded = false
	c.skills = nil
}

func (c *xcodeSkillsCache) catalog() []externalSkill {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.enabled {
		return nil
	}
	if c.loaded {
		return c.skills
	}
	c.loaded = true

	dir := c.dir
	if dir == "" {
		tmp, err := os.MkdirTemp("", "swiftpreview-xcode-skills-*")
		if err != nil {
			return nil
		}
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		cmd := exec.CommandContext(ctx, "xcrun", "mcpbridge", "run-agent", "skills", "export", tmp)
		if err := cmd.Run(); err != nil {
			_ = os.RemoveAll(tmp)
			return nil
		}
		dir = tmp
		c.dir = tmp
	}

	c.skills = loadExternalSkillsDir(dir)
	return c.skills
}

func (c *xcodeSkillsCache) lookup(name string) (externalSkill, bool) {
	norm := strings.TrimSuffix(strings.TrimSpace(name), ".md")
	norm = strings.ReplaceAll(norm, "_", "-")
	for _, sk := range c.catalog() {
		if sk.Name == norm || strings.ReplaceAll(sk.Name, "_", "-") == norm {
			return sk, true
		}
	}
	return externalSkill{}, false
}

func (sk externalSkill) readFile(file string) ([]byte, error) {
	if !fs.ValidPath(file) {
		return nil, fmt.Errorf("invalid skill file path %q", file)
	}
	return os.ReadFile(filepath.Join(sk.Dir, filepath.FromSlash(file)))
}

func (sk externalSkill) readBody() (string, error) {
	data, err := sk.readFile("SKILL.md")
	if err != nil {
		return "", err
	}
	_, body, err := parseSkillFrontmatter(data)
	if err != nil {
		return strings.TrimSpace(string(data)), nil
	}
	return strings.TrimSpace(string(body)), nil
}

func (sk externalSkill) toEntry() (skillEntry, error) {
	e := skillEntry{
		URI:         skillURI(sk.Name, "SKILL.md"),
		Frontmatter: sk.Frontmatter,
	}
	for _, file := range sk.Files {
		data, err := sk.readFile(file)
		if err != nil {
			return skillEntry{}, err
		}
		sum := sha256.Sum256(data)
		e.Resources = append(e.Resources, skillFile{
			URI:    skillURI(sk.Name, file),
			Digest: "sha256:" + hex.EncodeToString(sum[:]),
			Size:   len(data),
		})
	}
	return e, nil
}

func loadExternalSkillsDir(root string) []externalSkill {
	entries, err := os.ReadDir(root)
	if err != nil {
		return nil
	}
	var out []externalSkill
	for _, ent := range entries {
		if !ent.IsDir() {
			continue
		}
		skillDir := filepath.Join(root, ent.Name())
		data, err := os.ReadFile(filepath.Join(skillDir, "SKILL.md"))
		if err != nil {
			continue
		}
		fm, _, err := parseSkillFrontmatter(data)
		if err != nil {
			fm = map[string]string{"name": ent.Name(), "description": "Xcode exported skill " + ent.Name()}
		}
		name := fm["name"]
		if name == "" {
			name = ent.Name()
			fm["name"] = name
		}
		desc := fm["description"]
		if desc == "" {
			desc = "Xcode exported skill " + name
			fm["description"] = desc
		}
		files := []string{"SKILL.md"}
		_ = filepath.WalkDir(skillDir, func(p string, d fs.DirEntry, wErr error) error {
			if wErr != nil || d.IsDir() {
				return nil
			}
			rel, rErr := filepath.Rel(skillDir, p)
			if rErr != nil {
				return nil
			}
			rel = filepath.ToSlash(rel)
			if rel != "SKILL.md" {
				files = append(files, rel)
			}
			return nil
		})
		sort.Strings(files[1:])
		out = append(out, externalSkill{
			Name:        name,
			Description: desc,
			Frontmatter: fm,
			Files:       files,
			Dir:         skillDir,
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

func parseSkillFrontmatter(data []byte) (map[string]string, []byte, error) {
	rest, ok := bytes.CutPrefix(data, []byte("---\n"))
	if !ok {
		return nil, nil, fmt.Errorf("missing frontmatter")
	}
	head, body, ok := bytes.Cut(rest, []byte("\n---\n"))
	if !ok {
		return nil, nil, fmt.Errorf("unterminated frontmatter")
	}
	fm := make(map[string]string)
	for _, line := range strings.Split(string(head), "\n") {
		if strings.TrimSpace(line) == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, val, ok := strings.Cut(line, ":")
		if !ok || key == "" || strings.ContainsAny(key, " \t") {
			continue
		}
		val = strings.TrimSpace(val)
		if len(val) >= 2 && val[0] == '"' && val[len(val)-1] == '"' {
			if u, err := strconv.Unquote(val); err == nil {
				val = u
			}
		} else if len(val) >= 2 && val[0] == '\'' && val[len(val)-1] == '\'' {
			val = strings.ReplaceAll(val[1:len(val)-1], "''", "'")
		}
		fm[key] = val
	}
	return fm, body, nil
}
