//go:build darwin && arm64

package main

import (
	"bytes"
	"image/png"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"testing"
)

func TestParseMetalDirectives(t *testing.T) {
	dir := t.TempDir()
	sub := filepath.Join(dir, "Shaders")
	if err := os.MkdirAll(sub, 0o755); err != nil {
		t.Fatal(err)
	}
	a := filepath.Join(dir, "Tint.metal")
	b := filepath.Join(sub, "Glow.metal")
	src := filepath.Join(dir, "Card.swift")

	content := `// swiftpreview:metal Tint.metal
//swiftpreview:metal Shaders/Glow.metal Tint.metal
import SwiftUI
#Preview { Text("Hi") }
`
	if err := os.WriteFile(src, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}

	got, err := parseMetalDirectives([]string{src})
	if err != nil {
		t.Fatalf("parseMetalDirectives: %v", err)
	}
	want := []string{a, b}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("parseMetalDirectives = %v, want %v", got, want)
	}
}

func TestRenderMetalCLI(t *testing.T) {
	if testing.Short() {
		t.Skip("skipping CLI Metal render integration test in short mode")
	}

	dir := t.TempDir()
	bin := filepath.Join(dir, "swiftpreview")
	build := exec.Command("go", "build", "-o", bin, ".")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("go build swiftpreview: %v\n%s", err, out)
	}

	const metalSrc = `#include <metal_stdlib>
using namespace metal;

[[ stitchable ]] half4 tintRed(float2 position, half4 color, float strength) {
    return mix(color, half4(1.0h, 0.0h, 0.0h, color.a), half(strength));
}
`
	metalFile := filepath.Join(dir, "Tint.metal")
	if err := os.WriteFile(metalFile, []byte(metalSrc), 0o644); err != nil {
		t.Fatal(err)
	}

	const swiftFlagSrc = `import SwiftUI

#Preview("Metal Flag") {
    Rectangle()
        .fill(Color.blue)
        .frame(width: 120, height: 120)
        .colorEffect(ShaderLibrary.tintRed(.float(1.0)))
}
`
	swiftFlagFile := filepath.Join(dir, "MetalFlag.swift")
	if err := os.WriteFile(swiftFlagFile, []byte(swiftFlagSrc), 0o644); err != nil {
		t.Fatal(err)
	}

	const swiftDirectiveSrc = `// swiftpreview:metal Tint.metal
import SwiftUI

#Preview("Metal Directive") {
    Rectangle()
        .fill(Color.blue)
        .frame(width: 120, height: 120)
        .colorEffect(ShaderLibrary.tintRed(.float(1.0)))
}
`
	swiftDirectiveFile := filepath.Join(dir, "MetalDirective.swift")
	if err := os.WriteFile(swiftDirectiveFile, []byte(swiftDirectiveSrc), 0o644); err != nil {
		t.Fatal(err)
	}

	checkRedCenter := func(t *testing.T, pngPath string) {
		t.Helper()
		raw, err := os.ReadFile(pngPath)
		if err != nil {
			t.Fatalf("read %s: %v", pngPath, err)
		}
		img, err := png.Decode(bytes.NewReader(raw))
		if err != nil {
			t.Fatalf("decode %s: %v", pngPath, err)
		}
		b := img.Bounds()
		r, g, bl, a := img.At(b.Min.X+b.Dx()/2, b.Min.Y+b.Dy()/2).RGBA()
		if a == 0 || r < 0xc000 || bl > 0x4000 {
			t.Fatalf("expected tintRed shader to render red center, got RGBA=(%#x,%#x,%#x,%#x)", r, g, bl, a)
		}
	}

	t.Run("flag", func(t *testing.T) {
		outPNG := filepath.Join(dir, "flag.png")
		cmd := exec.Command(bin, "render",
			"-metal", metalFile,
			"-width", "120",
			"-height", "120",
			"-scale", "1",
			"-out-file", outPNG,
			swiftFlagFile,
		)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("swiftpreview render -metal: %v\n%s", err, out)
		}
		checkRedCenter(t, outPNG)
	})

	t.Run("directive", func(t *testing.T) {
		outPNG := filepath.Join(dir, "directive.png")
		cmd := exec.Command(bin, "render",
			"-width", "120",
			"-height", "120",
			"-scale", "1",
			"-out-file", outPNG,
			swiftDirectiveFile,
		)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("swiftpreview render (directive): %v\n%s", err, out)
		}
		checkRedCenter(t, outPNG)
	})

	t.Run("list_module", func(t *testing.T) {
		cmd := exec.Command(bin, "list", "-module", dir, "-json", swiftFlagFile)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("swiftpreview list -module: %v\n%s", err, out)
		}
	})
}
