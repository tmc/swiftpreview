//go:build darwin && arm64

package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os/exec"
	"runtime"
	"strconv"
	"strings"
	"text/tabwriter"

	"github.com/ebitengine/purego"
)

// doctorCheck represents one diagnostic check performed by `swiftpreview doctor`.
type doctorCheck struct {
	Name   string `json:"name"`
	Status string `json:"status"` // "ok", "warn", "fail"
	Detail string `json:"detail"`
	Hint   string `json:"hint,omitempty"`
}

// doctorReport is the structured output of `swiftpreview doctor -json`.
type doctorReport struct {
	OK        bool                `json:"ok"`
	Checks    []doctorCheck       `json:"checks"`
	Galleries []gallerySocketInfo `json:"galleries,omitempty"`
}

type doctorEnv struct {
	goos        string
	goarch      string
	runCmd      func(name string, args ...string) (string, error)
	lookPath    func(file string) (string, error)
	axTrusted   func() bool
	screenPref  func() bool
	listSockets func() []gallerySocketInfo
}

func defaultDoctorEnv() doctorEnv {
	return doctorEnv{
		goos:   runtime.GOOS,
		goarch: runtime.GOARCH,
		runCmd: func(name string, args ...string) (string, error) {
			out, err := exec.Command(name, args...).CombinedOutput()
			return strings.TrimSpace(string(out)), err
		},
		lookPath:    exec.LookPath,
		axTrusted:   checkAXProcessTrusted,
		screenPref:  checkScreenCaptureAccess,
		listSockets: listGallerySockets,
	}
}

func checkAXProcessTrusted() bool {
	lib, err := purego.Dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", purego.RTLD_LAZY)
	if err != nil {
		return false
	}
	var fn func() bool
	purego.RegisterLibFunc(&fn, lib, "AXIsProcessTrusted")
	return fn()
}

func checkScreenCaptureAccess() bool {
	lib, err := purego.Dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", purego.RTLD_LAZY)
	if err != nil {
		return false
	}
	var fn func() bool
	purego.RegisterLibFunc(&fn, lib, "CGPreflightScreenCaptureAccess")
	return fn()
}

func runDoctorChecks(env doctorEnv) doctorReport {
	var checks []doctorCheck
	allOK := true
	add := func(c doctorCheck) {
		if c.Status == "fail" {
			allOK = false
		}
		checks = append(checks, c)
	}

	// 1. Architecture.
	if env.goos == "darwin" && env.goarch == "arm64" {
		add(doctorCheck{
			Name:   "architecture",
			Status: "ok",
			Detail: "darwin/arm64 (Apple Silicon)",
		})
	} else {
		add(doctorCheck{
			Name:   "architecture",
			Status: "fail",
			Detail: fmt.Sprintf("%s/%s", env.goos, env.goarch),
			Hint:   "swiftpreview requires macOS on Apple Silicon (darwin/arm64)",
		})
	}

	// 2. macOS version.
	if ver, err := env.runCmd("sw_vers", "-productVersion"); err != nil {
		add(doctorCheck{
			Name:   "macos",
			Status: "warn",
			Detail: fmt.Sprintf("sw_vers failed: %v", err),
		})
	} else {
		build, _ := env.runCmd("sw_vers", "-buildVersion")
		detail := ver
		if build != "" {
			detail = fmt.Sprintf("%s (%s)", ver, build)
		}
		majorStr, _, _ := strings.Cut(ver, ".")
		major, _ := strconv.Atoi(majorStr)
		if major > 0 && major < 14 {
			add(doctorCheck{
				Name:   "macos",
				Status: "fail",
				Detail: detail,
				Hint:   "macOS 14.0+ is required for SwiftUI #Preview rendering",
			})
		} else {
			add(doctorCheck{
				Name:   "macos",
				Status: "ok",
				Detail: detail,
			})
		}
	}

	// 3. xcrun + SDK.
	if p, err := env.lookPath("xcrun"); err != nil {
		add(doctorCheck{
			Name:   "xcrun",
			Status: "fail",
			Detail: "not found in PATH",
			Hint:   "install Command Line Tools with: xcode-select --install",
		})
	} else {
		sdk, sdkErr := env.runCmd("xcrun", "--show-sdk-path")
		if sdkErr != nil || sdk == "" {
			add(doctorCheck{
				Name:   "xcrun",
				Status: "fail",
				Detail: fmt.Sprintf("%s (SDK lookup failed: %v)", p, sdkErr),
				Hint:   "run: xcode-select --install",
			})
		} else {
			add(doctorCheck{
				Name:   "xcrun",
				Status: "ok",
				Detail: fmt.Sprintf("%s (SDK: %s)", p, sdk),
			})
		}
	}

	// 4. swift-frontend.
	if sf, err := env.runCmd("xcrun", "--find", "swift-frontend"); err != nil || sf == "" {
		add(doctorCheck{
			Name:   "swift-frontend",
			Status: "fail",
			Detail: "not found via xcrun",
			Hint:   "install Xcode or Command Line Tools",
		})
	} else {
		verOut, _ := env.runCmd(sf, "--version")
		firstLine, _, _ := strings.Cut(verOut, "\n")
		detail := sf
		if firstLine != "" {
			detail = fmt.Sprintf("%s (%s)", sf, firstLine)
		}
		add(doctorCheck{
			Name:   "swift-frontend",
			Status: "ok",
			Detail: detail,
		})
	}

	// 5. ld linker.
	if ldPath, err := env.runCmd("xcrun", "--find", "ld"); err != nil || ldPath == "" {
		add(doctorCheck{
			Name:   "ld",
			Status: "fail",
			Detail: "not found via xcrun",
			Hint:   "install Xcode or Command Line Tools",
		})
	} else {
		add(doctorCheck{
			Name:   "ld",
			Status: "ok",
			Detail: ldPath,
		})
	}

	// 6. CLT vs full Xcode.
	if devDir, err := env.runCmd("xcode-select", "-p"); err != nil || devDir == "" {
		add(doctorCheck{
			Name:   "toolchain",
			Status: "warn",
			Detail: "xcode-select -p failed",
			Hint:   "run: xcode-select --install",
		})
	} else {
		kind := "Command Line Tools"
		if strings.Contains(devDir, ".app/Contents/Developer") {
			kind = "Xcode"
		}
		add(doctorCheck{
			Name:   "toolchain",
			Status: "ok",
			Detail: fmt.Sprintf("%s (%s)", kind, devDir),
		})
	}

	// 7. Accessibility permission.
	if env.axTrusted != nil && env.axTrusted() {
		add(doctorCheck{
			Name:   "accessibility",
			Status: "ok",
			Detail: "granted",
		})
	} else {
		add(doctorCheck{
			Name:   "accessibility",
			Status: "warn",
			Detail: "not granted",
			Hint:   "grant in System Settings > Privacy & Security > Accessibility (needed for ax_* live window tools)",
		})
	}

	// 8. Screen Recording permission.
	if env.screenPref != nil && env.screenPref() {
		add(doctorCheck{
			Name:   "screen-recording",
			Status: "ok",
			Detail: "granted",
		})
	} else {
		add(doctorCheck{
			Name:   "screen-recording",
			Status: "warn",
			Detail: "not granted",
			Hint:   "grant in System Settings > Privacy & Security > Screen & System Audio Recording (needed for -capture-mode window)",
		})
	}

	// 9. Live gallery sockets.
	var galleries []gallerySocketInfo
	if env.listSockets != nil {
		galleries = env.listSockets()
	}
	if len(galleries) == 0 {
		add(doctorCheck{
			Name:   "galleries",
			Status: "ok",
			Detail: "none running",
		})
	} else {
		parts := make([]string, len(galleries))
		for i, g := range galleries {
			parts[i] = fmt.Sprintf("%s (pid %d: %s)", g.Name, g.PID, g.Path)
		}
		add(doctorCheck{
			Name:   "galleries",
			Status: "ok",
			Detail: strings.Join(parts, "; "),
		})
	}

	return doctorReport{
		OK:        allOK,
		Checks:    checks,
		Galleries: galleries,
	}
}

func runDoctor(args []string) error {
	fs := flag.NewFlagSet("doctor", flag.ExitOnError)
	asJSON := fs.Bool("json", false, "output JSON report")
	if err := fs.Parse(args); err != nil {
		return err
	}

	rep := runDoctorChecks(defaultDoctorEnv())
	if *asJSON {
		enc := json.NewEncoder(stdout)
		enc.SetIndent("", "  ")
		if err := enc.Encode(rep); err != nil {
			return err
		}
	} else {
		tw := tabwriter.NewWriter(stdout, 0, 0, 2, ' ', 0)
		fmt.Fprintln(tw, "CHECK\tSTATUS\tDETAIL")
		for _, c := range rep.Checks {
			fmt.Fprintf(tw, "%s\t%s\t%s\n", c.Name, strings.ToUpper(c.Status), c.Detail)
			if c.Hint != "" {
				fmt.Fprintf(tw, "\t\thint: %s\n", c.Hint)
			}
		}
		if err := tw.Flush(); err != nil {
			return err
		}
	}
	if !rep.OK {
		return fmt.Errorf("doctor: one or more required checks failed")
	}
	return nil
}
