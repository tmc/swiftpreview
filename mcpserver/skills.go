//go:build darwin && arm64

package mcpserver

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"strings"

	"github.com/modelcontextprotocol/go-sdk/jsonrpc"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	"github.com/tmc/swiftpreview/skills"
)

// skillsExtension is the MCP Skills extension identifier.
// See https://modelcontextprotocol.io/extensions/skills/overview.
const skillsExtension = "io.modelcontextprotocol/skills"

// skillsTTLMs is how long clients may cache skill listings.
// The skills are embedded in the binary, so they change only on upgrade.
const skillsTTLMs = 60 * 60 * 1000

// skillURI returns the skill:// URI of file within the named skill.
func skillURI(name, file string) string {
	return "skill://" + name + "/" + file
}

func skillPromptName(name string) string {
	return strings.ReplaceAll(name, "-", "_")
}

// registerSkills exposes every embedded skill as an MCP prompt, as
// skill:// resources (one per file), and through the list_skills and
// get_skill tools, for clients without the Skills extension.
func (st *state) registerSkills(s *mcp.Server) {
	for _, sk := range skills.Catalog() {
		s.AddPrompt(&mcp.Prompt{
			Name:        skillPromptName(sk.Name),
			Title:       sk.Name,
			Description: sk.Description,
		}, func(context.Context, *mcp.GetPromptRequest) (*mcp.GetPromptResult, error) {
			content, err := skills.Read(sk.Name)
			if err != nil {
				return nil, err
			}
			return &mcp.GetPromptResult{
				Description: sk.Description,
				Messages: []*mcp.PromptMessage{{
					Role:    "user",
					Content: &mcp.TextContent{Text: content},
				}},
			}, nil
		})

		for _, file := range sk.Files {
			uri := skillURI(sk.Name, file)
			name := sk.Name + "/" + file
			if file == "SKILL.md" {
				name = sk.Name
			}
			s.AddResource(&mcp.Resource{
				URI:         uri,
				Name:        name,
				Description: sk.Description,
				MIMEType:    "text/markdown",
			}, func(_ context.Context, req *mcp.ReadResourceRequest) (*mcp.ReadResourceResult, error) {
				// Serve the exact embedded bytes: skills/list
				// digests are computed over them.
				data, err := skills.ReadFile(sk.Name, file)
				if err != nil {
					return nil, mcp.ResourceNotFoundError(req.Params.URI)
				}
				return &mcp.ReadResourceResult{
					Contents: []*mcp.ResourceContents{{
						URI:      uri,
						MIMEType: "text/markdown",
						Text:     string(data),
					}},
				}, nil
			})
		}
	}

	st.registerSkillTools(s)
}

// SkillInfo describes an embedded skill exposed by list_skills.
type SkillInfo struct {
	Name        string `json:"name"`
	PromptName  string `json:"prompt_name"`
	URI         string `json:"uri"`
	Description string `json:"description"`
}

// ListSkillsOutput is the structured output of list_skills.
type ListSkillsOutput struct {
	Skills []SkillInfo `json:"skills"`
}

// GetSkillInput is the input schema for get_skill.
type GetSkillInput struct {
	Name string `json:"name" jsonschema:"Skill name (e.g. preview-rules or preview_rules)"`
}

// GetSkillOutput is the structured output of get_skill.
type GetSkillOutput struct {
	Name        string `json:"name"`
	PromptName  string `json:"prompt_name"`
	URI         string `json:"uri"`
	Description string `json:"description"`
	Content     string `json:"content"`
}

func (st *state) registerSkillTools(s *mcp.Server) {
	mcp.AddTool(s, &mcp.Tool{
		Name:        "list_skills",
		Title:       "List Skills",
		Description: "List all baked-in SwiftUI preview, Swift, and Swift Charts skill guides (plus exported Xcode skills when -xcode-skills is enabled).",
	}, func(context.Context, *mcp.CallToolRequest, struct{}) (*mcp.CallToolResult, ListSkillsOutput, error) {
		catalog := skills.Catalog()
		ext := defaultXcodeSkills.catalog()
		out := ListSkillsOutput{Skills: make([]SkillInfo, 0, len(catalog)+len(ext))}
		seen := make(map[string]bool, len(catalog))
		for _, sk := range catalog {
			seen[sk.Name] = true
			out.Skills = append(out.Skills, SkillInfo{
				Name:        sk.Name,
				PromptName:  skillPromptName(sk.Name),
				URI:         skillURI(sk.Name, "SKILL.md"),
				Description: sk.Description,
			})
		}
		for _, sk := range ext {
			if seen[sk.Name] {
				continue
			}
			out.Skills = append(out.Skills, SkillInfo{
				Name:        sk.Name,
				PromptName:  skillPromptName(sk.Name),
				URI:         skillURI(sk.Name, "SKILL.md"),
				Description: sk.Description,
			})
		}
		return nil, out, nil
	})

	mcp.AddTool(s, &mcp.Tool{
		Name:        "get_skill",
		Title:       "Get Skill",
		Description: "Read the full markdown contents of a baked-in or Xcode-exported skill by name.",
	}, func(_ context.Context, _ *mcp.CallToolRequest, args GetSkillInput) (*mcp.CallToolResult, GetSkillOutput, error) {
		if sk, ok := skills.Lookup(args.Name); ok {
			content, err := skills.Read(sk.Name)
			if err != nil {
				return nil, GetSkillOutput{}, err
			}
			return nil, GetSkillOutput{
				Name:        sk.Name,
				PromptName:  skillPromptName(sk.Name),
				URI:         skillURI(sk.Name, "SKILL.md"),
				Description: sk.Description,
				Content:     content,
			}, nil
		}
		if sk, ok := defaultXcodeSkills.lookup(args.Name); ok {
			content, err := sk.readBody()
			if err != nil {
				return nil, GetSkillOutput{}, err
			}
			return nil, GetSkillOutput{
				Name:        sk.Name,
				PromptName:  skillPromptName(sk.Name),
				URI:         skillURI(sk.Name, "SKILL.md"),
				Description: sk.Description,
				Content:     content,
			}, nil
		}
		return nil, GetSkillOutput{}, fmt.Errorf("unknown skill %q", args.Name)
	})
}

// A skillEntry is one skill in a skills/list or skills/get result.
type skillEntry struct {
	URI         string            `json:"uri"`
	Frontmatter map[string]string `json:"frontmatter"`
	Resources   []skillFile       `json:"resources"`
}

// A skillFile is one entry of a skill's file manifest.
type skillFile struct {
	URI    string `json:"uri"`
	Digest string `json:"digest"`
	Size   int    `json:"size"`
}

func newSkillEntry(sk skills.Skill) (skillEntry, error) {
	e := skillEntry{
		URI:         skillURI(sk.Name, "SKILL.md"),
		Frontmatter: sk.Frontmatter,
	}
	for _, file := range sk.Files {
		data, err := skills.ReadFile(sk.Name, file)
		if err != nil {
			return skillEntry{}, err
		}
		sum := sha256.Sum256(data)
		e.Resources = append(e.Resources, skillFile{
			URI:    skillURI(sk.Name, file),
			Digest: "sha256:" + hex.EncodeToString(sum[:]),
			Size:   len(data),
		})
	}
	return e, nil
}

type skillsListResult struct {
	ResultType string       `json:"resultType"`
	Skills     []skillEntry `json:"skills"`
	TTLMs      int64        `json:"ttlMs"`
	CacheScope string       `json:"cacheScope"`
}

type skillsGetParams struct {
	URI string `json:"uri"`
}

type skillsGetResult struct {
	ResultType string     `json:"resultType"`
	Skill      skillEntry `json:"skill"`
	TTLMs      int64      `json:"ttlMs"`
	CacheScope string     `json:"cacheScope"`
}

// skillsList answers skills/list. Every skill fits in one page, so the
// request's cursor is ignored.
func skillsList() (any, error) {
	res := skillsListResult{
		ResultType: "complete",
		Skills:     []skillEntry{},
		TTLMs:      skillsTTLMs,
		CacheScope: "public",
	}
	seen := make(map[string]bool)
	for _, sk := range skills.Catalog() {
		seen[sk.Name] = true
		e, err := newSkillEntry(sk)
		if err != nil {
			return nil, &jsonrpc.Error{Code: -32603, Message: err.Error()}
		}
		res.Skills = append(res.Skills, e)
	}
	for _, sk := range defaultXcodeSkills.catalog() {
		if seen[sk.Name] {
			continue
		}
		e, err := sk.toEntry()
		if err != nil {
			continue
		}
		res.Skills = append(res.Skills, e)
	}
	return res, nil
}

// skillsGet answers skills/get.
func skillsGet(params json.RawMessage) (any, error) {
	var p skillsGetParams
	if err := json.Unmarshal(params, &p); err != nil || p.URI == "" {
		return nil, &jsonrpc.Error{Code: -32602, Message: "skills/get: uri is required"}
	}
	for _, sk := range skills.Catalog() {
		if skillURI(sk.Name, "SKILL.md") != p.URI {
			continue
		}
		e, err := newSkillEntry(sk)
		if err != nil {
			return nil, &jsonrpc.Error{Code: -32603, Message: err.Error()}
		}
		return skillsGetResult{
			ResultType: "complete",
			Skill:      e,
			TTLMs:      skillsTTLMs,
			CacheScope: "public",
		}, nil
	}
	for _, sk := range defaultXcodeSkills.catalog() {
		if skillURI(sk.Name, "SKILL.md") != p.URI {
			continue
		}
		e, err := sk.toEntry()
		if err != nil {
			return nil, &jsonrpc.Error{Code: -32603, Message: err.Error()}
		}
		return skillsGetResult{
			ResultType: "complete",
			Skill:      e,
			TTLMs:      skillsTTLMs,
			CacheScope: "public",
		}, nil
	}
	return nil, &jsonrpc.Error{Code: -32602, Message: fmt.Sprintf("skills/get: unknown skill %q", p.URI)}
}

// SkillsTransport returns a transport whose connections answer the
// skills/list and skills/get requests of the MCP Skills extension and pass
// every other message through to t.
//
// The go-sdk rejects methods it does not know before any middleware runs,
// so these requests must be served below the SDK. This works for
// message-oriented transports such as [mcp.StdioTransport] and
// [mcp.InMemoryTransport], but not for the streamable HTTP transport,
// which validates methods itself.
func SkillsTransport(t mcp.Transport) mcp.Transport {
	return skillsTransport{t}
}

type skillsTransport struct {
	mcp.Transport
}

func (t skillsTransport) Connect(ctx context.Context) (mcp.Connection, error) {
	c, err := t.Transport.Connect(ctx)
	if err != nil {
		if t.shouldLog() {
			LogLifecycleEvent("connect_error", err)
		}
		return nil, err
	}
	if t.shouldLog() {
		LogLifecycleEvent("connected", nil)
	}
	return skillsConn{Connection: c, logEvents: t.shouldLog()}, nil
}

func (t skillsTransport) shouldLog() bool {
	if env := strings.TrimSpace(os.Getenv("SWIFTPREVIEW_MCP_LOG")); env != "" {
		return !strings.EqualFold(env, "none")
	}
	// Avoid creating stray log files in $TMPDIR during in-memory unit tests.
	_, isInMem := t.Transport.(*mcp.InMemoryTransport)
	return !isInMem
}

type skillsConn struct {
	mcp.Connection
	logEvents bool
}

func (c skillsConn) Close() error {
	err := c.Connection.Close()
	if c.logEvents {
		LogLifecycleEvent("closed", err)
	}
	return err
}

func (c skillsConn) Read(ctx context.Context) (jsonrpc.Message, error) {
	for {
		msg, err := c.Connection.Read(ctx)
		if err != nil {
			if c.logEvents {
				LogLifecycleEvent("read_ended", err)
			}
			return nil, err
		}
		req, ok := msg.(*jsonrpc.Request)
		if !ok || !req.IsCall() {
			return msg, nil
		}
		var result any
		switch req.Method {
		case "skills/list":
			result, err = skillsList()
		case "skills/get":
			result, err = skillsGet(req.Params)
		default:
			return msg, nil
		}
		resp := &jsonrpc.Response{ID: req.ID, Error: err}
		if err == nil {
			if resp.Result, err = json.Marshal(result); err != nil {
				return nil, fmt.Errorf("marshal %s result: %w", req.Method, err)
			}
		}
		if err := c.Connection.Write(ctx, resp); err != nil {
			return nil, err
		}
	}
}
