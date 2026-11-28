//go:build darwin && arm64

package main

import (
	"fmt"
	"os"
	"syscall"
)

// stdout is swiftpreview's own output stream: MCP JSON-RPC frames, -json
// results, and tables. See claimStdout.
var stdout = os.Stdout

// claimStdout moves the process's real standard output to a private file
// descriptor, stored in stdout, and points descriptor 1 at standard error.
//
// Preview code runs in this process and can print to descriptor 1 through
// Swift's print or through framework warnings (Swift Charts logs to
// stdout). Without this, that output would corrupt -json results and
// interleave with MCP frames on the stdio transport.
func claimStdout() error {
	fd, err := syscall.Dup(1)
	if err != nil {
		return fmt.Errorf("dup stdout: %w", err)
	}
	syscall.CloseOnExec(fd)
	if err := syscall.Dup2(2, 1); err != nil {
		syscall.Close(fd)
		return fmt.Errorf("redirect stdout to stderr: %w", err)
	}
	stdout = os.NewFile(uintptr(fd), "/dev/stdout")
	return nil
}
