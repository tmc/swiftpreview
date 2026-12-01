//go:build darwin && arm64

package mcpserver

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

const (
	defaultSnippetTimeoutSeconds = 15
	snippetCompileTimeout        = 60 * time.Second
)

// RunCodeSnippetInput is the input schema for run_code_snippet.
type RunCodeSnippetInput struct {
	Code            string   `json:"code" jsonschema:"Swift source code to compile and execute"`
	Imports         []string `json:"imports,omitempty" jsonschema:"Optional Swift module imports to prepend (Foundation is always imported)"`
	TimeoutSeconds  int      `json:"timeout_seconds,omitempty" jsonschema:"Execution timeout in seconds (default 15)"`
	ImplicitDynamic bool     `json:"implicit_dynamic,omitempty" jsonschema:"Pass -Xfrontend -enable-implicit-dynamic to swiftc (default false)"`
}

// RunCodeSnippetOutput is the structured output of run_code_snippet.
type RunCodeSnippetOutput struct {
	Stdout    string `json:"stdout"`
	Stderr    string `json:"stderr"`
	ExitCode  int    `json:"exit_code"`
	CompileMS int64  `json:"compile_ms"`
	RunMS     int64  `json:"run_ms"`
}

func (st *state) registerSnippetTool(s *mcp.Server) {
	mcp.AddTool(s, &mcp.Tool{
		Name:        "run_code_snippet",
		Title:       "Run Swift Code Snippet",
		Description: "Compile and run a standalone Swift snippet without Xcode, returning stdout, stderr, exit code, and timing.",
		Meta:        alwaysLoadMeta,
	}, func(ctx context.Context, _ *mcp.CallToolRequest, args RunCodeSnippetInput) (*mcp.CallToolResult, RunCodeSnippetOutput, error) {
		return st.handleRunCodeSnippet(ctx, args)
	})
}

func (st *state) handleRunCodeSnippet(ctx context.Context, args RunCodeSnippetInput) (*mcp.CallToolResult, RunCodeSnippetOutput, error) {
	if strings.TrimSpace(args.Code) == "" {
		return nil, RunCodeSnippetOutput{}, fmt.Errorf("code is required")
	}

	timeoutSec := args.TimeoutSeconds
	if timeoutSec <= 0 {
		timeoutSec = defaultSnippetTimeoutSeconds
	}

	tmpDir, err := os.MkdirTemp("", "swiftpreview-snippet-*")
	if err != nil {
		return nil, RunCodeSnippetOutput{}, fmt.Errorf("create snippet temp dir: %w", err)
	}
	defer func() { _ = os.RemoveAll(tmpDir) }()

	srcPath := filepath.Join(tmpDir, "main.swift")
	binPath := filepath.Join(tmpDir, "snippet")
	src := buildSnippetSource(args.Code, args.Imports)
	if err := os.WriteFile(srcPath, []byte(src), 0o600); err != nil {
		return nil, RunCodeSnippetOutput{}, fmt.Errorf("write snippet source: %w", err)
	}

	compileCtx, cancelCompile := context.WithTimeout(ctx, snippetCompileTimeout)
	defer cancelCompile()

	compileStart := time.Now()
	compileArgs := buildSnippetCompileArgs(binPath, srcPath, args.ImplicitDynamic)
	compileCmd := exec.CommandContext(compileCtx, "swiftc", compileArgs...)
	var compileOut, compileErr bytes.Buffer
	compileCmd.Stdout = &compileOut
	compileCmd.Stderr = &compileErr
	cErr := compileCmd.Run()
	compileMS := time.Since(compileStart).Milliseconds()
	if cErr != nil {
		if errors.Is(compileCtx.Err(), context.DeadlineExceeded) {
			return nil, RunCodeSnippetOutput{}, fmt.Errorf("swiftc timed out after %s", snippetCompileTimeout)
		}
		diag := strings.TrimSpace(compileErr.String())
		if diag == "" {
			diag = strings.TrimSpace(compileOut.String())
		}
		if diag != "" {
			return nil, RunCodeSnippetOutput{}, fmt.Errorf("swiftc compile error:\n%s", diag)
		}
		return nil, RunCodeSnippetOutput{}, fmt.Errorf("swiftc compile failed: %w", cErr)
	}

	runTimeout := time.Duration(timeoutSec) * time.Second
	runCtx, cancelRun := context.WithTimeout(ctx, runTimeout)
	defer cancelRun()

	runStart := time.Now()
	runCmd := exec.CommandContext(runCtx, binPath)
	var stdoutBuf, stderrBuf bytes.Buffer
	runCmd.Stdout = &stdoutBuf
	runCmd.Stderr = &stderrBuf
	rErr := runCmd.Run()
	runMS := time.Since(runStart).Milliseconds()

	if errors.Is(runCtx.Err(), context.DeadlineExceeded) {
		return nil, RunCodeSnippetOutput{}, fmt.Errorf("snippet timed out after %ds", timeoutSec)
	}

	exitCode := 0
	if rErr != nil {
		var exitErr *exec.ExitError
		if errors.As(rErr, &exitErr) {
			exitCode = exitErr.ExitCode()
		} else {
			return nil, RunCodeSnippetOutput{}, fmt.Errorf("run snippet: %w", rErr)
		}
	}

	return nil, RunCodeSnippetOutput{
		Stdout:    stdoutBuf.String(),
		Stderr:    stderrBuf.String(),
		ExitCode:  exitCode,
		CompileMS: compileMS,
		RunMS:     runMS,
	}, nil
}

func buildSnippetSource(code string, imports []string) string {
	var b strings.Builder
	seen := make(map[string]bool, len(imports)+1)
	addImport := func(mod string) {
		mod = strings.TrimSpace(mod)
		mod = strings.TrimPrefix(mod, "import ")
		mod = strings.TrimSpace(mod)
		if mod == "" || seen[mod] {
			return
		}
		seen[mod] = true
		b.WriteString("import ")
		b.WriteString(mod)
		b.WriteByte('\n')
	}

	addImport("Foundation")
	for _, imp := range imports {
		addImport(imp)
	}
	b.WriteByte('\n')
	b.WriteString(code)
	if !strings.HasSuffix(code, "\n") {
		b.WriteByte('\n')
	}
	return b.String()
}

func buildSnippetCompileArgs(binPath, srcPath string, implicitDynamic bool) []string {
	args := []string{"-Onone"}
	if implicitDynamic {
		args = append(args, "-Xfrontend", "-enable-implicit-dynamic")
	}
	args = append(args, "-o", binPath, srcPath)
	return args
}
