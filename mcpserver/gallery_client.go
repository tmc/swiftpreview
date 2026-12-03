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
	Arg     string                `json:"arg,omitempty"`
	Tile    *galleryTilePayload   `json:"tile,omitempty"`
	Cursor  *galleryCursorPayload `json:"cursor,omitempty"`
}

type galleryCtlResp struct {
	OK            bool   `json:"ok"`
	Error         string `json:"error,omitempty"`
	PID           int    `json:"pid,omitempty"`
	SelectedIndex int    `json:"selected_index,omitempty"`
	SelectedName  string `json:"selected_name,omitempty"`
	DarkMode      bool   `json:"dark_mode,omitempty"`
	TileID        string `json:"tile_id,omitempty"`
	TileAction    string `json:"tile_action,omitempty"`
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
	return stableGalleryTileID("", file, component)
}

// stableGalleryTileID formats a reorder-stable gallery tile ID of the form
// <prefix>-<file-stem>-<name-slug> (omitting empty or duplicated segments).
func stableGalleryTileID(prefix, file, name string) string {
	var parts []string
	addPart := func(raw string) {
		slug := sanitizeFilenamePortable(raw)
		if strings.TrimSpace(raw) == "" {
			return
		}
		if len(parts) > 0 && strings.EqualFold(parts[len(parts)-1], slug) {
			return
		}
		parts = append(parts, slug)
	}
	if p := strings.TrimSpace(prefix); p != "" && !strings.EqualFold(p, "none") {
		addPart(p)
	}
	if file != "" {
		stem := strings.TrimSuffix(filepath.Base(file), filepath.Ext(file))
		addPart(stem)
	}
	if strings.TrimSpace(name) != "" {
		addPart(name)
	}
	if len(parts) == 0 {
		return "preview"
	}
	return strings.Join(parts, "-")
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

func sendGalleryCtlResp(sock string, req galleryCtlReq) (galleryCtlResp, error) {
	// Generous timeouts: on a machine saturated by swift-frontend jobs the
	// gallery can take seconds to answer, and a short deadline reported
	// failure for upserts that had landed.
	conn, err := net.DialTimeout("unix", sock, 2*time.Second)
	if err != nil {
		return galleryCtlResp{}, err
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))

	if err := json.NewEncoder(conn).Encode(req); err != nil {
		return galleryCtlResp{}, err
	}
	var resp galleryCtlResp
	if err := json.NewDecoder(conn).Decode(&resp); err != nil {
		return galleryCtlResp{}, err
	}
	if !resp.OK {
		if resp.Error != "" {
			return resp, fmt.Errorf("%s", resp.Error)
		}
		return resp, fmt.Errorf("ctl command %q failed", req.Command)
	}
	return resp, nil
}

func sendGalleryCtl(sock string, req galleryCtlReq) bool {
	_, err := sendGalleryCtlResp(sock, req)
	return err == nil
}

// findLiveCtlTarget locates a running swiftpreview show or gallery window
// socket and verifies it responds to a status probe.
func (st *state) findLiveCtlTarget(explicitSock string) (sock string, isGallery bool, status galleryCtlResp, ok bool) {
	type candidate struct {
		path      string
		isGallery bool
	}
	var cands []candidate
	add := func(p string, gal bool) {
		p = strings.TrimSpace(p)
		if p == "" {
			return
		}
		for _, c := range cands {
			if c.path == p {
				return
			}
		}
		cands = append(cands, candidate{path: p, isGallery: gal})
	}

	if explicitSock != "" {
		isGal := strings.Contains(strings.ToLower(filepath.Base(explicitSock)), "gallery")
		add(explicitSock, isGal)
	}
	if st.opts.CtlSocket != "" {
		add(st.opts.CtlSocket, false)
	}
	if s := strings.TrimSpace(st.opts.GallerySocket); s != "" {
		add(s, true)
	}
	add(filepath.Join(os.TempDir(), "swiftpreview-ctl-latest.sock"), false)
	if galSock := st.gallerySocketPath(""); galSock != "" {
		add(galSock, true)
	}

	for _, c := range cands {
		if _, err := os.Stat(c.path); err != nil {
			continue
		}
		resp, err := sendGalleryCtlResp(c.path, galleryCtlReq{Command: "status"})
		if err != nil {
			continue
		}
		// Resolve symlinks (e.g. swiftpreview-ctl-latest.sock) so the caller
		// sees the concrete socket path of the owning process.
		resolved := c.path
		if target, rErr := filepath.EvalSymlinks(c.path); rErr == nil && target != "" {
			resolved = target
		}
		isGal := c.isGallery || strings.Contains(strings.ToLower(filepath.Base(resolved)), "gallery")
		return resolved, isGal, resp, true
	}
	return "", false, galleryCtlResp{}, false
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
