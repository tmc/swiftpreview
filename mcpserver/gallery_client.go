//go:build darwin && arm64

package mcpserver

import (
	"encoding/json"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type galleryTilePayload struct {
	TileID           string    `json:"tile_id"`
	AgentID          string    `json:"agent_id,omitempty"`
	Component        string    `json:"component,omitempty"`
	File             string    `json:"file,omitempty"`
	PNGPath          string    `json:"png_path,omitempty"`
	DylibPath        string    `json:"dylib_path,omitempty"`
	PreviewIndex     int       `json:"preview_index,omitempty"`
	PreviewName      string    `json:"preview_name,omitempty"`
	CompileMS        int64     `json:"compile_ms,omitempty"`
	RenderMS         int64     `json:"render_ms,omitempty"`
	LintWarnings     []string  `json:"lint_warnings,omitempty"`
	AssertionsPassed int       `json:"assertions_passed,omitempty"`
	AssertionsFailed int       `json:"assertions_failed,omitempty"`
	ErrorSummary     string    `json:"error_summary,omitempty"`
	UpdatedAt        time.Time `json:"updated_at"`
}

type galleryCursorPayload struct {
	AgentID   string    `json:"agent_id"`
	TileID    string    `json:"tile_id"`
	X         float64   `json:"x"`
	Y         float64   `json:"y"`
	Action    string    `json:"action,omitempty"`
	Label     string    `json:"label,omitempty"`
	UpdatedAt time.Time `json:"updated_at"`
}

type galleryCtlReq struct {
	Command string                `json:"command"`
	Tile    *galleryTilePayload   `json:"tile,omitempty"`
	Cursor  *galleryCursorPayload `json:"cursor,omitempty"`
}

type galleryCtlResp struct {
	OK    bool   `json:"ok"`
	Error string `json:"error,omitempty"`
}

func resolveGalleryAgentID(explicit string) string {
	if s := strings.TrimSpace(explicit); s != "" {
		return s
	}
	for _, env := range []string{"SWIFTPREVIEW_AGENT_ID", "AGY_SWARM_AGENT", "AGY_AGENT_NAME"} {
		if s := strings.TrimSpace(os.Getenv(env)); s != "" {
			return s
		}
	}
	if sid := strings.TrimSpace(os.Getenv("ITERM_SESSION_ID")); sid != "" {
		// ITERM_SESSION_ID may be "w0t0p0:UUID" or raw UUID.
		if idx := strings.LastIndex(sid, ":"); idx >= 0 && idx+1 < len(sid) {
			sid = sid[idx+1:]
		}
		if len(sid) > 8 {
			sid = sid[:8]
		}
		if sid != "" {
			return sid
		}
	}
	return fmt.Sprintf("mcp-%d", os.Getpid())
}

func defaultGalleryTileID(explicitTile, file, component string) string {
	if s := strings.TrimSpace(explicitTile); s != "" && !strings.EqualFold(s, "none") {
		return s
	}
	base := ""
	if file != "" {
		base = strings.TrimSuffix(filepath.Base(file), filepath.Ext(file))
	}
	comp := sanitizeFilenamePortable(component)
	if base != "" && comp != "" && !strings.EqualFold(base, comp) {
		return sanitizeFilenamePortable(base + "-" + comp)
	}
	if comp != "" {
		return comp
	}
	if base != "" {
		return sanitizeFilenamePortable(base)
	}
	return "preview"
}

func (st *state) gallerySocketPath(explicitTile string) string {
	if strings.EqualFold(strings.TrimSpace(explicitTile), "none") {
		return ""
	}
	if s := strings.TrimSpace(st.opts.GallerySocket); s != "" {
		return s
	}
	if s := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_GALLERY")); s != "" {
		return s
	}
	// Only a gallery serves tiles and cursors. Never fall back to a preview
	// window's ctl socket: it rejects tile_upsert, so publishing would fail
	// silently for the whole session.
	gallerySock := filepath.Join(os.TempDir(), "swiftpreview-gallery-latest.sock")
	if _, err := os.Stat(gallerySock); err == nil {
		return gallerySock
	}
	return ""
}

func sendGalleryCtl(sock string, req galleryCtlReq) bool {
	// Generous timeouts: on a machine saturated by swift-frontend jobs the
	// gallery can take seconds to answer, and a short deadline reported
	// failure for upserts that had landed.
	conn, err := net.DialTimeout("unix", sock, 2*time.Second)
	if err != nil {
		return false
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))

	if err := json.NewEncoder(conn).Encode(req); err != nil {
		return false
	}
	var resp galleryCtlResp
	if err := json.NewDecoder(conn).Decode(&resp); err != nil {
		return false
	}
	return resp.OK
}

// publishGalleryCursor sends a best-effort ghost cursor / activity update to
// a running swiftpreview gallery so swarm workers appear live in the sidebar
// and animate across tiles as they compile, render, and audit.
func (st *state) publishGalleryCursor(explicitTile, tileID, agentID string, x, y float64, action, label string) bool {
	sock := st.gallerySocketPath(explicitTile)
	if sock == "" {
		return false
	}
	return sendGalleryCtl(sock, galleryCtlReq{
		Command: "cursor_update",
		Cursor: &galleryCursorPayload{
			AgentID:   resolveGalleryAgentID(agentID),
			TileID:    tileID,
			X:         x,
			Y:         y,
			Action:    action,
			Label:     label,
			UpdatedAt: time.Now().UTC(),
		},
	})
}

// publishGalleryTile sends a best-effort tile_upsert command to a running
// swiftpreview gallery socket. It returns true if the gallery acknowledged
// the update.
func (st *state) publishGalleryTile(explicitTile string, tile galleryTilePayload) bool {
	sock := st.gallerySocketPath(explicitTile)
	if sock == "" {
		return false
	}
	if tile.TileID == "" {
		tile.TileID = defaultGalleryTileID(explicitTile, tile.File, tile.Component)
	}
	tile.AgentID = resolveGalleryAgentID(tile.AgentID)
	if tile.UpdatedAt.IsZero() {
		tile.UpdatedAt = time.Now().UTC()
	}
	return sendGalleryCtl(sock, galleryCtlReq{
		Command: "tile_upsert",
		Tile:    &tile,
	})
}
