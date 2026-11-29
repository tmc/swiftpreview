//go:build darwin && arm64

package mcpserver

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
	ui "github.com/tmc/swiftui"
)

const humanSelectionResourceURI = "preview://live/human-selection"

// HumanAnnotation mirrors the on-disk annotation written by swiftpreview's
// live window and multi-agent gallery when a human clicks or marquee-selects
// a region and leaves a note.
type HumanAnnotation struct {
	ID          string                `json:"id"`
	CreatedAt   time.Time             `json:"created_at"`
	PreviewName string                `json:"preview_name"`
	TileID      string                `json:"tile_id,omitempty"`
	File        string                `json:"file,omitempty"`
	Rect        [4]float64            `json:"rect"`
	Note        string                `json:"note"`
	CropPNGPath string                `json:"crop_png_path,omitempty"`
	HitNode     *ui.AccessibilityNode `json:"hit_node,omitempty"`
}

// HumanSelectionPayload is returned by the preview://live/human-selection
// MCP resource.
type HumanSelectionPayload struct {
	Count       int               `json:"count"`
	Latest      *HumanAnnotation  `json:"latest,omitempty"`
	Annotations []HumanAnnotation `json:"annotations,omitempty"`
	Path        string            `json:"path"`
}

func (st *state) annotationsPath() string {
	if p := strings.TrimSpace(st.opts.AnnotationsPath); p != "" {
		return p
	}
	if p := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_ANNOTATIONS")); p != "" {
		return p
	}
	return filepath.Join(os.TempDir(), "swiftpreview-annotations.json")
}

func readAnnotationsFile(path string) ([]HumanAnnotation, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil, nil
		}
		return nil, err
	}
	trimmed := strings.TrimSpace(string(data))
	if trimmed == "" {
		return nil, nil
	}
	var items []HumanAnnotation
	if err := json.Unmarshal([]byte(trimmed), &items); err != nil {
		// Also tolerate a single object written directly.
		var single HumanAnnotation
		if sErr := json.Unmarshal([]byte(trimmed), &single); sErr == nil && (single.ID != "" || single.Note != "" || single.PreviewName != "") {
			return []HumanAnnotation{single}, nil
		}
		return nil, err
	}
	return items, nil
}

func (st *state) registerAnnotationResource(s *mcp.Server) {
	s.AddResource(&mcp.Resource{
		URI:         humanSelectionResourceURI,
		Name:        "human-selection",
		Title:       "Live Human Selection & Annotations",
		Description: "Latest human click/marquee selection, accessibility HitNode, 2x red-bordered crop PNG path, and note from swiftpreview gallery or live window.",
		MIMEType:    "application/json",
	}, func(_ context.Context, _ *mcp.ReadResourceRequest) (*mcp.ReadResourceResult, error) {
		path := st.annotationsPath()
		items, err := readAnnotationsFile(path)
		if err != nil {
			return nil, err
		}
		payload := HumanSelectionPayload{
			Count:       len(items),
			Annotations: items,
			Path:        path,
		}
		if len(items) > 0 {
			latest := items[len(items)-1]
			payload.Latest = &latest
		}
		data, err := json.MarshalIndent(payload, "", "  ")
		if err != nil {
			return nil, err
		}
		return &mcp.ReadResourceResult{
			Contents: []*mcp.ResourceContents{{
				URI:      humanSelectionResourceURI,
				MIMEType: "application/json",
				Text:     string(data),
			}},
		}, nil
	})
}
