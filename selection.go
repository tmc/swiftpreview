//go:build darwin && arm64

package main

import (
	"bufio"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"

	"github.com/tmc/swiftui/preview"
)

// indexedEntry pairs a discovered preview entry with both its 0-based index
// within the filtered target-file list and its original index in the compiled
// bundle's Entries() slice.
type indexedEntry struct {
	Index       int
	BundleIndex int
	Entry       *preview.Entry
}

// filterEntriesForFiles filters compiled preview entries to only those declared
// in targetFiles unless includeDeps is true. Returned entries are re-indexed
// starting at 0 while preserving each entry's original BundleIndex.
func filterEntriesForFiles(entries []*preview.Entry, targetFiles []string, includeDeps bool) []indexedEntry {
	if includeDeps || len(targetFiles) == 0 {
		out := make([]indexedEntry, len(entries))
		for i, e := range entries {
			out[i] = indexedEntry{Index: i, BundleIndex: i, Entry: e}
		}
		return out
	}

	baseNames := make(map[string]bool, len(targetFiles))
	absPaths := make(map[string]bool, len(targetFiles))
	for _, f := range targetFiles {
		baseNames[filepath.Base(f)] = true
		if abs, err := filepath.Abs(f); err == nil {
			absPaths[abs] = true
			if eval, err := filepath.EvalSymlinks(abs); err == nil {
				absPaths[eval] = true
			}
		}
	}

	var out []indexedEntry
	for i, e := range entries {
		if entryMatchesTargets(e, baseNames, absPaths) {
			out = append(out, indexedEntry{
				Index:       len(out),
				BundleIndex: i,
				Entry:       e,
			})
		}
	}
	return out
}

func entryMatchesTargets(e *preview.Entry, baseNames, absPaths map[string]bool) bool {
	locFile, _, _ := strings.Cut(e.Location(), ":")
	if locFile == "" && e.FileID == "" {
		return true
	}
	if locFile != "" {
		if absPaths[locFile] || baseNames[filepath.Base(locFile)] {
			return true
		}
	}
	if e.FileID != "" {
		// Swift #fileID is typically "ModuleName/File.swift".
		if _, after, ok := strings.Cut(e.FileID, "/"); ok {
			if baseNames[filepath.Base(after)] {
				return true
			}
		} else if baseNames[filepath.Base(e.FileID)] {
			return true
		}
	}
	return false
}

// selectEntriesByNames resolves one or more -name queries against entries.
// Matching priority per query: exact, case-insensitive exact, slug match,
// then unique case-insensitive substring (or slug substring) match.
func selectEntriesByNames(entries []indexedEntry, queries []string) ([]indexedEntry, error) {
	if len(queries) == 0 {
		return entries, nil
	}
	seen := make(map[int]bool, len(queries))
	var selected []indexedEntry
	for _, raw := range queries {
		q := strings.TrimSpace(raw)
		if q == "" {
			continue
		}
		matched, err := matchEntryByName(entries, q)
		if err != nil {
			return nil, err
		}
		if !seen[matched.BundleIndex] {
			seen[matched.BundleIndex] = true
			selected = append(selected, matched)
		}
	}
	return selected, nil
}

func matchEntryByName(entries []indexedEntry, query string) (indexedEntry, error) {
	// 1. Exact match.
	for _, e := range entries {
		if e.Entry.Name == query {
			return e, nil
		}
	}
	// 2. Case-insensitive exact match.
	for _, e := range entries {
		if strings.EqualFold(e.Entry.Name, query) {
			return e, nil
		}
	}
	// 3. Slug match.
	qSlug := sanitizeName(query)
	var slugMatches []indexedEntry
	for _, e := range entries {
		if sanitizeName(e.Entry.Name) == qSlug {
			slugMatches = append(slugMatches, e)
		}
	}
	if len(slugMatches) == 1 {
		return slugMatches[0], nil
	}
	if len(slugMatches) > 1 {
		return indexedEntry{}, fmt.Errorf("preview %q is ambiguous; matches: %s", query, formatEntryNames(slugMatches))
	}

	// 4. Unique substring match (name or slug).
	qLower := strings.ToLower(query)
	var subMatches []indexedEntry
	for _, e := range entries {
		if strings.Contains(strings.ToLower(e.Entry.Name), qLower) ||
			(qSlug != "" && strings.Contains(sanitizeName(e.Entry.Name), qSlug)) {
			subMatches = append(subMatches, e)
		}
	}
	if len(subMatches) == 1 {
		return subMatches[0], nil
	}
	if len(subMatches) > 1 {
		return indexedEntry{}, fmt.Errorf("preview %q is ambiguous; matches: %s", query, formatEntryNames(subMatches))
	}
	if len(entries) == 0 {
		return indexedEntry{}, fmt.Errorf("preview %q not found (no previews in target files)", query)
	}
	return indexedEntry{}, fmt.Errorf("preview %q not found (available: %s)", query, formatEntryNames(entries))
}

func formatEntryNames(entries []indexedEntry) string {
	names := make([]string, len(entries))
	for i, e := range entries {
		names[i] = fmt.Sprintf("%q", e.Entry.Name)
	}
	return strings.Join(names, ", ")
}

// duplicatePreviewNames returns a sorted list of preview names that appear
// more than once in entries, along with their counts.
func duplicatePreviewNames(entries []indexedEntry) map[string]int {
	counts := make(map[string]int, len(entries))
	for _, e := range entries {
		counts[e.Entry.Name]++
	}
	dups := make(map[string]int)
	for name, n := range counts {
		if n > 1 {
			dups[name] = n
		}
	}
	return dups
}

// galleryTileID builds a stable gallery tile ID of the form
// <id>-<file-stem>-<name-slug> that does not change when previews are reordered.
func galleryTileID(id, file, previewName string) string {
	prefix := strings.TrimSpace(id)
	nameSlug := sanitizeName(previewName)
	fileStem := ""
	if file != "" {
		base := filepath.Base(file)
		stem := strings.TrimSuffix(base, filepath.Ext(base))
		fileStem = sanitizeName(stem)
	}
	if fileStem != "" {
		return fmt.Sprintf("%s-%s-%s", prefix, fileStem, nameSlug)
	}
	return fmt.Sprintf("%s-%s", prefix, nameSlug)
}

// parseDepDirectives extracts `//swiftpreview:dep <path>` (or
// `// swiftpreview:dep <path>`) directives from the given Swift files,
// resolving relative paths against each declaring file's directory.
func parseDepDirectives(files []string) ([]string, error) {
	targetSet := make(map[string]bool, len(files))
	for _, f := range files {
		if abs, err := filepath.Abs(f); err == nil {
			targetSet[abs] = true
		}
	}

	visited := make(map[string]bool, len(files))
	added := make(map[string]bool)
	var deps []string

	var scan func(path string) error
	scan = func(path string) error {
		abs, err := filepath.Abs(path)
		if err != nil {
			abs = path
		}
		if visited[abs] {
			return nil
		}
		visited[abs] = true

		f, err := os.Open(abs)
		if err != nil {
			return nil // let the compiler report missing files
		}
		defer f.Close()

		dir := filepath.Dir(abs)
		sc := bufio.NewScanner(f)
		for sc.Scan() {
			line := strings.TrimSpace(sc.Text())
			if !strings.HasPrefix(line, "//") {
				continue
			}
			rest := strings.TrimSpace(strings.TrimPrefix(line, "//"))
			if !strings.HasPrefix(rest, "swiftpreview:") {
				continue
			}
			dirBody := strings.TrimSpace(strings.TrimPrefix(rest, "swiftpreview:"))
			key, val, ok := strings.Cut(dirBody, " ")
			if !ok || !strings.EqualFold(strings.TrimSpace(key), "dep") {
				continue
			}
			for _, tok := range strings.Fields(val) {
				depPath := tok
				if !filepath.IsAbs(depPath) {
					depPath = filepath.Join(dir, depPath)
				}
				depAbs, err := filepath.Abs(depPath)
				if err != nil {
					depAbs = depPath
				}
				if targetSet[depAbs] || added[depAbs] {
					continue
				}
				added[depAbs] = true
				deps = append(deps, depAbs)
				if err := scan(depAbs); err != nil {
					return err
				}
			}
		}
		return sc.Err()
	}

	for _, f := range files {
		if err := scan(f); err != nil {
			return nil, fmt.Errorf("parse dep directives %s: %w", f, err)
		}
	}
	return deps, nil
}

// expandModuleDir collects all .swift files in moduleDir (excluding @main
// entry points, build/VCS directories, and targetFiles themselves) so the
// directory can be compiled as one Swift module while rendering targetFiles.
func expandModuleDir(moduleDir string, targetFiles []string) ([]string, error) {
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
		if rErr == nil && hasAtMainDirective(string(data)) {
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

func hasAtMainDirective(src string) bool {
	sc := bufio.NewScanner(strings.NewReader(src))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if strings.HasPrefix(line, "//") {
			continue
		}
		if line == "@main" || strings.HasPrefix(line, "@main ") || strings.HasPrefix(line, "@main\t") {
			return true
		}
	}
	return false
}

// mergeDepFiles combines explicit -dep flags, //swiftpreview:dep directives,
// and -module directory files into a single deduplicated slice.
func mergeDepFiles(explicitDeps, directiveDeps, moduleDeps []string) []string {
	seen := make(map[string]bool)
	var out []string
	add := func(list []string) {
		for _, p := range list {
			if p == "" {
				continue
			}
			key := p
			if abs, err := filepath.Abs(p); err == nil {
				key = abs
			}
			if seen[key] {
				continue
			}
			seen[key] = true
			out = append(out, p)
		}
	}
	add(explicitDeps)
	add(directiveDeps)
	add(moduleDeps)
	return out
}

var unresolvedIdentRe = regexp.MustCompile(`cannot find (?:type )?'([A-Za-z_][A-Za-z0-9_]*)' in scope`)

// enrichCompileError augments compiler errors with:
//   - parsed diagnostic hints
//   - "add -dep <file>" suggestions when an unresolved identifier is defined in a sibling .swift file
//   - clear attribution when errors originate in dependency files
//   - the list of compiled dep files on failure
func enrichCompileError(err error, files, depFiles []string) error {
	if err == nil {
		return nil
	}
	raw := err.Error()
	diags := preview.ParseDiagnostics(raw)

	var hints []string
	seenHint := make(map[string]bool)
	addHint := func(h string) {
		if h != "" && !seenHint[h] {
			seenHint[h] = true
			hints = append(hints, h)
		}
	}

	// Build sets of dep files and already-compiled files.
	depSet := make(map[string]bool, len(depFiles))
	compiledSet := make(map[string]bool, len(files)+len(depFiles))
	searchDirs := make(map[string]bool)
	for _, f := range files {
		if abs, aErr := filepath.Abs(f); aErr == nil {
			compiledSet[abs] = true
			searchDirs[filepath.Dir(abs)] = true
		}
	}
	for _, d := range depFiles {
		depSet[filepath.Base(d)] = true
		if abs, aErr := filepath.Abs(d); aErr == nil {
			depSet[abs] = true
			compiledSet[abs] = true
			searchDirs[filepath.Dir(abs)] = true
		}
	}

	var depErrors []string
	unresolved := make(map[string]bool)
	for _, d := range diags {
		if d.Hint != "" {
			addHint(d.Hint)
		}
		if d.File != "" && (depSet[d.File] || depSet[filepath.Base(d.File)]) {
			depErrors = append(depErrors, fmt.Sprintf("[dep: %s:%d] %s", filepath.Base(d.File), d.Line, d.Message))
		}
		if m := unresolvedIdentRe.FindStringSubmatch(d.Message); len(m) == 2 {
			unresolved[m[1]] = true
		}
	}
	// Also scan raw error text in case a line wasn't parsed as a structured Diagnostic.
	for _, m := range unresolvedIdentRe.FindAllStringSubmatch(raw, -1) {
		if len(m) == 2 {
			unresolved[m[1]] = true
		}
	}

	if len(unresolved) > 0 {
		for ident := range unresolved {
			for _, candidate := range findSiblingDefiningIdent(ident, searchDirs, compiledSet) {
				rel := candidate
				if cwd, cErr := os.Getwd(); cErr == nil {
					if r, rErr := filepath.Rel(cwd, candidate); rErr == nil && !strings.HasPrefix(r, "..") {
						rel = r
					}
				}
				addHint(fmt.Sprintf("add -dep %s (defines %s)", rel, ident))
			}
		}
	}

	var b strings.Builder
	b.WriteString(raw)
	if len(depErrors) > 0 {
		b.WriteString("\nDependency errors:\n  - ")
		b.WriteString(strings.Join(depErrors, "\n  - "))
	}
	if len(hints) > 0 {
		sort.Strings(hints)
		b.WriteString("\nHints:\n  - ")
		b.WriteString(strings.Join(hints, "\n  - "))
	}
	if len(depFiles) > 0 {
		b.WriteString("\nCompiled deps: ")
		b.WriteString(strings.Join(depFiles, ", "))
	}
	return fmt.Errorf("%s", b.String())
}

func findSiblingDefiningIdent(ident string, dirs, exclude map[string]bool) []string {
	declRe := regexp.MustCompile(`\b(?:struct|class|enum|actor|protocol|typealias|func|let|var)\s+` + regexp.QuoteMeta(ident) + `\b`)
	var matches []string
	for dir := range dirs {
		entries, err := os.ReadDir(dir)
		if err != nil {
			continue
		}
		for _, ent := range entries {
			if ent.IsDir() || !strings.HasSuffix(ent.Name(), ".swift") {
				continue
			}
			p := filepath.Join(dir, ent.Name())
			abs, err := filepath.Abs(p)
			if err != nil {
				abs = p
			}
			if exclude[abs] {
				continue
			}
			data, err := os.ReadFile(abs)
			if err != nil {
				continue
			}
			if declRe.Match(data) {
				matches = append(matches, abs)
			}
		}
	}
	sort.Strings(matches)
	return matches
}

// compileFailureCacheEntry stores a cached compile failure summary and log path
// keyed by input source + option hash.
type compileFailureCacheEntry struct {
	Summary string `json:"summary"`
	LogPath string `json:"log_path"`
}

func effectiveCompileCacheDir(cacheDir string) string {
	if strings.TrimSpace(cacheDir) != "" {
		return cacheDir
	}
	return filepath.Join(os.TempDir(), "swiftui-preview-cache")
}

// compileInputHash computes a deterministic hash over source files, dep files,
// and compiler options for compile-failure caching.
func compileInputHash(opts preview.CompileOptions, files []string) string {
	h := sha256.New()
	fmt.Fprintf(h, "hotpatch=%v|nodebug=%v|opt=%v|warn=%v|target=%s|whole=%v|mod=%s|salt=%s\n",
		opts.DisableHotPatch, opts.NoDebug, opts.Optimize, opts.SuppressWarnings,
		opts.DeploymentTarget, opts.WholeTarget, opts.ModuleName, opts.Salt)
	hashFiles := func(label string, paths []string) {
		fmt.Fprintf(h, "[%s]\n", label)
		for _, p := range paths {
			abs, err := filepath.Abs(p)
			if err != nil {
				abs = p
			}
			data, rErr := os.ReadFile(abs)
			fmt.Fprintf(h, "%s:%d:%v\n", abs, len(data), rErr == nil)
			h.Write(data)
		}
	}
	hashFiles("files", files)
	hashFiles("deps", opts.DepFiles)
	return hex.EncodeToString(h.Sum(nil))[:16]
}

// checkCachedCompileFailure returns a previously cached compile failure if the
// exact same inputs failed before and the compiler log still exists.
func checkCachedCompileFailure(cacheDir, hash string) (summary, logPath string, ok bool) {
	dir := effectiveCompileCacheDir(cacheDir)
	metaPath := filepath.Join(dir, "compile-fail-"+hash+".json")
	data, err := os.ReadFile(metaPath)
	if err != nil {
		return "", "", false
	}
	var entry compileFailureCacheEntry
	if err := json.Unmarshal(data, &entry); err != nil || entry.LogPath == "" {
		return "", "", false
	}
	if _, err := os.Stat(entry.LogPath); err != nil {
		return "", "", false
	}
	return entry.Summary, entry.LogPath, true
}

// recordCompileFailure writes the full compiler output to a log file in
// cacheDir, records a cache entry for hash, and returns a one-line FAILED
// summary and the log path.
func recordCompileFailure(cacheDir, hash string, compileErr error) (summary, logPath string) {
	dir := effectiveCompileCacheDir(cacheDir)
	_ = os.MkdirAll(dir, 0o755)
	logPath = filepath.Join(dir, "compile-fail-"+hash+".log")
	metaPath := filepath.Join(dir, "compile-fail-"+hash+".json")

	raw := compileErr.Error()
	_ = os.WriteFile(logPath, []byte(raw+"\n"), 0o644)

	firstLine := firstCompileErrorLine(raw)
	summary = fmt.Sprintf("FAILED: %s (log: %s)", firstLine, logPath)

	metaBytes, err := json.Marshal(compileFailureCacheEntry{
		Summary: summary,
		LogPath: logPath,
	})
	if err == nil {
		_ = os.WriteFile(metaPath, metaBytes, 0o644)
	}
	return summary, logPath
}

func firstCompileErrorLine(raw string) string {
	diags := preview.ParseDiagnostics(raw)
	for _, d := range diags {
		if d.Severity == "error" || d.Severity == "" {
			if d.File != "" && d.Line > 0 {
				return fmt.Sprintf("%s:%d: %s", filepath.Base(d.File), d.Line, d.Message)
			}
			if d.Message != "" {
				return d.Message
			}
		}
	}
	for _, line := range strings.Split(raw, "\n") {
		line = strings.TrimSpace(line)
		if line != "" {
			if len(line) > 160 {
				return line[:157] + "..."
			}
			return line
		}
	}
	return "compilation failed"
}
