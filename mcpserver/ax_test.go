//go:build darwin && arm64

package mcpserver

import (
	"context"
	"os"
	"strconv"
	"strings"
	"testing"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/axmcp"
)

func TestAXTools(t *testing.T) {
	got, err := axmcp.ResolveTools(axmcp.WithTools(axTools...))
	if err != nil {
		t.Fatalf("ResolveTools: %v", err)
	}
	if len(got) != len(axTools) {
		t.Errorf("ResolveTools returned %d tools, want %d (duplicates in axTools?)", len(got), len(axTools))
	}
}

func TestServerAXTools(t *testing.T) {
	excluded := []string{
		"ax_apps", "ax_pipe", "ax_menu", "ax_menu_read", "ax_keystroke",
		"ax_window_move", "ax_window_action", "ax_zoom", "ax_pinch",
	}
	tests := []struct {
		name string
		ax   bool
	}{
		{"off", false},
		{"on", true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			ctx := context.Background()
			srv := NewServer(Options{CacheDir: t.TempDir(), AXTools: tt.ax})
			client := mcp.NewClient(&mcp.Implementation{Name: "test-client", Version: "0.0.1"}, nil)
			st, ct := mcp.NewInMemoryTransports()
			ss, err := srv.Connect(ctx, SkillsTransport(st), nil)
			if err != nil {
				t.Fatalf("server connect: %v", err)
			}
			defer ss.Close()
			cs, err := client.Connect(ctx, ct, nil)
			if err != nil {
				t.Fatalf("client connect: %v", err)
			}
			defer cs.Close()

			res, err := cs.ListTools(ctx, nil)
			if err != nil {
				t.Fatalf("ListTools: %v", err)
			}
			names := make(map[string]bool)
			for _, tool := range res.Tools {
				names[tool.Name] = true
			}
			if !names["edit_and_render"] {
				t.Error("missing preview tool edit_and_render")
			}
			for _, tool := range axTools {
				if names[string(tool)] != tt.ax {
					t.Errorf("tool %s registered = %v, want %v", tool, names[string(tool)], tt.ax)
				}
			}
			for _, name := range excluded {
				if names[name] {
					t.Errorf("excluded tool %s is registered", name)
				}
			}

			instr := cs.InitializeResult().Instructions
			pid := `app: "` + strconv.Itoa(os.Getpid()) + `"`
			if strings.Contains(instr, pid) != tt.ax {
				t.Errorf("instructions mention %s = %v, want %v", pid, !tt.ax, tt.ax)
			}
		})
	}
}
