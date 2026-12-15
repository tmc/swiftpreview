package previewdeps

import (
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func ExampleFiles() {
	main, _ := filepath.Abs("Example.swift")
	deps, _ := Files([]string{main}, nil, map[string]string{
		main: "// swiftpreview:dep LiveMetal.swift",
		filepath.Join(filepath.Dir(main), "LiveMetal.swift"): "",
	})
	fmt.Println(filepath.Base(deps[0]))
	// Output: LiveMetal.swift
}

func TestFiles(t *testing.T) {
	dir := t.TempDir()
	main := filepath.Join(dir, "App.swift")
	view := filepath.Join(dir, "View.swift")
	metal := filepath.Join(dir, "LiveMetal.swift")
	if err := os.WriteFile(view, []byte("// swiftpreview:dep LiveMetal.swift App.swift"), 0600); err != nil {
		t.Fatal(err)
	}
	for _, tt := range []struct {
		name     string
		explicit []string
		src      string
	}{
		{"transitive", nil, "// swiftpreview:dep View.swift"},
		{"explicit", []string{view}, ""},
		{"duplicate", []string{view}, "//swiftpreview:dep View.swift LiveMetal.swift"},
	} {
		t.Run(tt.name, func(t *testing.T) {
			got, err := Files([]string{main}, tt.explicit, map[string]string{main: tt.src, metal: "// swiftpreview:dep View.swift"})
			if err != nil || !slices.Equal(got, []string{view, metal}) {
				t.Fatalf("Files = %v, %v", got, err)
			}
		})
	}
}
