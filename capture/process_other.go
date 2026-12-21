//go:build !unix

package capture

import "os/exec"

func isolate(cmd *exec.Cmd) {}
