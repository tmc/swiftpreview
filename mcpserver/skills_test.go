//go:build darwin && arm64

package mcpserver

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"testing"
	"time"

	"github.com/modelcontextprotocol/go-sdk/jsonrpc"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/skills"
)

// rawCall sends one JSON-RPC request over conn and returns its response.
func rawCall(t *testing.T, conn mcp.Connection, id int64, method string, params any) *jsonrpc.Response {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	reqID, err := jsonrpc.MakeID(float64(id))
	if err != nil {
		t.Fatal(err)
	}
	raw, err := json.Marshal(params)
	if err != nil {
		t.Fatal(err)
	}
	if err := conn.Write(ctx, &jsonrpc.Request{ID: reqID, Method: method, Params: raw}); err != nil {
		t.Fatalf("write %s: %v", method, err)
	}
	for {
		msg, err := conn.Read(ctx)
		if err != nil {
			t.Fatalf("read %s response: %v", method, err)
		}
		if resp, ok := msg.(*jsonrpc.Response); ok && resp.ID == reqID {
			return resp
		}
	}
}

func TestSkillsExtension(t *testing.T) {
	ctx := context.Background()
	srv := NewServer(Options{CacheDir: t.TempDir(), RenderOnMain: testDispatcher.Dispatch})
	serverTransport, clientTransport := mcp.NewInMemoryTransports()
	ss, err := srv.Connect(ctx, SkillsTransport(serverTransport), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ss.Close()
	conn, err := clientTransport.Connect(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()

	initResp := rawCall(t, conn, 1, "initialize", map[string]any{
		"protocolVersion": "2025-06-18",
		"capabilities":    map[string]any{},
		"clientInfo":      map[string]any{"name": "raw", "version": "0"},
	})
	if initResp.Error != nil {
		t.Fatalf("initialize: %v", initResp.Error)
	}
	var ir struct {
		Capabilities struct {
			Extensions map[string]any `json:"extensions"`
		} `json:"capabilities"`
	}
	if err := json.Unmarshal(initResp.Result, &ir); err != nil {
		t.Fatal(err)
	}
	if _, ok := ir.Capabilities.Extensions[skillsExtension]; !ok {
		t.Errorf("initialize capabilities do not declare %s: %s", skillsExtension, initResp.Result)
	}
	if err := conn.Write(ctx, &jsonrpc.Request{Method: "notifications/initialized", Params: json.RawMessage("{}")}); err != nil {
		t.Fatal(err)
	}

	resp := rawCall(t, conn, 1, "skills/list", map[string]any{})
	if resp.Error != nil {
		t.Fatalf("skills/list: %v", resp.Error)
	}
	var list skillsListResult
	if err := json.Unmarshal(resp.Result, &list); err != nil {
		t.Fatal(err)
	}
	if list.ResultType != "complete" || list.CacheScope != "public" || list.TTLMs <= 0 {
		t.Errorf("skills/list envelope = %+v", list)
	}
	catalog := skills.Catalog()
	if len(list.Skills) != len(catalog) {
		t.Fatalf("skills/list returned %d skills, want %d", len(list.Skills), len(catalog))
	}
	for i, e := range list.Skills {
		sk := catalog[i]
		if e.URI != "skill://"+sk.Name+"/SKILL.md" {
			t.Errorf("skill %d URI = %q", i, e.URI)
		}
		if e.Frontmatter["name"] != sk.Name || e.Frontmatter["description"] == "" {
			t.Errorf("%s: frontmatter = %v", sk.Name, e.Frontmatter)
		}
		if len(e.Resources) == 0 || e.Resources[0].URI != e.URI {
			t.Fatalf("%s: manifest does not start with SKILL.md: %+v", sk.Name, e.Resources)
		}
		// Each digest must match the bytes resources/read serves.
		for _, f := range e.Resources {
			read := rawCall(t, conn, 2, "resources/read", map[string]any{"uri": f.URI})
			if read.Error != nil {
				t.Fatalf("resources/read %s: %v", f.URI, read.Error)
			}
			var rr mcp.ReadResourceResult
			if err := json.Unmarshal(read.Result, &rr); err != nil || len(rr.Contents) != 1 {
				t.Fatalf("resources/read %s: %v %s", f.URI, err, read.Result)
			}
			sum := sha256.Sum256([]byte(rr.Contents[0].Text))
			if got := "sha256:" + hex.EncodeToString(sum[:]); got != f.Digest || len(rr.Contents[0].Text) != f.Size {
				t.Errorf("%s: digest/size %s/%d, served %s/%d", f.URI, f.Digest, f.Size, got, len(rr.Contents[0].Text))
			}
		}
	}

	tests := []struct {
		name     string
		params   any
		wantCode int64
	}{
		{"known", map[string]any{"uri": "skill://preview-rules/SKILL.md"}, 0},
		{"unknown", map[string]any{"uri": "skill://nope/SKILL.md"}, -32602},
		{"missing uri", map[string]any{}, -32602},
	}
	for i, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			resp := rawCall(t, conn, int64(10+i), "skills/get", tt.params)
			if tt.wantCode != 0 {
				werr, ok := resp.Error.(*jsonrpc.Error)
				if !ok || werr.Code != tt.wantCode {
					t.Fatalf("error = %v, want code %d", resp.Error, tt.wantCode)
				}
				return
			}
			if resp.Error != nil {
				t.Fatal(resp.Error)
			}
			var got skillsGetResult
			if err := json.Unmarshal(resp.Result, &got); err != nil {
				t.Fatal(err)
			}
			if got.ResultType != "complete" || got.Skill.URI != "skill://preview-rules/SKILL.md" {
				t.Errorf("skills/get = %+v", got)
			}
		})
	}
}
