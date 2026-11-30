//go:build darwin && arm64

package main

import (
	"errors"
	"strings"
	"testing"
)

func TestDoctorChecksHealthy(t *testing.T) {
	env := doctorEnv{
		goos:   "darwin",
		goarch: "arm64",
		lookPath: func(file string) (string, error) {
			return "/usr/bin/" + file, nil
		},
		runCmd: func(name string, args ...string) (string, error) {
			key := name + " " + strings.Join(args, " ")
			switch key {
			case "sw_vers -productVersion":
				return "15.4", nil
			case "sw_vers -buildVersion":
				return "24E248", nil
			case "xcrun --show-sdk-path":
				return "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk", nil
			case "xcrun --find swift-frontend":
				return "/Library/Developer/CommandLineTools/usr/bin/swift-frontend", nil
			case "/Library/Developer/CommandLineTools/usr/bin/swift-frontend --version":
				return "Apple Swift version 6.1", nil
			case "xcrun --find ld":
				return "/Library/Developer/CommandLineTools/usr/bin/ld", nil
			case "xcode-select -p":
				return "/Library/Developer/CommandLineTools", nil
			default:
				return "", errors.New("unexpected command: " + key)
			}
		},
		axTrusted:  func() bool { return true },
		screenPref: func() bool { return true },
		listSockets: func() []gallerySocketInfo {
			return []gallerySocketInfo{{Name: "demo", Path: "/tmp/swiftpreview-gallery-demo.sock", PID: 1234}}
		},
	}

	rep := runDoctorChecks(env)
	if !rep.OK {
		t.Fatalf("expected OK=true, got false: %+v", rep.Checks)
	}
	if len(rep.Galleries) != 1 || rep.Galleries[0].Name != "demo" {
		t.Errorf("unexpected galleries: %+v", rep.Galleries)
	}
	for _, c := range rep.Checks {
		if c.Status != "ok" {
			t.Errorf("check %q status = %q, want ok (detail=%q)", c.Name, c.Status, c.Detail)
		}
	}
}

func TestDoctorChecksFailuresAndWarnings(t *testing.T) {
	env := doctorEnv{
		goos:   "darwin",
		goarch: "amd64",
		lookPath: func(string) (string, error) {
			return "", errors.New("not found")
		},
		runCmd: func(name string, args ...string) (string, error) {
			if name == "sw_vers" && len(args) > 0 && args[0] == "-productVersion" {
				return "13.6", nil
			}
			return "", errors.New("missing")
		},
		axTrusted:   func() bool { return false },
		screenPref:  func() bool { return false },
		listSockets: func() []gallerySocketInfo { return nil },
	}

	rep := runDoctorChecks(env)
	if rep.OK {
		t.Fatal("expected OK=false when required checks fail")
	}
	byName := make(map[string]doctorCheck)
	for _, c := range rep.Checks {
		byName[c.Name] = c
	}
	if byName["architecture"].Status != "fail" {
		t.Errorf("architecture status = %q, want fail", byName["architecture"].Status)
	}
	if byName["macos"].Status != "fail" {
		t.Errorf("macos status = %q, want fail", byName["macos"].Status)
	}
	if byName["xcrun"].Status != "fail" {
		t.Errorf("xcrun status = %q, want fail", byName["xcrun"].Status)
	}
	if byName["accessibility"].Status != "warn" {
		t.Errorf("accessibility status = %q, want warn", byName["accessibility"].Status)
	}
	if byName["screen-recording"].Status != "warn" {
		t.Errorf("screen-recording status = %q, want warn", byName["screen-recording"].Status)
	}
}
