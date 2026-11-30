//go:build darwin && arm64

package main

import (
	"errors"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/tmc/swiftui/preview"
)

func TestFilterEntriesForFiles(t *testing.T) {
	entries := []*preview.Entry{
		{Name: "DepCard", FileID: "Mod/Tokens.swift", Line: 10},
		{Name: "MainCard", FileID: "Mod/Dashboard.swift", Line: 20},
		{Name: "MainFooter", FileID: "Mod/Dashboard.swift", Line: 40},
		{Name: "OtherDep", FileID: "Mod/Helper.swift", Line: 5},
	}

	got := filterEntriesForFiles(entries, []string{"/tmp/Dashboard.swift"}, false)
	if len(got) != 2 {
		t.Fatalf("len(filtered) = %d, want 2", len(got))
	}
	if got[0].Index != 0 || got[0].BundleIndex != 1 || got[0].Entry.Name != "MainCard" {
		t.Errorf("got[0] = %+v, want Index=0 BundleIndex=1 MainCard", got[0])
	}
	if got[1].Index != 1 || got[1].BundleIndex != 2 || got[1].Entry.Name != "MainFooter" {
		t.Errorf("got[1] = %+v, want Index=1 BundleIndex=2 MainFooter", got[1])
	}

	all := filterEntriesForFiles(entries, []string{"/tmp/Dashboard.swift"}, true)
	if len(all) != 4 {
		t.Fatalf("len(includeDeps=true) = %d, want 4", len(all))
	}
}

func TestSelectEntriesByNames(t *testing.T) {
	entries := []indexedEntry{
		{Index: 0, BundleIndex: 0, Entry: &preview.Entry{Name: "Revenue Card"}},
		{Index: 1, BundleIndex: 1, Entry: &preview.Entry{Name: "Settings Panel"}},
		{Index: 2, BundleIndex: 2, Entry: &preview.Entry{Name: "Settings Sidebar"}},
	}

	tests := []struct {
		name    string
		queries []string
		want    []string
		wantErr string
	}{
		{
			name:    "exact and slug and unique substring",
			queries: []string{"Revenue Card", "settings-panel", "sidebar"},
			want:    []string{"Revenue Card", "Settings Panel", "Settings Sidebar"},
		},
		{
			name:    "case insensitive",
			queries: []string{"revenue card"},
			want:    []string{"Revenue Card"},
		},
		{
			name:    "ambiguous substring",
			queries: []string{"settings"},
			wantErr: "ambiguous",
		},
		{
			name:    "not found",
			queries: []string{"missing"},
			wantErr: "not found",
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := selectEntriesByNames(entries, tt.queries)
			if tt.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
					t.Fatalf("err = %v, want substring %q", err, tt.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected err: %v", err)
			}
			var gotNames []string
			for _, g := range got {
				gotNames = append(gotNames, g.Entry.Name)
			}
			if !slices.Equal(gotNames, tt.want) {
				t.Errorf("got = %v, want %v", gotNames, tt.want)
			}
		})
	}
}

func TestGalleryTileID(t *testing.T) {
	got := galleryTileID("nlm", "/path/to/MindMapView.swift", "Default Graph")
	want := "nlm-mindmapview-default-graph"
	if got != want {
		t.Errorf("galleryTileID = %q, want %q", got, want)
	}
}

func TestDuplicatePreviewNames(t *testing.T) {
	entries := []indexedEntry{
		{Index: 0, Entry: &preview.Entry{Name: "Card"}},
		{Index: 1, Entry: &preview.Entry{Name: "Badge"}},
		{Index: 2, Entry: &preview.Entry{Name: "Card"}},
	}
	dups := duplicatePreviewNames(entries)
	if len(dups) != 1 || dups["Card"] != 2 {
		t.Errorf("duplicatePreviewNames = %v, want map[Card:2]", dups)
	}
}

func TestParseDepDirectivesAndExpandModuleDir(t *testing.T) {
	dir := t.TempDir()
	tokens := filepath.Join(dir, "Tokens.swift")
	theme := filepath.Join(dir, "Theme.swift")
	mainView := filepath.Join(dir, "CardView.swift")
	appMain := filepath.Join(dir, "App.swift")

	_ = os.WriteFile(tokens, []byte("struct Tokens {}\n"), 0o644)
	_ = os.WriteFile(theme, []byte("//swiftpreview:dep Tokens.swift\nstruct Theme {}\n"), 0o644)
	_ = os.WriteFile(mainView, []byte("// swiftpreview:dep Theme.swift\nimport SwiftUI\n#Preview { Text(\"Hi\") }\n"), 0o644)
	_ = os.WriteFile(appMain, []byte("@main\nstruct MyApp {}\n"), 0o644)

	deps, err := parseDepDirectives([]string{mainView})
	if err != nil {
		t.Fatalf("parseDepDirectives: %v", err)
	}
	if len(deps) != 2 || filepath.Base(deps[0]) != "Theme.swift" || filepath.Base(deps[1]) != "Tokens.swift" {
		t.Errorf("parseDepDirectives = %v, want [Theme.swift, Tokens.swift]", deps)
	}

	modDeps, err := expandModuleDir(dir, []string{mainView})
	if err != nil {
		t.Fatalf("expandModuleDir: %v", err)
	}
	var bases []string
	for _, p := range modDeps {
		bases = append(bases, filepath.Base(p))
	}
	if !slices.Equal(bases, []string{"Theme.swift", "Tokens.swift"}) {
		t.Errorf("expandModuleDir = %v, want [Theme.swift Tokens.swift] (excluding target and @main)", bases)
	}
}

func TestEnrichCompileErrorSuggestsDep(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(dir, "Card.swift")
	sibling := filepath.Join(dir, "Palette.swift")
	dep := filepath.Join(dir, "BrokenDep.swift")

	_ = os.WriteFile(target, []byte("import SwiftUI\nlet x = BrandPalette.blue\n"), 0o644)
	_ = os.WriteFile(sibling, []byte("struct BrandPalette { static let blue = 1 }\n"), 0o644)
	_ = os.WriteFile(dep, []byte("struct BrokenDep {}\n"), 0o644)

	rawErr := errors.New(
		target + ":2:9: error: cannot find 'BrandPalette' in scope\n" +
			dep + ":1:1: error: expected '}' in struct",
	)
	enriched := enrichCompileError(rawErr, []string{target}, []string{dep})
	msg := enriched.Error()
	if !strings.Contains(msg, "add -dep") || !strings.Contains(msg, "Palette.swift") {
		t.Errorf("expected add -dep Palette.swift suggestion, got:\n%s", msg)
	}
	if !strings.Contains(msg, "[dep: BrokenDep.swift:1]") {
		t.Errorf("expected dep attribution, got:\n%s", msg)
	}
	if !strings.Contains(msg, "Compiled deps:") {
		t.Errorf("expected Compiled deps list, got:\n%s", msg)
	}
}

func TestCompileFailureCache(t *testing.T) {
	cacheDir := t.TempDir()
	srcFile := filepath.Join(cacheDir, "Bad.swift")
	_ = os.WriteFile(srcFile, []byte("broken swift"), 0o644)

	opts := preview.CompileOptions{DisableHotPatch: true}
	h := compileInputHash(opts, []string{srcFile})

	if _, _, ok := checkCachedCompileFailure(cacheDir, h); ok {
		t.Fatal("expected cache miss before recording")
	}

	summary, logPath := recordCompileFailure(cacheDir, h, errors.New("Bad.swift:1:1: error: expected declaration"))
	if !strings.HasPrefix(summary, "FAILED: ") || !strings.Contains(summary, logPath) {
		t.Errorf("unexpected summary: %q", summary)
	}
	if _, err := os.Stat(logPath); err != nil {
		t.Fatalf("expected log file at %s: %v", logPath, err)
	}

	gotSummary, gotLog, ok := checkCachedCompileFailure(cacheDir, h)
	if !ok || gotSummary != summary || gotLog != logPath {
		t.Errorf("cached = (%q, %q, %v), want (%q, %q, true)", gotSummary, gotLog, ok, summary, logPath)
	}
}
