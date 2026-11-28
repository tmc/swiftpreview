//go:build darwin && arm64

package mcpserver

import (
	"fmt"
	"os"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/axmcp"
)

// axTools lists the axmcp accessibility tools registered when
// [Options.AXTools] is set. They inspect, click, hover, drag, type into,
// OCR, and capture the live preview window.
//
// Tools that reach beyond the preview window are left out: ax_apps and
// ax_pipe (other applications), ax_menu, ax_menu_read and ax_keystroke
// (menu commands and key combinations such as Cmd-Q that would quit the
// server), ax_window_move and ax_window_action (moving, closing, or
// minimizing the window), and ax_zoom and ax_pinch (zoom shortcuts with no
// meaning in a preview).
var axTools = []axmcp.Tool{
	axmcp.ToolTree,
	axmcp.ToolSnapshot,
	axmcp.ToolFind,
	axmcp.ToolFocus,
	axmcp.ToolListWindows,
	axmcp.ToolClick,
	axmcp.ToolDoubleClick,
	axmcp.ToolType,
	axmcp.ToolSetValue,
	axmcp.ToolPerformAction,
	axmcp.ToolScroll,
	axmcp.ToolDrag,
	axmcp.ToolScreenshot,
	axmcp.ToolAppshot,
	axmcp.ToolActionScreenshot,
	axmcp.ToolOCR,
	axmcp.ToolOCRDiff,
	axmcp.ToolOCRActionDiff,
	axmcp.ToolOCRClick,
	axmcp.ToolOCRHover,
	axmcp.ToolWindowClick,
	axmcp.ToolWindowHover,
	axmcp.ToolWindowDrag,
	axmcp.ToolWindowDragPath,
	axmcp.ToolWindowRaise,
}

// registerAXTools registers axTools on s.
func registerAXTools(s *mcp.Server) error {
	if err := axmcp.RegisterTools(s, axmcp.WithTools(axTools...)); err != nil {
		return fmt.Errorf("register ax tools: %w", err)
	}
	return nil
}

// axInstructions returns the server instructions describing how to target
// the live preview window, which is owned by the current process.
func axInstructions() string {
	return fmt.Sprintf(`

Interactive testing of the live window (ax_* tools):
The live preview window belongs to this server process. Pass app: "%d" (this process's PID) to every ax_* tool; window: "swiftpreview" scopes a lookup to the preview window.
1. Call show_preview or edit_and_render first so the window shows the preview under test.
2. Inspect with ax_tree, ax_find, or ax_snapshot; read rendered text with ax_ocr.
3. Interact with ax_click, ax_double_click, ax_type, ax_set_value, ax_perform_action, ax_scroll, and ax_drag (by element), or ax_window_click, ax_window_hover, ax_window_drag, and ax_window_drag_path (by window-relative point); ax_ocr_click and ax_ocr_hover target visible text.
4. Verify with ax_screenshot, ax_appshot, ax_ocr_diff, ax_action_screenshot, or ax_ocr_action_diff.
The ax_* tools need Accessibility permission (System Settings > Privacy & Security > Accessibility) for the app that launched swiftpreview, such as the terminal or MCP client; screenshots and OCR also need Screen Recording permission. If they report a missing permission, tell the user rather than retrying.`, os.Getpid())
}
