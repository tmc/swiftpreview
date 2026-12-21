//go:build darwin && arm64

package main

import (
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/tmc/swiftpreview/capture"
	"github.com/tmc/swiftpreview/workbench"
)

func checkPhase(raw []byte, ms int64) error {
	var report struct{ Phase *float64 }
	if err := json.Unmarshal(raw, &report); err != nil {
		return err
	}
	if report.Phase == nil || math.Abs(*report.Phase-float64(ms)/1000) > 0.0001 {
		return fmt.Errorf("phase reset at %d ms", ms)
	}
	return nil
}

func TestPhaseReset(t *testing.T) {
	if checkPhase([]byte(`{"phase":0}`), 500) == nil {
		t.Fatal("accepted reset")
	}
}

func TestHandoff(t *testing.T) {
	bin := os.Getenv("SWIFTPREVIEW_BIN")
	if bin == "" {
		t.Skip("set SWIFTPREVIEW_BIN to the built CLI")
	}
	for _, ms := range []int64{499, 500, 501} {
		r, err := capture.NewRecipe(".", "Still.swift", capture.Options{
			Name:      "Handoff",
			Assets:    []string{"Sources/Routes/Fixtures/handoff.json"},
			Geometry:  []string{"A", "B"},
			LogicalMS: &ms,
			Width:     640,
			Height:    460,
			Scale:     1,
			Scheme:    "dark",
		})
		if err != nil {
			t.Fatal(err)
		}
		out := t.TempDir()
		got, err := r.Replay(t.Context(), ".", bin, out)
		if err != nil {
			t.Fatal(err)
		}
		for _, key := range r.Geometry {
			if err := checkPhase(got.Geometry[key], ms); err != nil {
				t.Fatal(key, err)
			}
		}
		if err := r.WriteRecord(t.Context(), filepath.Join(out, "capture.json"), got); err != nil {
			t.Fatal(err)
		}
	}
}

func TestLiveExamples(t *testing.T) {
	if testing.Short() {
		t.Skip("Swift compiler")
	}
	for _, file := range []string{"Live.swift", "Queue.swift"} {
		t.Run(file, func(t *testing.T) {
			dir := t.TempDir()
			if err := os.CopyFS(dir, os.DirFS(".")); err != nil {
				t.Fatal(err)
			}
			p := filepath.Join(dir, file)
			raw, err := os.ReadFile(p)
			if err != nil {
				t.Fatal(err)
			}
			s, err := workbench.Open(t.Context(), workbench.Options{Files: []string{p}, LiveData: true, CacheDir: dir, Watch: true, Dispatch: func(fn func()) error { fn(); return nil }})
			if err != nil {
				t.Fatal(err)
			}
			defer func() { s.Close(); <-s.Done() }()
			for i, src := range [][]byte{nil, []byte("broken"), raw} {
				if i != 0 {
					if err := os.WriteFile(p, src, 0600); err != nil {
						t.Fatal(err)
					}
				}
				select {
				case e := <-s.Events():
					if (e.Err != nil) != (i == 1) || e.Presented != []uint64{1, 1, 3}[i] {
						t.Fatalf("%+v", e)
					}
				case <-time.After(40 * time.Second):
					t.Fatal("no build")
				}
			}
		})
	}
}
