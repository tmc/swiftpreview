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

func TestAXScopeAndMainThread(t *testing.T) {
	errNoApp := errors.New("no app")
	runs := func(calls *int) func(func()) error {
		return func(fn func()) error { *calls++; fn(); return nil }
	}
	tests := []struct {
		name     string
		tool     string
		args     map[string]any
		main     func(calls *int) func(func()) error
		wantCall int
		wantText string // substring of an error result, or "" to skip
	}{
		{
			name:     "other app rejected",
			tool:     "ax_window_click",
			args:     map[string]any{"app": "Terminal", "x": 1, "y": 1},
			main:     runs,
			wantText: "not allowed",
		},
		{
			name:     "other pid rejected",
			tool:     "ax_tree",
			args:     map[string]any{"app": "1"},
			main:     runs,
			wantText: "not allowed",
		},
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
			// The test process has no window to raise, so the action
			// is refused before it runs.
			name:     "acting tool raises first",
			tool:     "ax_perform_action",
			args:     map[string]any{"contains": "x", "action": "AXPress"},
			main:     runs,
			wantCall: 1,
			wantText: "raise preview window first",
		},
		{
			name:     "read tool stays off main",
			tool:     "ax_focus",
			main:     runs,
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

			res, err := cs.CallTool(ctx, &mcp.CallToolParams{Name: tt.tool, Arguments: tt.args})
			if err != nil {
				t.Fatalf("CallTool(%s): %v", tt.tool, err)
			}
			if calls != tt.wantCall {
				t.Errorf("MainThread calls = %d, want %d", calls, tt.wantCall)
			}
			if tt.wantText != "" {
				if text := resultText(res); !res.IsError || !strings.Contains(text, tt.wantText) {
					t.Errorf("result = %v %q, want error containing %q", res.IsError, text, tt.wantText)
				}
			}
		})
	}
}

func TestSelfApp(t *testing.T) {
	const pid = "4242"
	tests := []struct {
		app  any
		want bool
	}{
		{"", true},
		{"4242", true},
		{" 4242 ", true},
		{float64(4242), true},
		{"swiftpreview", true},
		{"SwiftPreview", true},
		{"4243", false},
		{"Terminal", false},
		{float64(1), false},
		{true, false},
		{nil, false},
	}
	for _, tt := range tests {
		if got := selfApp(tt.app, pid); got != tt.want {
			t.Errorf("selfApp(%#v) = %v, want %v", tt.app, got, tt.want)
		}
	}
}
