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

func (st *state) handleResourceSubscribe(_ context.Context, req *mcp.SubscribeRequest) error {
	if req == nil || req.Params == nil || req.Params.URI != humanSelectionResourceURI {
		return nil
	}
	st.annMu.Lock()
	defer st.annMu.Unlock()
	st.annSubscribers++
	if st.annWatchStop == nil {
		stop := make(chan struct{})
		st.annWatchStop = stop
		poll := st.annPollPeriod
		if poll <= 0 {
			poll = 500 * time.Millisecond
		}
		go st.watchAnnotationsFile(stop, poll)
	}
	return nil
}

func (st *state) handleResourceUnsubscribe(_ context.Context, req *mcp.UnsubscribeRequest) error {
	if req == nil || req.Params == nil || req.Params.URI != humanSelectionResourceURI {
		return nil
	}
	st.annMu.Lock()
	defer st.annMu.Unlock()
	if st.annSubscribers > 0 {
		st.annSubscribers--
	}
	if st.annSubscribers == 0 && st.annWatchStop != nil {
		close(st.annWatchStop)
		st.annWatchStop = nil
	}
	return nil
}

func (st *state) watchAnnotationsFile(stop <-chan struct{}, poll time.Duration) {
	path := st.annotationsPath()
	var lastMod time.Time
	var lastSize int64
	if fi, err := os.Stat(path); err == nil {
		lastMod = fi.ModTime()
		lastSize = fi.Size()
	}

	ticker := time.NewTicker(poll)
	defer ticker.Stop()

	for {
		select {
		case <-stop:
			return
		case <-ticker.C:
			fi, err := os.Stat(path)
			if err != nil {
				continue
			}
			if !fi.ModTime().Equal(lastMod) || fi.Size() != lastSize {
				lastMod = fi.ModTime()
				lastSize = fi.Size()
				if st.server != nil {
					_ = st.server.ResourceUpdated(context.Background(), &mcp.ResourceUpdatedNotificationParams{
						URI: humanSelectionResourceURI,
					})
				}
			}
		}
	}
}
