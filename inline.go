//go:build darwin && arm64

package main

import (
	"encoding/base64"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

type inlineProtocol int

const (
	inlineProtocolITerm2 inlineProtocol = iota
	inlineProtocolKitty
)

func detectInlineProtocol(getenv func(string) string) inlineProtocol {
	if getenv == nil {
		getenv = os.Getenv
	}
	term := strings.ToLower(strings.TrimSpace(getenv("TERM")))
	termProgram := strings.ToLower(strings.TrimSpace(getenv("TERM_PROGRAM")))
	if getenv("KITTY_WINDOW_ID") != "" || strings.Contains(term, "kitty") || termProgram == "ghostty" {
		return inlineProtocolKitty
	}
	return inlineProtocolITerm2
}

// writeInlineImage reads pngPath and emits an inline terminal image escape
// sequence (iTerm2 OSC 1337 or Kitty graphics protocol) to w.
func writeInlineImage(w io.Writer, pngPath string) error {
	data, err := os.ReadFile(pngPath)
	if err != nil {
		return fmt.Errorf("inline image: read %q: %w", pngPath, err)
	}
	return writeInlinePNG(w, filepath.Base(pngPath), data, detectInlineProtocol(os.Getenv))
}

func writeInlinePNG(w io.Writer, name string, pngBytes []byte, proto inlineProtocol) error {
	b64 := base64.StdEncoding.EncodeToString(pngBytes)
	switch proto {
	case inlineProtocolKitty:
		const chunkSize = 4096
		for i := 0; i < len(b64); i += chunkSize {
			end := i + chunkSize
			if end > len(b64) {
				end = len(b64)
			}
			more := 0
			if end < len(b64) {
				more = 1
			}
			if i == 0 {
				if _, err := fmt.Fprintf(w, "\x1b_Ga=T,f=100,m=%d;%s\x1b\\", more, b64[i:end]); err != nil {
					return err
				}
			} else {
				if _, err := fmt.Fprintf(w, "\x1b_Gm=%d;%s\x1b\\", more, b64[i:end]); err != nil {
					return err
				}
			}
		}
		_, err := io.WriteString(w, "\n")
		return err
	default:
		nameB64 := base64.StdEncoding.EncodeToString([]byte(name))
		_, err := fmt.Fprintf(w, "\x1b]1337;File=name=%s;size=%d;inline=1:%s\a\n", nameB64, len(pngBytes), b64)
		return err
	}
}
