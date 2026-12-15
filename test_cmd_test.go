//go:build darwin && arm64

package main

import (
	"encoding/xml"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

func TestParsePreviewPragmas(t *testing.T) {
	src := `// swiftpreview:audit AA
// swiftpreview:assert not_blank

import SwiftUI

// swiftpreview:variants light,dark,large
// swiftpreview:assert no_placeholders
// swiftpreview:size 400x300
// swiftpreview:transparent
#Preview("Card") {
    Text("Hello")
}

// swiftpreview:audit AAA
#Preview("Badge") {
    Text("Badge")
}
`
	fileLevel, perLine := parsePreviewPragmas(src)
	if !fileLevel.Audit || fileLevel.AuditLevel != "AA" {
		t.Errorf("fileLevel audit = (%v, %q), want (true, AA)", fileLevel.Audit, fileLevel.AuditLevel)
	}
	if !reflect.DeepEqual(fileLevel.Assertions, []string{"not_blank"}) {
		t.Errorf("fileLevel assertions = %v, want [not_blank]", fileLevel.Assertions)
	}
	if fileLevel.Transparent {
		t.Errorf("fileLevel.Transparent = true, want false")
	}

	card := mergePragmas(fileLevel, perLine[10])
	if !reflect.DeepEqual(card.Variants, []string{"light", "dark", "large"}) {
		t.Errorf("card variants = %v, want [light dark large]", card.Variants)
	}
	if !reflect.DeepEqual(card.Assertions, []string{"not_blank", "no_placeholders"}) {
		t.Errorf("card assertions = %v, want [not_blank no_placeholders]", card.Assertions)
	}
	if card.Width != 400 || card.Height != 300 {
		t.Errorf("card size = %gx%g, want 400x300", card.Width, card.Height)
	}
	if !card.Transparent {
		t.Errorf("card.Transparent = false, want true")
	}

	badge := mergePragmas(fileLevel, perLine[15])
	if badge.AuditLevel != "AAA" {
		t.Errorf("badge audit level = %q, want AAA", badge.AuditLevel)
	}
	if badge.Transparent {
		t.Errorf("badge.Transparent = true, want false")
	}
}

func TestDiscoverPreviewFiles(t *testing.T) {
	dir := t.TempDir()
	withPreview := filepath.Join(dir, "A.swift")
	withoutPreview := filepath.Join(dir, "B.swift")
	ignoredDir := filepath.Join(dir, ".build")
	if err := os.MkdirAll(ignoredDir, 0o755); err != nil {
		t.Fatal(err)
	}
	ignoredFile := filepath.Join(ignoredDir, "Ignored.swift")

	_ = os.WriteFile(withPreview, []byte("import SwiftUI\n#Preview { Text(\"Hi\") }\n"), 0o644)
	_ = os.WriteFile(withoutPreview, []byte("import Foundation\nstruct Foo {}\n"), 0o644)
	_ = os.WriteFile(ignoredFile, []byte("import SwiftUI\n#Preview { Text(\"Skip\") }\n"), 0o644)

	files, err := discoverPreviewFiles([]string{dir})
	if err != nil {
		t.Fatalf("discoverPreviewFiles: %v", err)
	}
	wantAbs, _ := filepath.Abs(withPreview)
	if !reflect.DeepEqual(files, []string{wantAbs}) {
		t.Errorf("discovered = %v, want [%s]", files, wantAbs)
	}
}

func TestFormatJUnitXML(t *testing.T) {
	rep := testSuiteReport{
		Total:      2,
		Passed:     1,
		Failed:     1,
		DurationMS: 250,
		Cases: []testCaseResult{
			{
				File:       "/tmp/Card.swift",
				Preview:    "Card",
				Variant:    "dark",
				Passed:     true,
				DurationMS: 100,
			},
			{
				File:       "/tmp/Card.swift",
				Preview:    "Card",
				Variant:    "light",
				Passed:     false,
				DurationMS: 150,
				Failures:   []string{"assert \"contrast >= 4.5\": contrast 2.1 < 4.5"},
			},
		},
	}

	data, err := formatJUnitXML(rep)
	if err != nil {
		t.Fatalf("formatJUnitXML: %v", err)
	}
	if !strings.Contains(string(data), `tests="2"`) || !strings.Contains(string(data), `failures="1"`) {
		t.Errorf("unexpected junit xml:\n%s", data)
	}
	var parsed junitTestSuites
	if err := xml.Unmarshal(data, &parsed); err != nil {
		t.Fatalf("unmarshal junit xml: %v", err)
	}
	if parsed.Tests != 2 || parsed.Failures != 1 || len(parsed.Suites) != 1 || len(parsed.Suites[0].Cases) != 2 {
		t.Errorf("parsed junit mismatch: %+v", parsed)
	}
	if parsed.Suites[0].Cases[1].Failure == nil {
		t.Error("expected failure element on second test case")
	}
}

func TestLongSwiftLine(t *testing.T) {
	src := "//" + strings.Repeat("a", 100000) + "\nimport SwiftUI\n// swiftpreview:dep Helpers.swift\n// swiftpreview:assert not_blank\n#Preview { Text(\"Hello\") }\n"
	_, lines := parsePreviewPragmas(src)
	if !reflect.DeepEqual(lines[5].Assertions, []string{"not_blank"}) {
		t.Fatalf("line 5: %+v", lines[5])
	}
	if !hasAtMainDirective(src + "@main struct App {}") {
		t.Error("missed @main")
	}
	dir := t.TempDir()
	path := filepath.Join(dir, "Card.swift")
	if err := os.WriteFile(path, []byte(src), 0644); err != nil {
		t.Fatal(err)
	}
	deps, err := parseDepDirectives([]string{path})
	if err != nil || !reflect.DeepEqual(deps, []string{filepath.Join(dir, "Helpers.swift")}) {
		t.Fatalf("deps=%v, err=%v", deps, err)
	}
}

func TestConflictingTestReports(t *testing.T) {
	if err := runTest([]string{"-json", "-junit", "-"}); err == nil || !strings.Contains(err.Error(), "stdout") {
		t.Fatalf("got %v, want stdout conflict", err)
	}
}

func TestWriteGolden(t *testing.T) {
	dir := t.TempDir()
	dst := filepath.Join(dir, "golden.png")
	for _, data := range []string{"old golden", "new"} {
		if err := writeGolden(dst, []byte(data)); err != nil {
			t.Fatal(err)
		}
		if got, err := os.ReadFile(dst); err != nil || string(got) != data {
			t.Fatalf("read %q: %v", got, err)
		}
	}
	if err := writeGolden(dst+"/bad", nil); err == nil {
		t.Error("write to invalid directory succeeded")
	}
	blocked := filepath.Join(dir, "blocked")
	if err := os.Mkdir(blocked, 0755); err != nil {
		t.Fatal(err)
	}
	if err := writeGolden(blocked, nil); err == nil {
		t.Error("replaced directory")
	}
	if entries, err := os.ReadDir(dir); err != nil || len(entries) != 2 {
		t.Fatalf("leftover files: %v, %v", entries, err)
	}
}

func TestGoldenUpdateSkipsFailedAndAmbiguousCases(t *testing.T) {
	dir := t.TempDir()
	for _, tt := range []struct {
		name              string
		passed, duplicate bool
		want              string
	}{
		{"passing", true, false, "candidate"},
		{"failed", false, false, "baseline"},
		{"duplicate", true, true, "baseline"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			tc := testCaseResult{Passed: tt.passed, PNGPath: filepath.Join(dir, "candidate.png"), GoldenPath: filepath.Join(dir, "golden.png")}
			if err := os.WriteFile(tc.PNGPath, []byte("candidate"), 0644); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(tc.GoldenPath, []byte("baseline"), 0644); err != nil {
				t.Fatal(err)
			}
			cases := []testCaseResult{tc}
			if tt.duplicate {
				cases = append(cases, tc)
			}
			finishTestCases(cases, true)
			for _, c := range cases {
				if c.Passed != (tt.passed && !tt.duplicate) {
					t.Errorf("unexpected result: %+v", c)
				}
			}
			if got, err := os.ReadFile(tc.GoldenPath); err != nil || string(got) != tt.want {
				t.Fatalf("read %q, %v; want %q", got, err, tt.want)
			}
		})
	}
}
