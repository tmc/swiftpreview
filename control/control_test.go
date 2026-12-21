//go:build darwin && arm64

package control

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

func TestShow(t *testing.T) {
	bin := os.Getenv("SWIFTPREVIEW_SHOW_BIN")
	if bin == "" {
		t.Skip("set SWIFTPREVIEW_SHOW_BIN to exercise a real window")
	}
	dir, err := os.MkdirTemp("", "sp-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	ctx, cancel := context.WithTimeout(t.Context(), 60*time.Second)
	defer cancel()
	socket := filepath.Join(dir, "w")
	path := filepath.Join(dir, "Card.swift")
	src := `import SwiftUI
struct Card: View {
 @State var tick = 500
 var body: some View { Text("Time: \\(tick) ms").padding(20) }
}
#Preview("Handoff") { Card() }
#Preview("Other") { Text("B") }
`
	if err := os.WriteFile(path, []byte(src), 0600); err != nil {
		t.Fatal(err)
	}
	cmd := exec.CommandContext(ctx, bin, "show", "-ctl-socket", socket, "-watch=false", path)
	cmd.Env = append(os.Environ(), "TMPDIR="+dir)
	cmd.Stderr = os.Stderr
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		if cmd.ProcessState == nil {
			cmd.Process.Kill()
			cmd.Wait()
		}
	}()
	var c *Client
	for ctx.Err() == nil {
		c, err = Connect(ctx, socket)
		if err == nil {
			break
		}
		if !errors.Is(err, os.ErrNotExist) {
			t.Fatal(err)
		}
		time.Sleep(50 * time.Millisecond)
	}
	if err != nil {
		t.Fatal(err)
	}
	if r, err := c.Ready(ctx); err != nil || r.Revision != 1 {
		t.Fatal(r, err)
	}
	if r, err := c.Select(ctx, "Other"); err != nil || r.SelectedName != "Other" {
		t.Fatal(r, err)
	}
	if r, err := c.Scheme(ctx, "light"); err != nil || r.Dark {
		t.Fatal(r, err)
	}
	if _, err := c.Capture(ctx, filepath.Join(dir, "out.png")); err != nil {
		t.Fatal(err)
	}
	if _, err := c.Reload(ctx); err != nil {
		t.Fatal(err)
	}
	if r, err := c.Ready(ctx); err != nil || r.Revision != 2 || r.SelectedName != "Other" {
		t.Fatal(r, err)
	}
	if err := os.WriteFile(path, []byte("syntax error"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := c.Reload(ctx); err != nil {
		t.Fatal(err)
	}
	if r, err := c.Ready(ctx); err == nil || r.Revision != 2 || r.FailedRevision != 3 {
		t.Fatal(r, err)
	}
	if err := os.WriteFile(path, []byte(src), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := c.Reload(ctx); err != nil {
		t.Fatal(err)
	}
	if r, err := c.Ready(ctx); err != nil || r.Revision != 4 || r.BuildError != "" {
		t.Fatal(r, err)
	}
	if err := c.Close(ctx); err != nil {
		t.Fatal(err)
	}
	if err := cmd.Wait(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(socket); !errors.Is(err, os.ErrNotExist) {
		t.Fatal("socket left behind")
	}
}
