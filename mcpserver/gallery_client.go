//go:build darwin && arm64

package mcpserver

import (
	"encoding/json"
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

type galleryCtlReq struct {
	Command string              `json:"command"`
	Tile    *galleryTilePayload `json:"tile,omitempty"`
}

type galleryCtlResp struct {
	OK    bool   `json:"ok"`
	Error string `json:"error,omitempty"`
}

func (st *state) gallerySocketPath(explicitTile string) string {
	if s := strings.TrimSpace(st.opts.GallerySocket); s != "" {
		return s
	}
	if s := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_GALLERY")); s != "" {
		return s
	}
	if strings.TrimSpace(explicitTile) != "" {
		gallerySock := filepath.Join(os.TempDir(), "swiftpreview-gallery-latest.sock")
		if _, err := os.Stat(gallerySock); err == nil {
			return gallerySock
		}
		return filepath.Join(os.TempDir(), "swiftpreview-ctl-latest.sock")
	}
	return ""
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
		tile.TileID = strings.TrimSpace(explicitTile)
	}
	if tile.TileID == "" {
		tile.TileID = sanitizeFilenamePortable(tile.Component)
	}
	if tile.AgentID == "" {
		tile.AgentID = strings.TrimSpace(os.Getenv("SWIFTPREVIEW_AGENT_ID"))
	}
	if tile.UpdatedAt.IsZero() {
		tile.UpdatedAt = time.Now().UTC()
	}

	conn, err := net.DialTimeout("unix", sock, 500*time.Millisecond)
	if err != nil {
		return false
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(2 * time.Second))

	if err := json.NewEncoder(conn).Encode(galleryCtlReq{
		Command: "tile_upsert",
		Tile:    &tile,
	}); err != nil {
		return false
	}
	var resp galleryCtlResp
	if err := json.NewDecoder(conn).Decode(&resp); err != nil {
		return false
	}
	return resp.OK
}
