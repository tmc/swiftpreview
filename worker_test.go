//go:build darwin && arm64

package main

import (
	"bytes"
	"encoding/json"
	"strings"
	"testing"

	"github.com/tmc/swiftui/preview"
)

func TestRunWorkerLoopRecycleSignal(t *testing.T) {
	var loadCalls []string
	fakeLoader := func(path string) (*preview.Bundle, error) {
		loadCalls = append(loadCalls, path)
		return &preview.Bundle{DylibPath: path}, nil
	}

	input := strings.Join([]string{
		`{"op":"list","dylib_path":"/tmp/a.dylib"}`,
		`{"op":"list","dylib_path":"/tmp/a.dylib"}`,
		`{"op":"list","dylib_path":"/tmp/b.dylib"}`,
		`{"op":"quit"}`,
	}, "\n") + "\n"

	var out bytes.Buffer
	if err := runWorkerLoop(strings.NewReader(input), &out, fakeLoader, 2); err != nil {
		t.Fatalf("runWorkerLoop: %v", err)
	}

	if len(loadCalls) != 2 {
		t.Fatalf("loader called %d times (%v), want 2", len(loadCalls), loadCalls)
	}

	lines := strings.Split(strings.TrimSpace(out.String()), "\n")
	if len(lines) != 4 {
		t.Fatalf("got %d response lines, want 4:\n%s", len(lines), out.String())
	}

	var resps [4]workerResponse
	for i, line := range lines {
		if err := json.Unmarshal([]byte(line), &resps[i]); err != nil {
			t.Fatalf("unmarshal response %d: %v", i, err)
		}
		if !resps[i].OK {
			t.Fatalf("response %d not OK: %+v", i, resps[i])
		}
	}

	if resps[0].LoadedDylibs != 1 || resps[0].Recycle {
		t.Errorf("resp[0] = {loaded=%d recycle=%v}, want {1 false}", resps[0].LoadedDylibs, resps[0].Recycle)
	}
	if resps[1].LoadedDylibs != 1 || resps[1].Recycle {
		t.Errorf("resp[1] (cached) = {loaded=%d recycle=%v}, want {1 false}", resps[1].LoadedDylibs, resps[1].Recycle)
	}
	if resps[2].LoadedDylibs != 2 || !resps[2].Recycle {
		t.Errorf("resp[2] (at cap) = {loaded=%d recycle=%v}, want {2 true}", resps[2].LoadedDylibs, resps[2].Recycle)
	}
	if resps[3].LoadedDylibs != 2 {
		t.Errorf("resp[3] (quit) = {loaded=%d}, want 2", resps[3].LoadedDylibs)
	}
}
