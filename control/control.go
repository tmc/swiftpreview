// Package control drives an explicitly selected swiftpreview Unix socket.
package control

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"slices"
	"time"
)

// Client targets a single running process. Use Connect to negotiate capabilities.
type Client struct {
	socket   string
	pid      int
	commands []string
}

// Receipt describes the session after a command. Revision identifies the
// presented build. Requested can be newer while a build is pending or failed.
type Receipt struct {
	FailedRevision uint64 `json:"failed_revision,omitempty"`
	PID            int    `json:"pid"`
	Revision       uint64 `json:"revision"`
	Requested      uint64 `json:"requested"`
	SelectedName   string `json:"selected_name"`
	Dark           bool   `json:"dark_mode"`
	BuildError     string `json:"build_error"`
	PNGPath        string `json:"png_path"`
}

// Connect checks the protocol version and pins the peer PID.
func Connect(ctx context.Context, socket string) (*Client, error) {
	c := &Client{socket: socket}
	_, err := c.call(ctx, "ping", "")
	if err != nil {
		return nil, err
	}
	return c, nil
}

func (c *Client) call(ctx context.Context, cmd, arg string) (Receipt, error) {
	if cmd != "ping" && !slices.Contains(c.commands, cmd) {
		return Receipt{}, fmt.Errorf("unsupported command %q", cmd)
	}
	conn, err := new(net.Dialer).DialContext(ctx, "unix", c.socket)
	if err != nil {
		return Receipt{}, err
	}
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()
	if err := json.NewEncoder(conn).Encode(map[string]any{"command": cmd, "arg": arg, "pid": c.pid}); err != nil {
		return Receipt{}, err
	}
	var reply struct {
		Receipt
		OK       bool
		Error    string
		Protocol int
		Commands []string
	}
	if err := json.NewDecoder(conn).Decode(&reply); err != nil {
		if ctx.Err() != nil {
			return Receipt{}, ctx.Err()
		}
		return Receipt{}, err
	}
	if !reply.OK {
		return reply.Receipt, errors.New(reply.Error)
	}
	if cmd == "ping" {
		if reply.Protocol != 1 || reply.PID == 0 {
			return Receipt{}, fmt.Errorf("unsupported control protocol %d", reply.Protocol)
		}
		c.pid = reply.PID
		c.commands = reply.Commands
	}
	return reply.Receipt, nil
}

// Ready waits for the current build. A superseding build satisfies the wait.
func (c *Client) Ready(ctx context.Context) (Receipt, error) {
	for {
		r, err := c.call(ctx, "status", "")
		if err != nil {
			return r, err
		}
		if r.BuildError != "" && r.FailedRevision == r.Requested {
			return r, errors.New(r.BuildError)
		}
		if r.Revision > 0 && r.Revision == r.Requested {
			return r, nil
		}
		select {
		case <-ctx.Done():
			return r, ctx.Err()
		case <-time.After(50 * time.Millisecond):
		}
	}
}

// Select selects a preview by name or decimal index.
func (c *Client) Select(ctx context.Context, name string) (Receipt, error) {
	return c.call(ctx, "select", name)
}

// Scheme sets light or dark appearance.
func (c *Client) Scheme(ctx context.Context, name string) (Receipt, error) {
	return c.call(ctx, "scheme", name)
}

// Reload schedules a new build. Call Ready for its result.
func (c *Client) Reload(ctx context.Context) (Receipt, error) { return c.call(ctx, "reload", "") }

// Capture saves a fresh rendering. It rejects revision changes during capture.
func (c *Client) Capture(ctx context.Context, path string) (Receipt, error) {
	before, err := c.Ready(ctx)
	if err != nil {
		return before, err
	}
	r, err := c.call(ctx, "screenshot", path)
	if err == nil && (before.Revision != r.Revision || r.Requested != r.Revision || before.SelectedName != r.SelectedName || before.Dark != r.Dark) {
		return r, errors.New("selection or build changed during capture")
	}
	return r, err
}

// Close requests that the standalone show window close.
func (c *Client) Close(ctx context.Context) error { _, err := c.call(ctx, "close", ""); return err }
