//go:build darwin && arm64

package main

import (
	"bytes"
	"encoding/base64"
	"reflect"
	"strings"
	"testing"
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
			want: "name-dark-600x400-ax.png",
			wantTags: []string{
				"color_scheme=dark",
				"size=600x400",
				"accessibility_mode=true",
			},
		},
		{
			name:    "light fit srgb 3x",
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
			want: "02-badge-light-fit-3x-srgb.pdf",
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
