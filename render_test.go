//go:build darwin && arm64

package main

import (
	"bytes"
	"encoding/base64"
	"errors"
	"image/png"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/tmc/swiftui/preview"
)

func TestOverrideTaggedFilename(t *testing.T) {
	tests := []struct {
		name      string
		index     int
		preview   string
		overrides renderOverrides
		ext       string
		want      string
		wantTags  []string
	}{
		{
			name:     "no overrides",
			index:    0,
			preview:  "Revenue Card",
			ext:      ".png",
			want:     "00-revenue-card.png",
			wantTags: nil,
		},
		{
			name:    "dark size ax",
			index:   -1,
			preview: "Name",
			overrides: renderOverrides{
				ColorScheme:       "dark",
				Width:             600,
				Height:            400,
				ExplicitSize:      true,
				AccessibilityMode: true,
			},
			ext:  ".png",
			want: "name-600x400-ax.png",
			wantTags: []string{
				"color_scheme=dark",
				"size=600x400",
				"accessibility_mode=true",
			},
		},
		{
			name:    "light fit srgb 3x omits fit and scheme noise",
			index:   2,
			preview: "Badge",
			overrides: renderOverrides{
				ColorScheme:   "light",
				Fit:           true,
				Scale:         3,
				ExplicitScale: true,
				ColorSpace:    "srgb",
			},
			ext:  "pdf",
			want: "02-badge-3x-srgb.pdf",
			wantTags: []string{
				"color_scheme=light",
				"fit=true",
				"scale=3",
				"color_space=srgb",
			},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := overrideTaggedFilename(tt.index, tt.preview, tt.overrides, tt.ext)
			if got != tt.want {
				t.Errorf("overrideTaggedFilename = %q, want %q", got, tt.want)
			}
			gotApplied := tt.overrides.appliedOverrides()
			if !reflect.DeepEqual(gotApplied, tt.wantTags) {
				t.Errorf("appliedOverrides = %v, want %v", gotApplied, tt.wantTags)
			}
		})
	}
}

func TestInlineImageProtocols(t *testing.T) {
	if got := detectInlineProtocol(func(k string) string {
		if k == "KITTY_WINDOW_ID" {
			return "1"
		}
		return ""
	}); got != inlineProtocolKitty {
		t.Errorf("detectInlineProtocol(kitty) = %v, want kitty", got)
	}
	if got := detectInlineProtocol(func(k string) string {
		if k == "TERM_PROGRAM" {
			return "ghostty"
		}
		return ""
	}); got != inlineProtocolKitty {
		t.Errorf("detectInlineProtocol(ghostty) = %v, want kitty", got)
	}
	if got := detectInlineProtocol(func(k string) string {
		if k == "TERM_PROGRAM" {
			return "iTerm.app"
		}
		return ""
	}); got != inlineProtocolITerm2 {
		t.Errorf("detectInlineProtocol(iTerm) = %v, want iterm2", got)
	}

	pngBytes := []byte("\x89PNG\r\n\x1a\nfake-png")
	var itermBuf bytes.Buffer
	if err := writeInlinePNG(&itermBuf, "preview.png", pngBytes, inlineProtocolITerm2); err != nil {
		t.Fatalf("writeInlinePNG(iterm2): %v", err)
	}
	wantB64 := base64.StdEncoding.EncodeToString(pngBytes)
	if !strings.Contains(itermBuf.String(), "\x1b]1337;File=") || !strings.Contains(itermBuf.String(), "inline=1:"+wantB64+"\a") {
		t.Errorf("unexpected iTerm2 sequence: %q", itermBuf.String())
	}

	var kittyBuf bytes.Buffer
	if err := writeInlinePNG(&kittyBuf, "preview.png", pngBytes, inlineProtocolKitty); err != nil {
		t.Fatalf("writeInlinePNG(kitty): %v", err)
	}
	if !strings.HasPrefix(kittyBuf.String(), "\x1b_Ga=T,f=100,m=0;"+wantB64+"\x1b\\") {
		t.Errorf("unexpected Kitty sequence: %q", kittyBuf.String())
	}
}

func TestRenderSchemeAndSizeResolution(t *testing.T) {
	name, _, dark := resolveRenderScheme("auto", "light")
	if name != "light" || dark {
		t.Errorf("resolveRenderScheme(auto, light) = (%q, dark=%v), want (light, false)", name, dark)
	}
	name, _, dark = resolveRenderScheme("auto", "")
	if name != "dark" || !dark {
		t.Errorf("resolveRenderScheme(auto, '') = (%q, dark=%v), want (dark, true)", name, dark)
	}
	name, _, dark = resolveRenderScheme("light", "dark")
	if name != "light" || dark {
		t.Errorf("resolveRenderScheme(light, dark) = (%q, dark=%v), want (light, false)", name, dark)
	}

	// Default when neither -width nor -height nor -fit given: defaults to fit.
	w, h, fit := resolveRenderSize(&preview.Entry{}, 640, 480, false, false, false, false)
	if !fit || w != 0 || h != 0 {
		t.Errorf("default size = (%g, %g, fit=%v), want (0, 0, true)", w, h, fit)
	}

	// Fixed layout trait honored when no explicit CLI size given.
	w, h, fit = resolveRenderSize(&preview.Entry{Layout: "fixed", FixedWidth: 320, FixedHeight: 200}, 640, 480, false, false, false, false)
	if fit || w != 320 || h != 200 {
		t.Errorf("fixed layout size = (%g, %g, fit=%v), want (320, 200, false)", w, h, fit)
	}

	// Explicit -width/-height overrides trait.
	w, h, fit = resolveRenderSize(&preview.Entry{Layout: "sizeThatFits"}, 800, 600, true, true, false, false)
	if fit || w != 800 || h != 600 {
		t.Errorf("explicit size = (%g, %g, fit=%v), want (800, 600, false)", w, h, fit)
	}
}

func TestRenderFormatWorkerCrash(t *testing.T) {
	got := formatWorkerCrash(errors.New("signal: trace/BPT trap"), "noise\nSwiftUI/TableViewListCore_Mac2.swift:5556: Fatal error: Unexpectedly found nil\n0x1234")
	if !strings.Contains(got, "Fatal error: Unexpectedly found nil") {
		t.Errorf("formatWorkerCrash = %q, want fatal error line", got)
	}
}

func TestRenderTransparentCLI(t *testing.T) {
	if testing.Short() {
		t.Skip("skipping CLI render integration test in short mode")
	}

	ov := renderOverrides{TransparentBackground: true}
	if got := ov.appliedOverrides(); !reflect.DeepEqual(got, []string{"transparent_background=true"}) {
		t.Errorf("appliedOverrides() = %v, want [transparent_background=true]", got)
	}

	dir := t.TempDir()
	bin := filepath.Join(dir, "swiftpreview")
	build := exec.Command("go", "build", "-o", bin, ".")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("go build swiftpreview: %v\n%s", err, out)
	}

	swiftSrc := `import SwiftUI

#Preview("Orb") {
    Circle()
        .fill(Color.blue)
        .frame(width: 80, height: 80)
        .padding(20)
        .frame(width: 120, height: 120)
}
`
	swiftFile := filepath.Join(dir, "Orb.swift")
	if err := os.WriteFile(swiftFile, []byte(swiftSrc), 0o644); err != nil {
		t.Fatal(err)
	}

	for _, mode := range []string{"hosting", "window"} {
		t.Run(mode, func(t *testing.T) {
			outPNG := filepath.Join(dir, "orb_"+mode+".png")
			cmd := exec.Command(bin, "render",
				"-transparent",
				"-capture-mode", mode,
				"-width", "120",
				"-height", "120",
				"-scale", "2",
				"-out-file", outPNG,
				swiftFile,
			)
			if out, err := cmd.CombinedOutput(); err != nil {
				t.Fatalf("swiftpreview render (%s): %v\n%s", mode, err, out)
			}

			raw, err := os.ReadFile(outPNG)
			if err != nil {
				t.Fatalf("read %s: %v", outPNG, err)
			}
			img, err := png.Decode(bytes.NewReader(raw))
			if err != nil {
				t.Fatalf("decode %s: %v", outPNG, err)
			}
			b := img.Bounds()
			if b.Dx() != 240 || b.Dy() != 240 {
				t.Fatalf("mode=%s bounds = %v, want 240x240", mode, b)
			}

			for _, pt := range [][2]int{
				{b.Min.X, b.Min.Y},
				{b.Max.X - 1, b.Min.Y},
				{b.Min.X, b.Max.Y - 1},
				{b.Max.X - 1, b.Max.Y - 1},
			} {
				r, g, bl, a := img.At(pt[0], pt[1]).RGBA()
				if a != 0 {
					t.Errorf("mode=%s corner (%d,%d) RGBA=(%d,%d,%d,%d), want A==0",
						mode, pt[0], pt[1], r>>8, g>>8, bl>>8, a>>8)
				}
			}

			cx, cy := b.Min.X+b.Dx()/2, b.Min.Y+b.Dy()/2
			_, _, _, ca := img.At(cx, cy).RGBA()
			if ca == 0 {
				t.Errorf("mode=%s center (%d,%d) has A==0, want A>0", mode, cx, cy)
			}
		})
	}
}
