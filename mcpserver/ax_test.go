//go:build darwin && arm64

package mcpserver

import (
	"context"
	"errors"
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
	registered := make(map[string]bool)
	for _, tool := range axTools {
		registered[string(tool)] = true
	}
	for name := range axMainThreadTools {
		if !registered[name] {
			t.Errorf("axMainThreadTools lists %s, which is not in axTools", name)
		}
	}
}

func TestServerAXTools(t *testing.T) {
	excluded := []string{
		"ax_apps", "ax_pipe", "ax_menu", "ax_menu_read", "ax_keystroke",
		"ax_window_move", "ax_window_action", "ax_zoom", "ax_pinch",
		"ax_action_screenshot", "ax_ocr_action_diff",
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

func TestAXMainThread(t *testing.T) {
	errNoApp := errors.New("no app")
	tests := []struct {
		name     string
		tool     string
		main     func(calls *int) func(func()) error
		wantCall int
		wantText string // substring of an error result, or "" to skip
	}{
		{
			name:     "no main thread",
			tool:     "ax_window_raise",
			wantText: "needs the main thread",
		},
		{
			name: "main thread fails",
			tool: "ax_window_raise",
			main: func(calls *int) func(func()) error {
				return func(func()) error { *calls++; return errNoApp }
			},
			wantCall: 1,
			wantText: "no app",
		},
		{
			name: "action tool hops",
			tool: "ax_perform_action",
			main: func(calls *int) func(func()) error {
				return func(fn func()) error { *calls++; fn(); return nil }
			},
			wantCall: 1,
		},
		{
			name: "read tool stays",
			tool: "ax_focus",
			main: func(calls *int) func(func()) error {
				return func(fn func()) error { *calls++; fn(); return nil }
			},
			wantCall: 0,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			ctx := context.Background()
			calls := 0
			opts := Options{CacheDir: t.TempDir(), AXTools: true}
			if tt.main != nil {
				opts.MainThread = tt.main(&calls)
			}
			srv := NewServer(opts)
			client := mcp.NewClient(&mcp.Implementation{Name: "test-client", Version: "0.0.1"}, nil)
			st, ct := mcp.NewInMemoryTransports()
			ss, err := srv.Connect(ctx, SkillsTransport(st), nil)
			if err != nil {
				t.Fatal(err)
			}
			defer ss.Close()
			cs, err := client.Connect(ctx, ct, nil)
			if err != nil {
				t.Fatal(err)
			}
			defer cs.Close()

			// App "0" matches no process, so the tools fail without
			// touching any real window.
			res, err := cs.CallTool(ctx, &mcp.CallToolParams{
				Name:      tt.tool,
				Arguments: map[string]any{"app": "0", "contains": "x", "action": "AXPress"},
			})
			if err != nil {
				t.Fatalf("CallTool(%s): %v", tt.tool, err)
			}
			if calls != tt.wantCall {
				t.Errorf("MainThread calls = %d, want %d", calls, tt.wantCall)
			}
			if tt.wantText != "" {
				var text string
				for _, c := range res.Content {
					if tc, ok := c.(*mcp.TextContent); ok {
						text += tc.Text
					}
				}
				if !res.IsError || !strings.Contains(text, tt.wantText) {
					t.Errorf("result = %v %q, want error containing %q", res.IsError, text, tt.wantText)
				}
			}
		})
	}
}
