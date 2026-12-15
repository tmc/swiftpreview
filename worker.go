//go:build darwin && arm64

package main

import (
	"bufio"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/tmc/swiftpreview/mcpserver"
	ui "github.com/tmc/swiftui"
	"github.com/tmc/swiftui/preview"
)

const defaultWorkerMaxDylibs = 16

type workerAction struct {
	Kind       string  `json:"kind"`
	Label      string  `json:"label,omitempty"`
	X          float64 `json:"x,omitempty"`
	Y          float64 `json:"y,omitempty"`
	ToX        float64 `json:"to_x,omitempty"`
	ToY        float64 `json:"to_y,omitempty"`
	DurationMS int64   `json:"duration_ms,omitempty"`
	OutPath    string  `json:"out_path,omitempty"`
}

type workerRequest struct {
	Op                       string         `json:"op"`
	DylibPath                string         `json:"dylib_path,omitempty"`
	Index                    int            `json:"index,omitempty"`
	OutPath                  string         `json:"out_path,omitempty"`
	Width                    float64        `json:"width,omitempty"`
	Height                   float64        `json:"height,omitempty"`
	Scale                    float64        `json:"scale,omitempty"`
	Fit                      bool           `json:"fit,omitempty"`
	ColorScheme              string         `json:"color_scheme,omitempty"`
	Renderer                 string         `json:"renderer,omitempty"`
	ColorSpace               string         `json:"color_space,omitempty"`
	WaitMS                   int64          `json:"wait_ms,omitempty"`
	FramesMS                 []int64        `json:"frames_ms,omitempty"`
	Actions                  []workerAction `json:"actions,omitempty"`
	IncludeAccessibilityTree bool           `json:"include_accessibility_tree,omitempty"`
	IncludeViewHierarchy     bool           `json:"include_view_hierarchy,omitempty"`
	AccessibilityMode        bool           `json:"accessibility_mode,omitempty"`
	ProfileGraph             bool           `json:"profile_graph,omitempty"`
	CaptureMode              string         `json:"capture_mode,omitempty"`
	IncludeWindowChrome      bool           `json:"include_window_chrome,omitempty"`
	SettleMS                 int64          `json:"settle_ms,omitempty"`
	DisableAnimations        bool           `json:"disable_animations,omitempty"`
	InactiveWindow           bool           `json:"inactive_window,omitempty"`
	TransparentBackground    bool           `json:"transparent_background,omitempty"`
}

type workerFrameResult struct {
	OffsetMS           int64                  `json:"offset_ms,omitempty"`
	RequestedOffsetMS  int64                  `json:"requested_offset_ms,omitempty"`
	ActualOffsetMS     int64                  `json:"actual_offset_ms,omitempty"`
	Settled            bool                   `json:"settled,omitempty"`
	PNGPath            string                 `json:"png_path"`
	Width              float64                `json:"width"`
	Height             float64                `json:"height"`
	FittingWidth       float64                `json:"fitting_width,omitempty"`
	FittingHeight      float64                `json:"fitting_height,omitempty"`
	PixelWidth         int                    `json:"pixel_width,omitempty"`
	PixelHeight        int                    `json:"pixel_height,omitempty"`
	ColorSpace         string                 `json:"color_space,omitempty"`
	AccessibilityTree  string                 `json:"accessibility_tree,omitempty"`
	AccessibilityNodes []ui.AccessibilityNode `json:"accessibility_nodes,omitempty"`
	ViewHierarchy      string                 `json:"view_hierarchy,omitempty"`
	GraphProfile       *ui.GraphProfile       `json:"graph_profile,omitempty"`
}

type workerResponse struct {
	OK                 bool                    `json:"ok"`
	Error              string                  `json:"error,omitempty"`
	Scheme             string                  `json:"scheme,omitempty"`
	Width              float64                 `json:"width,omitempty"`
	Height             float64                 `json:"height,omitempty"`
	FittingWidth       float64                 `json:"fitting_width,omitempty"`
	FittingHeight      float64                 `json:"fitting_height,omitempty"`
	PixelWidth         int                     `json:"pixel_width,omitempty"`
	PixelHeight        int                     `json:"pixel_height,omitempty"`
	ColorSpace         string                  `json:"color_space,omitempty"`
	Settled            bool                    `json:"settled,omitempty"`
	AccessibilityTree  string                  `json:"accessibility_tree,omitempty"`
	AccessibilityNodes []ui.AccessibilityNode  `json:"accessibility_nodes,omitempty"`
	ViewHierarchy      string                  `json:"view_hierarchy,omitempty"`
	GraphProfile       *ui.GraphProfile        `json:"graph_profile,omitempty"`
	Frames             []workerFrameResult     `json:"frames,omitempty"`
	Previews           []mcpserver.PreviewInfo `json:"previews,omitempty"`
	LoadedDylibs       int                     `json:"loaded_dylibs,omitempty"`
	Recycle            bool                    `json:"recycle,omitempty"`
}

// runWorker runs a persistent crash-isolated NDJSON render worker inside
// ui.Main so AppKit and SwiftUI stay warm across repeated render requests.
func runWorker(args []string) error {
	fs := flag.NewFlagSet("_worker", flag.ContinueOnError)
	maxDylibs := fs.Int("max-dylibs", defaultWorkerMaxDylibs, "signal worker recycle after this many unique dylibs are loaded (0 = unlimited)")
	_ = fs.Parse(args)

	var retErr error
	ui.Main(func() {
		retErr = runWorkerLoop(os.Stdin, stdout, preview.LoadDylib, *maxDylibs)
	})
	return retErr
}

func runWorkerLoop(in io.Reader, out io.Writer, loader func(string) (*preview.Bundle, error), maxDylibs int) error {
	bundles := make(map[string]*preview.Bundle)
	loadBundle := func(dylibPath string) (*preview.Bundle, error) {
		if dylibPath == "" {
			return nil, fmt.Errorf("dylib_path is required")
		}
		if b, ok := bundles[dylibPath]; ok {
			return b, nil
		}
		b, err := loader(dylibPath)
		if err != nil {
			return nil, err
		}
		bundles[dylibPath] = b
		return b, nil
	}

	enc := json.NewEncoder(out)
	scanner := bufio.NewScanner(in)
	scanner.Buffer(make([]byte, 64*1024), 16*1024*1024)

	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		var req workerRequest
		if err := json.Unmarshal([]byte(line), &req); err != nil {
			_ = enc.Encode(workerResponse{OK: false, Error: fmt.Sprintf("decode request: %v", err)})
			continue
		}
		if req.Op == "quit" {
			_ = enc.Encode(workerResponse{OK: true, LoadedDylibs: len(bundles)})
			return nil
		}
		resp := handleWorkerRequest(req, loadBundle)
		resp.LoadedDylibs = len(bundles)
		if maxDylibs > 0 && len(bundles) >= maxDylibs {
			resp.Recycle = true
		}
		if err := enc.Encode(resp); err != nil {
			return err
		}
	}
	return scanner.Err()
}

func handleWorkerRequest(req workerRequest, loadBundle func(string) (*preview.Bundle, error)) workerResponse {
	switch req.Op {
	case "ping":
		return workerResponse{OK: true}

	case "list":
		b, err := loadBundle(req.DylibPath)
		if err != nil {
			return workerResponse{OK: false, Error: err.Error()}
		}
		entries := b.Entries()
		previews := make([]mcpserver.PreviewInfo, 0, len(entries))
		for i, e := range entries {
			previews = append(previews, mcpserver.PreviewInfo{
				Index:    i,
				Name:     e.Name,
				Location: e.Location(),
				FileID:   e.FileID,
				Line:     e.Line,
			})
		}
		return workerResponse{OK: true, Previews: previews}

	case "render", "frames", "pdf", "actions":
		b, err := loadBundle(req.DylibPath)
		if err != nil {
			return workerResponse{OK: false, Error: err.Error()}
		}
		entries := b.Entries()
		if req.Index < 0 || req.Index >= len(entries) {
			return workerResponse{
				OK:    false,
				Error: fmt.Sprintf("preview index %d out of range (0..%d)", req.Index, len(entries)-1),
			}
		}

		schemeName, scheme, dark := resolveRenderScheme(req.ColorScheme, entries[req.Index].PreferredColorScheme)
		renderer := strings.ToLower(strings.TrimSpace(req.Renderer))
		if renderer == "" {
			renderer = "hosting"
		}
		colorSpace, err := normalizeColorSpace(req.ColorSpace)
		if err != nil {
			return workerResponse{OK: false, Error: err.Error()}
		}
		scale := req.Scale
		if scale <= 0 {
			scale = 2
		}
		renderOpts := ui.RenderOptions{
			Width:                    req.Width,
			Height:                   req.Height,
			Scale:                    scale,
			Fit:                      req.Fit,
			ColorSpace:               colorSpace,
			Wait:                     time.Duration(req.WaitMS) * time.Millisecond,
			Dark:                     dark,
			IncludeAccessibilityTree: req.IncludeAccessibilityTree,
			IncludeViewHierarchy:     req.IncludeViewHierarchy,
			AccessibilityMode:        req.AccessibilityMode,
			ProfileGraph:             req.ProfileGraph,
			CaptureMode:              req.CaptureMode,
			IncludeWindowChrome:      req.IncludeWindowChrome,
			Settle:                   time.Duration(req.SettleMS) * time.Millisecond,
			DisableAnimations:        req.DisableAnimations,
			InactiveWindow:           req.InactiveWindow,
			TransparentBackground:    req.TransparentBackground,
		}
		view := entries[req.Index].View().ColorScheme(scheme)

		switch req.Op {
		case "pdf":
			if req.OutPath == "" {
				return workerResponse{OK: false, Error: "out_path is required for pdf"}
			}
			res, err := ui.RenderHostingPDF(req.OutPath, view, renderOpts)
			if err != nil {
				return workerResponse{OK: false, Error: err.Error()}
			}
			resp := workerResponseFromRenderResult(res)
			resp.Scheme = schemeName
			return resp

		case "frames":
			if req.OutPath == "" {
				return workerResponse{OK: false, Error: "out_path is required for frames"}
			}
			if len(req.FramesMS) == 0 {
				return workerResponse{OK: false, Error: "frames_ms is required for frames"}
			}
			offsets := make([]time.Duration, len(req.FramesMS))
			framePaths := make([]string, len(req.FramesMS))
			for i, ms := range req.FramesMS {
				offsets[i] = time.Duration(ms) * time.Millisecond
				framePaths[i] = frameOutputPath(req.OutPath, filepath.Dir(req.OutPath), req.Index, "", i)
			}
			fRes, err := ui.RenderHostingFrames(view, renderOpts, offsets, framePaths)
			if err != nil {
				return workerResponse{OK: false, Error: err.Error()}
			}
			resp := workerResponse{
				OK:     true,
				Scheme: schemeName,
				Frames: make([]workerFrameResult, 0, len(fRes)),
			}
			for i, fr := range fRes {
				reqMS := fr.RequestedOffset.Milliseconds()
				if reqMS == 0 && req.FramesMS[i] != 0 {
					reqMS = req.FramesMS[i]
				}
				resp.Frames = append(resp.Frames, workerFrameResult{
					OffsetMS:           req.FramesMS[i],
					RequestedOffsetMS:  reqMS,
					ActualOffsetMS:     fr.ActualOffset.Milliseconds(),
					Settled:            fr.Settled,
					PNGPath:            framePaths[i],
					Width:              fr.Width,
					Height:             fr.Height,
					FittingWidth:       fr.FittingWidth,
					FittingHeight:      fr.FittingHeight,
					PixelWidth:         fr.PixelWidth,
					PixelHeight:        fr.PixelHeight,
					ColorSpace:         fr.ColorSpace,
					AccessibilityTree:  fr.AccessibilityTree,
					AccessibilityNodes: fr.AccessibilityNodes,
					ViewHierarchy:      fr.ViewHierarchy,
					GraphProfile:       fr.GraphProfile,
				})
			}
			if len(resp.Frames) > 0 {
				first := resp.Frames[0]
				resp.Width = first.Width
				resp.Height = first.Height
				resp.FittingWidth = first.FittingWidth
				resp.FittingHeight = first.FittingHeight
				resp.PixelWidth = first.PixelWidth
				resp.PixelHeight = first.PixelHeight
				resp.ColorSpace = first.ColorSpace
				resp.Settled = first.Settled
				resp.AccessibilityTree = first.AccessibilityTree
				resp.AccessibilityNodes = first.AccessibilityNodes
				resp.ViewHierarchy = first.ViewHierarchy
				resp.GraphProfile = first.GraphProfile
			}
			return resp

		case "actions":
			if len(req.Actions) == 0 {
				return workerResponse{OK: false, Error: "actions is required for actions op"}
			}
			uiActions := make([]ui.PreviewAction, len(req.Actions))
			var snapPaths []string
			snapIdx := 0
			for i, a := range req.Actions {
				outP := a.OutPath
				if strings.EqualFold(a.Kind, "snapshot") {
					if outP == "" && req.OutPath != "" {
						outP = frameOutputPath(req.OutPath, filepath.Dir(req.OutPath), req.Index, "", snapIdx)
					}
					snapIdx++
					snapPaths = append(snapPaths, outP)
				}
				uiActions[i] = ui.PreviewAction{
					Kind:     a.Kind,
					Label:    a.Label,
					X:        a.X,
					Y:        a.Y,
					ToX:      a.ToX,
					ToY:      a.ToY,
					Duration: time.Duration(a.DurationMS) * time.Millisecond,
					OutPath:  outP,
				}
			}
			aRes, err := ui.RenderHostingActions(view, renderOpts, uiActions)
			if err != nil {
				return workerResponse{OK: false, Error: err.Error()}
			}
			resp := workerResponse{
				OK:     true,
				Scheme: schemeName,
				Frames: make([]workerFrameResult, 0, len(aRes)),
			}
			for i, fr := range aRes {
				p := ""
				if i < len(snapPaths) {
					p = snapPaths[i]
				}
				resp.Frames = append(resp.Frames, workerFrameResult{
					PNGPath:            p,
					Width:              fr.Width,
					Height:             fr.Height,
					FittingWidth:       fr.FittingWidth,
					FittingHeight:      fr.FittingHeight,
					PixelWidth:         fr.PixelWidth,
					PixelHeight:        fr.PixelHeight,
					ColorSpace:         fr.ColorSpace,
					Settled:            fr.Settled,
					AccessibilityTree:  fr.AccessibilityTree,
					AccessibilityNodes: fr.AccessibilityNodes,
					ViewHierarchy:      fr.ViewHierarchy,
					GraphProfile:       fr.GraphProfile,
				})
			}
			if len(resp.Frames) > 0 {
				first := resp.Frames[0]
				resp.Width = first.Width
				resp.Height = first.Height
				resp.FittingWidth = first.FittingWidth
				resp.FittingHeight = first.FittingHeight
				resp.PixelWidth = first.PixelWidth
				resp.PixelHeight = first.PixelHeight
				resp.ColorSpace = first.ColorSpace
				resp.Settled = first.Settled
				resp.AccessibilityTree = first.AccessibilityTree
				resp.AccessibilityNodes = first.AccessibilityNodes
				resp.ViewHierarchy = first.ViewHierarchy
				resp.GraphProfile = first.GraphProfile
			}
			return resp

		default: // "render"
			if req.OutPath == "" {
				return workerResponse{OK: false, Error: "out_path is required for render"}
			}
			if renderer == "hosting" {
				res, err := ui.RenderHostingPNG(req.OutPath, view, renderOpts)
				if err != nil {
					return workerResponse{OK: false, Error: err.Error()}
				}
				resp := workerResponseFromRenderResult(res)
				resp.Scheme = schemeName
				return resp
			}
			w := req.Width
			if w <= 0 {
				w = 640
			}
			h := req.Height
			if h <= 0 {
				h = 480
			}
			if err := ui.RenderPNG(req.OutPath, view, w, h, scale); err != nil {
				return workerResponse{OK: false, Error: err.Error()}
			}
			return workerResponse{
				OK:          true,
				Scheme:      schemeName,
				Width:       w,
				Height:      h,
				PixelWidth:  int(w * scale),
				PixelHeight: int(h * scale),
				ColorSpace:  "srgb",
			}
		}

	default:
		return workerResponse{OK: false, Error: fmt.Sprintf("unknown worker op %q", req.Op)}
	}
}

func workerResponseFromRenderResult(res ui.RenderResult) workerResponse {
	return workerResponse{
		OK:                 true,
		Width:              res.Width,
		Height:             res.Height,
		FittingWidth:       res.FittingWidth,
		FittingHeight:      res.FittingHeight,
		PixelWidth:         res.PixelWidth,
		PixelHeight:        res.PixelHeight,
		ColorSpace:         res.ColorSpace,
		Settled:            res.Settled,
		AccessibilityTree:  res.AccessibilityTree,
		AccessibilityNodes: res.AccessibilityNodes,
		ViewHierarchy:      res.ViewHierarchy,
		GraphProfile:       res.GraphProfile,
	}
}
