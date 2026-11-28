package skills

import (
	"reflect"
	"strings"
	"testing"
)

func TestCatalog(t *testing.T) {
	got := Catalog()
	wantNames := []string{
		"preview-rules",
		"rapid-preview-workflow",
		"swift-charts-design",
		"swift-conventions",
	}

	var gotNames []string
	for _, s := range got {
		gotNames = append(gotNames, s.Name)
		if !strings.HasSuffix(s.File, ".md") {
			t.Errorf("skill %q: File = %q, want .md suffix", s.Name, s.File)
		}
		if strings.TrimSpace(s.Description) == "" {
			t.Errorf("skill %q: empty Description", s.Name)
		}
		content, err := Read(s.Name)
		if err != nil {
			t.Errorf("Read(%q) unexpected error: %v", s.Name, err)
		}
		if strings.TrimSpace(content) == "" {
			t.Errorf("Read(%q) returned empty content", s.Name)
		}
	}

	if !reflect.DeepEqual(gotNames, wantNames) {
		t.Fatalf("Catalog() names = %v, want %v", gotNames, wantNames)
	}
}

func TestRead(t *testing.T) {
	for _, s := range Catalog() {
		withoutExt, err := Read(s.Name)
		if err != nil {
			t.Fatalf("Read(%q) failed: %v", s.Name, err)
		}
		withExt, err := Read(s.Name + ".md")
		if err != nil {
			t.Fatalf("Read(%q) failed: %v", s.Name+".md", err)
		}
		if withoutExt == "" {
			t.Fatalf("Read(%q) returned empty content", s.Name)
		}
		if withoutExt != withExt {
			t.Errorf("Read(%q) != Read(%q)", s.Name, s.Name+".md")
		}
	}

	if _, err := Read("does-not-exist"); err == nil {
		t.Fatal("Read(does-not-exist) succeeded, want error")
	}
}
