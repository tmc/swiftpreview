//go:build darwin && arm64

package workbench

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/tmc/swiftui/preview"
)

func direct(fn func()) error { fn(); return nil }
func event(t *testing.T, s *Session) Event {
	t.Helper()
	select {
	case e, ok := <-s.Events():
		if !ok {
			t.Fatal("early close")
		}
		return e
	case <-time.After(45 * time.Second):
		t.Fatal("timeout")
	}
	return Event{}
}
func write(t *testing.T, p, body string) {
	t.Helper()
	if err := os.WriteFile(p+".tmp", []byte(body), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Rename(p+".tmp", p); err != nil {
		t.Fatal(err)
	}
}
func TestCoalesce(t *testing.T) {
	start := make(chan string, 2)
	finish := make(chan error, 2)
	w, err := open(t.Context(), Options{Files: []string{"A.swift"}, Dispatch: direct}, func(o preview.CompileOptions, _ ...string) (*preview.Bundle, error) {
		start <- o.Salt
		return &preview.Bundle{}, <-finish
	})
	if err != nil {
		t.Fatal(err)
	}
	defer w.Close()
	if <-start != "1" {
		t.Fatal("initial")
	}
	w.Reload()
	w.Reload()
	finish <- nil
	if e := event(t, w); e.Outcome != "discarded" || e.Presented != 0 {
		t.Fatal(e)
	}
	if <-start != "3" {
		t.Fatal("coalescing")
	}
	finish <- nil
	if e := event(t, w); e.Skipped != 1 || e.Presented != 3 {
		t.Fatal(e)
	}
	w.Reload()
	<-start
	finish <- errors.New("A.swift:1:2: error: bad")
	if e := event(t, w); e.Err == nil || len(e.Diagnostics) != 1 || e.Presented != 3 {
		t.Fatal(e)
	}
	w.Reload()
	<-start
	finish <- nil
	if e := event(t, w); e.Presented != 5 || w.Status().Error != "" {
		t.Fatal(e)
	}
	w.Reload()
	<-start
	w.Close()
	w.Close()
	finish <- nil
	<-w.Done()
	if _, ok := <-w.Events(); ok || w.Reload() != 0 {
		t.Fatal("late event")
	}
	if _, err := os.Stat(w.dir); !os.IsNotExist(err) {
		t.Fatal("session directory still exists")
	}
}

func TestWatch(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "Main.swift")
	write(t, p, "// swiftpreview:dep Tokens.swift")
	dep := filepath.Join(dir, "Tokens.swift")
	write(t, dep, "// swiftpreview:metal Shader.metal")
	w, err := open(t.Context(), Options{Files: []string{p}, Watch: true, Module: dir, Dispatch: direct}, func(o preview.CompileOptions, _ ...string) (*preview.Bundle, error) { return &preview.Bundle{}, nil })
	if err != nil {
		t.Fatal(err)
	}
	defer w.Close()
	event(t, w)
	for i, path := range []string{dep, filepath.Join(dir, "Extra.swift"), filepath.Join(dir, "Shader.metal"), p} {
		write(t, path, "// edit")
		if e := event(t, w); e.Revision != uint64(i+2) {
			t.Fatal(e)
		}
	}
	write(t, filepath.Join(dir, "ignored.png"), "output")
	select {
	case e := <-w.Events():
		t.Fatal(e)
	case <-time.After(300 * time.Millisecond):
	}
}

func TestLiveData(t *testing.T) {
	var paths []string
	for _, dark := range []bool{true, false} {
		w, err := Open(t.Context(), Options{LiveData: true, Dark: dark})
		if err != nil {
			t.Fatal(err)
		}
		defer w.Close()
		paths = append(paths, w.dir)
		for i := 1; i <= 100; i++ {
			if rev, err := w.SetData("tick", i); err != nil || rev != uint64(i) {
				t.Fatal(rev, err)
			}
		}
		if _, err := w.SetData("tick", strings.Repeat("x", 1<<20)); err == nil {
			t.Fatal("accepted oversized update")
		}
		if st := w.Status(); st.Dark != dark || st.Requested != 0 {
			t.Fatal(st)
		}
	}
	if paths[0] == paths[1] {
		t.Fatal("shared data path")
	}
}

func TestNativeRecovery(t *testing.T) {
	if testing.Short() {
		t.Skip("Swift compiler")
	}
	dir := t.TempDir()
	file := filepath.Join(dir, "Card.swift")
	src := `import SwiftUI
struct Card: View {
 @WorkbenchValue("tick") var tick = 500
 var body: some View { Text("time \\(tick)") }
}
#Preview("A") { Card() }
#Preview("B") { Text("B") }
`
	write(t, file, src)
	w, err := Open(t.Context(), Options{Files: []string{file}, Dispatch: direct, CacheDir: dir, LiveData: true})
	if err != nil {
		t.Fatal(err)
	}
	defer w.Close()
	if e := event(t, w); e.Err != nil || len(e.Entries) != 2 {
		t.Fatalf("%+v", e)
	}
	if err := w.Select("B"); err != nil {
		t.Fatal(err)
	}
	write(t, file, "import SwiftUI\nthis is broken")
	w.Reload()
	if e := event(t, w); e.Err == nil || e.Presented != 1 || len(e.Diagnostics) == 0 {
		t.Fatalf("%+v", e)
	}
	write(t, file, strings.Replace(src, `#Preview("A")`, `#Preview("0") { Text("0") }
#Preview("A")`, 1))
	w.Reload()
	if e := event(t, w); e.Err != nil || e.Presented != 3 || w.Status().Selected != 2 {
		t.Fatalf("%+v %+v", e, w.Status())
	}
}

func TestTwoSessions(t *testing.T) {
	if testing.Short() {
		t.Skip("native Metal compiles")
	}
	if err := exec.Command("xcrun", "-sdk", "macosx", "--find", "metal").Run(); err != nil {
		t.Skip("Metal toolchain unavailable")
	}
	var first *Session
	for i, dark := range []bool{true, false} {
		dir := t.TempDir()
		f := filepath.Join(dir, "Same.swift")
		shader := filepath.Join(dir, "Effect.metal")
		write(t, f, "import SwiftUI\n#Preview(\"Card\") { Text(\"Hello\") }")
		write(t, shader, fmt.Sprintf("#include <metal_stdlib>\nusing namespace metal;\n[[ stitchable ]] half4 effect%d(float2 p, half4 c) { return c; }", i))
		s, err := Open(t.Context(), Options{Files: []string{f}, Metal: []string{shader}, Dark: dark, Dispatch: direct})
		if err != nil {
			t.Fatal(err)
		}
		defer func() { s.Close(); <-s.Done() }()
		e := event(t, s)
		if e.Err != nil || len(e.Entries) != 1 || e.Entries[0].Name != "Card" || s.Status().Dark != dark {
			t.Fatal(e)
		}
		if first == nil {
			first = s
			continue
		}
		a, b := first.bundle.Peek(), s.bundle.Peek()
		if a.ModuleName == b.ModuleName || a.MetallibPath() == "" || a.MetallibPath() == b.MetallibPath() || !first.Status().Dark {
			t.Fatal("shared build or appearance")
		}
	}
}

func TestSelection(t *testing.T) {
	a := Entry{File: "A.swift", Name: "Card"}
	b := Entry{File: "B.swift", Name: "Card"}
	if i, lost := retain([]Entry{a, b}, []Entry{b, a}, 1); lost || i != 0 {
		t.Fatal(i, lost)
	}
	if _, lost := retain([]Entry{a, b}, []Entry{a}, 1); !lost {
		t.Fatal("missing selection retained")
	}
	w, err := Open(t.Context(), Options{})
	if err != nil {
		t.Fatal(err)
	}
	defer w.Close()
	w.entries = []Entry{a, b}
	if err := w.Select("Card"); err == nil || !strings.Contains(err.Error(), "ambiguous") {
		t.Fatal(err)
	}
}

func TestRestore(t *testing.T) {
	for _, tt := range []struct {
		name          string
		version, size int
		want          bool
	}{
		{"handoff", 1, 256, true}, {"incompatible", 2, 256, false}, {"oversize", 1, 1<<20 + 1, false},
	} {
		t.Run(tt.name, func(t *testing.T) {
			state := 500
			x := &Experiment{
				Save: func() (int, []byte, error) {
					b := make([]byte, tt.size)
					copy(b, fmt.Sprint(state))
					state = 0
					return tt.version, b, nil
				},
				Restore: func(version int, b []byte) error {
					if version != 1 {
						return errors.New("incompatible")
					}
					_, err := fmt.Sscan(string(b[:3]), &state)
					return err
				},
			}
			w, err := Open(t.Context(), Options{Experiment: x, Dispatch: direct})
			if err != nil {
				t.Fatal(err)
			}
			defer w.Close()
			for range 2 {
				if _, err := w.ShowBundle(&preview.Bundle{}, 0, false); err != nil {
					t.Fatal(err)
				}
			}
			event(t, w)
			e := event(t, w)
			if e.Restored != tt.want || (e.RestoreError == nil) != tt.want || (state == 500) != tt.want {
				t.Fatal(e, state)
			}
		})
	}
}

func TestKnobs(t *testing.T) {
	file := filepath.Join(t.TempDir(), "Card.swift")
	write(t, file, `@Knob("Padding", range: 0...48)
var inset = 16.0
@Knob("Show border") private var border = true
// @Knob("Ignore") var flag = false
@Knob("Unknown") var count = compute()`)
	k := readKnobs([]string{file})
	if len(k) != 2 || k[0].min != 0 || k[0].max != 48 || k[1].initial != "true" {
		t.Fatal(k)
	}
}
