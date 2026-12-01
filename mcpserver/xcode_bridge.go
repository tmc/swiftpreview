//go:build darwin && arm64

package mcpserver

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

var (
	xcodeInitStepTimeout   = 15 * time.Second
	xcodeRenderStepTimeout = 75 * time.Second
)

func xcodeStepTimeout(envKey string, fallback time.Duration) time.Duration {
	if s := strings.TrimSpace(os.Getenv(envKey)); s != "" {
		if d, err := time.ParseDuration(s); err == nil && d > 0 {
			return d
		}
	}
	return fallback
}

// renderViaXcodeBridge invokes Xcode's native RenderPreview MCP tool via
// `xcrun mcpbridge` when the caller explicitly requests backend: "xcode".
func (st *state) renderViaXcodeBridge(ctx context.Context, args RenderPreviewInput) (*mcp.CallToolResult, RenderPreviewOutput, error) {
	if len(args.Files) == 0 {
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: at least one .swift file is required")
	}
	absFile, err := filepath.Abs(args.Files[0])
	if err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: resolve %q: %w", args.Files[0], err)
	}

	initTimeout := xcodeStepTimeout("SWIFTPREVIEW_XCODE_INIT_TIMEOUT", xcodeInitStepTimeout)
	renderTimeout := xcodeStepTimeout("SWIFTPREVIEW_XCODE_RENDER_TIMEOUT", xcodeRenderStepTimeout)
	callCtx, cancel := context.WithTimeout(ctx, initTimeout+renderTimeout+5*time.Second)
	defer cancel()

	bridgeExe := "xcrun"
	bridgeArgs := []string{"mcpbridge"}
	if custom := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_XCODE_MCPBRIDGE")); custom != "" {
		bridgeExe = custom
		bridgeArgs = nil
	}

	cmd := exec.CommandContext(callCtx, bridgeExe, bridgeArgs...)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: stdin pipe: %w", err)
	}
	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		_ = stdin.Close()
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: stdout pipe: %w", err)
	}
	var stderrBuf bytes.Buffer
	cmd.Stderr = &stderrBuf

	start := time.Now()
	if err := cmd.Start(); err != nil {
		_ = stdin.Close()
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: start xcrun mcpbridge: %w", err)
	}
	defer func() {
		_ = stdin.Close()
		if cmd.Process != nil {
			_ = cmd.Process.Kill()
		}
		_ = cmd.Wait()
	}()

	reader := bufio.NewReaderSize(stdoutPipe, 64*1024)

	send := func(msg any) error {
		b, mErr := json.Marshal(msg)
		if mErr != nil {
			return mErr
		}
		b = append(b, '\n')
		_, wErr := stdin.Write(b)
		return wErr
	}

	// 1. MCP initialize handshake (per-step timeout to catch Xcode permission stalls).
	if err := send(map[string]any{
		"jsonrpc": "2.0",
		"id":      1,
		"method":  "initialize",
		"params": map[string]any{
			"protocolVersion": "2024-11-05",
			"capabilities":    map[string]any{},
			"clientInfo":      map[string]any{"name": "swiftpreview", "version": "0.1.0"},
		},
	}); err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: initialize write: %w", err)
	}
	initCtx, cancelInit := context.WithTimeout(callCtx, initTimeout)
	_, err = readJSONRPCResponseWithContext(initCtx, reader, 1)
	cancelInit()
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: initialize timed out after %s — open Xcode and approve in Xcode if a permission dialog is waiting (or verify Xcode is running with a project open)", initTimeout)
		}
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: initialize failed (%w): %s", err, strings.TrimSpace(stderrBuf.String()))
	}

	_ = send(map[string]any{
		"jsonrpc": "2.0",
		"method":  "notifications/initialized",
	})

	// 2. Call Xcode's RenderPreview tool.
	toolArgs := map[string]any{
		"sourceFilePath": absFile,
	}
	if args.Index > 0 {
		toolArgs["previewDefinitionIndexInFile"] = args.Index
	}
	if args.ColorScheme != "" {
		toolArgs["colorScheme"] = args.ColorScheme
	}
	if args.Width > 0 {
		toolArgs["width"] = args.Width
	}
	if args.Height > 0 {
		toolArgs["height"] = args.Height
	}

	if err := send(map[string]any{
		"jsonrpc": "2.0",
		"id":      2,
		"method":  "tools/call",
		"params": map[string]any{
			"name":      "RenderPreview",
			"arguments": toolArgs,
		},
	}); err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: tools/call write: %w", err)
	}

	renderCtx, cancelRender := context.WithTimeout(callCtx, renderTimeout)
	rawResult, err := readJSONRPCResponseWithContext(renderCtx, reader, 2)
	cancelRender()
	if err != nil {
		if errors.Is(err, context.DeadlineExceeded) {
			return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: RenderPreview timed out after %s — check Xcode for a pending permission prompt (approve in Xcode) or build dialog", renderTimeout)
		}
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: RenderPreview failed (%w): %s", err, strings.TrimSpace(stderrBuf.String()))
	}
	renderMS := time.Since(start).Milliseconds()

	var callRes struct {
		Content []struct {
			Type     string `json:"type"`
			Text     string `json:"text,omitempty"`
			Data     string `json:"data,omitempty"`
			MIMEType string `json:"mimeType,omitempty"`
		} `json:"content"`
		IsError bool `json:"isError,omitempty"`
	}
	if err := json.Unmarshal(rawResult, &callRes); err != nil {
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: decode RenderPreview result: %w", err)
	}
	if callRes.IsError {
		var texts []string
		for _, c := range callRes.Content {
			if c.Text != "" {
				texts = append(texts, c.Text)
			}
		}
		return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: RenderPreview error: %s", strings.Join(texts, "; "))
	}

	var imgBytes []byte
	var mimeType string
	for _, c := range callRes.Content {
		if c.Type == "image" && c.Data != "" {
			if dec, dErr := base64.StdEncoding.DecodeString(c.Data); dErr == nil {
				imgBytes = dec
				mimeType = c.MIMEType
				if mimeType == "" {
					mimeType = "image/png"
				}
				break
			}
		}
	}

	outPath := args.OutPath
	if len(imgBytes) > 0 {
		if outPath == "" {
			f, err := os.CreateTemp("", "swiftpreview-xcode-*.png")
			if err != nil {
				return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: create temp png: %w", err)
			}
			outPath = f.Name()
			_ = f.Close()
		} else if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
			return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: mkdir: %w", err)
		}
		if err := os.WriteFile(outPath, imgBytes, 0o644); err != nil {
			return nil, RenderPreviewOutput{}, fmt.Errorf("backend=xcode: write png: %w", err)
		}
	}

	out := RenderPreviewOutput{
		Index:       args.Index,
		Name:        args.Name,
		Location:    absFile,
		PNGPath:     outPath,
		Width:       args.Width,
		Height:      args.Height,
		Scale:       args.Scale,
		ColorScheme: args.ColorScheme,
		RenderMS:    renderMS,
		Backend:     "xcode",
	}
	if out.Name == "" {
		out.Name = filepath.Base(absFile)
	}
	metaJSON, err := json.Marshal(out)
	if err != nil {
		return nil, RenderPreviewOutput{}, err
	}
	content := []mcp.Content{&mcp.TextContent{Text: string(metaJSON)}}
	if len(imgBytes) > 0 && strings.ToLower(strings.TrimSpace(args.ImagePolicy)) != "never" {
		content = append(content, &mcp.ImageContent{Data: imgBytes, MIMEType: mimeType})
	}
	return &mcp.CallToolResult{Content: content}, out, nil
}

func readJSONRPCResponseWithContext(ctx context.Context, r *bufio.Reader, wantID int) (json.RawMessage, error) {
	type res struct {
		raw json.RawMessage
		err error
	}
	ch := make(chan res, 1)
	go func() {
		raw, err := readJSONRPCResponse(r, wantID)
		ch <- res{raw: raw, err: err}
	}()
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case out := <-ch:
		return out.raw, out.err
	}
}

func readJSONRPCResponse(r *bufio.Reader, wantID int) (json.RawMessage, error) {
	for {
		line, err := r.ReadBytes('\n')
		if err != nil {
			return nil, err
		}
		line = bytes.TrimSpace(line)
		if len(line) == 0 {
			continue
		}
		var env struct {
			ID     json.RawMessage `json:"id"`
			Result json.RawMessage `json:"result"`
			Error  *struct {
				Code    int    `json:"code"`
				Message string `json:"message"`
			} `json:"error"`
		}
		if err := json.Unmarshal(line, &env); err != nil {
			continue
		}
		if len(env.ID) == 0 {
			continue // notification
		}
		var id int
		if err := json.Unmarshal(env.ID, &id); err != nil || id != wantID {
			continue
		}
		if env.Error != nil {
			return nil, fmt.Errorf("rpc error %d: %s", env.Error.Code, env.Error.Message)
		}
		return env.Result, nil
	}
}
