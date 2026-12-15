//go:build darwin && arm64

package mcpserver

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func TestPreviewDirectiveReload(t *testing.T) {
	session, cleanup := startTestSession(t)
	defer cleanup()
	dir := t.TempDir()
	write := func(name, text string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, name), []byte(text), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write("Demo.swift", "// swiftpreview:dep View.swift\nimport SwiftUI\n#Preview { Demo() }")
	write("View.swift", "// swiftpreview:dep Title.swift\nimport SwiftUI\nstruct Demo: View { var body: some View { Text(title) } }")
	list := func() string {
		t.Helper()
		res, err := session.CallTool(context.Background(), &mcp.CallToolParams{
			Name:      "list_previews",
			Arguments: map[string]any{"files": []string{filepath.Join(dir, "Demo.swift")}},
		})
		if err != nil {
			t.Fatal(err)
		}
		if res.IsError {
			t.Fatal(extractText(res))
		}
		var out ListPreviewsOutput
		unmarshalTextContent(t, res, &out)
		if len(out.Previews) != 1 || out.DylibPath == "" {
			t.Fatalf("unexpected result: %+v", out)
		}
		return out.DylibPath
	}
	write("Title.swift", "let title = \"one\"")
	first := list()
	if list() != first {
		t.Fatal("unchanged preview recompiled")
	}
	write("Title.swift", "let title = \"two\"")
	if list() == first {
		t.Fatal("transitive dependency edit did not invalidate preview")
	}
}
