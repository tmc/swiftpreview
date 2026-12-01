package mcpserver

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

var lifecycleLogMu sync.Mutex

// MCPLogPath returns the findable log file path used to record MCP server
// session connect, drop, and exit reasons. Set SWIFTPREVIEW_MCP_LOG to
// override the default ($TMPDIR/swiftpreview-mcp-<pid>.log), or "none" to
// disable file logging.
func MCPLogPath() string {
	if v := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_MCP_LOG")); v != "" {
		if strings.EqualFold(v, "none") {
			return ""
		}
		return v
	}
	return filepath.Join(os.TempDir(), fmt.Sprintf("swiftpreview-mcp-%d.log", os.Getpid()))
}

// LogLifecycleEvent appends a timestamped MCP server lifecycle or exit/drop
// reason entry to [MCPLogPath].
func LogLifecycleEvent(event string, err error) {
	path := MCPLogPath()
	if path == "" {
		return
	}
	lifecycleLogMu.Lock()
	defer lifecycleLogMu.Unlock()

	_ = os.MkdirAll(filepath.Dir(path), 0o755)
	f, openErr := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if openErr != nil {
		return
	}
	defer func() { _ = f.Close() }()

	ts := time.Now().UTC().Format(time.RFC3339Nano)
	if err != nil {
		_, _ = fmt.Fprintf(f, "%s pid=%d event=%s err=%q\n", ts, os.Getpid(), event, err.Error())
	} else {
		_, _ = fmt.Fprintf(f, "%s pid=%d event=%s\n", ts, os.Getpid(), event)
	}
}
