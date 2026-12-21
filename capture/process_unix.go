//go:build unix

package capture

import (
	"os/exec"
	"syscall"
)

// The CLI can have a compiler or render worker holding the output pipes open.
func isolate(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error { return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL) }
}
