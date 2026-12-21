//go:build darwin && arm64

package workbench

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"syscall"
	"testing"
	"time"
)

// TestEditSeries measures build-to-accept latency, not first draw. Each edit
// changes the preview closure or layout to exercise the remount path.
func TestEditSeries(t *testing.T) {
	if os.Getenv("SWIFTPREVIEW_STRESS") != "1" {
		t.Skip("set SWIFTPREVIEW_STRESS=1 for 100 native edits")
	}
	dir := t.TempDir()
	src := filepath.Join(dir, "Card.swift")
	dep := filepath.Join(dir, "Label.swift")
	write(t, dep, `let label = "Jobs"`)
	edit := func(i int) {
		field := ""
		if i%2 == 0 {
			field = "var n = 1"
		}
		write(t, src, fmt.Sprintf(`import SwiftUI
struct Card: View {
 %s
 var body: some View { Text(label).padding(%d) }
}
#Preview("Jobs") { Card().padding(%d) }`, field, i%24, i))
	}
	edit(0)
	s, err := Open(t.Context(), Options{Files: []string{src}, Deps: []string{dep}, Dispatch: direct, LiveData: true})
	if err != nil {
		t.Fatal(err)
	}
	defer func() { s.Close(); <-s.Done() }()
	if e := event(t, s); e.Err != nil {
		t.Fatal(e.Err)
	}
	tick := time.NewTicker(time.Second / 60)
	defer tick.Stop()
	count := 0
	start := time.Now()
	for time.Since(start) < 10*time.Second {
		<-tick.C
		if _, err := s.SetData("timeMS", count); err != nil {
			t.Fatal(err)
		}
		count++
	}
	if s.Status().Requested != 1 {
		t.Fatal("data caused compilation")
	}
	t.Logf("%d data publications in %v, zero extra builds", count, time.Since(start))
	var times [3][]time.Duration
	for i := 1; i <= 100; i++ {
		group := i % 3
		if group == 1 {
			write(t, dep, fmt.Sprintf("let label = \"Jobs %d\"", i))
		}
		if group == 2 {
			write(t, src, "broken")
			s.Reload()
			if e := event(t, s); e.Err == nil {
				t.Fatal("accepted invalid source")
			}
		}
		edit(i)
		s.Reload()
		e := event(t, s)
		if e.Err != nil || e.Presented != e.Revision || len(e.Entries) != 1 {
			t.Fatal(e)
		}
		times[group] = append(times[group], e.Elapsed)
		if i == 1 || i%10 == 0 {
			var usage syscall.Rusage
			if err := syscall.Getrusage(syscall.RUSAGE_SELF, &usage); err != nil {
				t.Fatal(err)
			}
			t.Logf("edit %d peak RSS %d KiB, goroutines %d, accepted in %s", i, usage.Maxrss/1024, runtime.NumGoroutine(), e.Elapsed)
		}
	}
	for i, series := range times {
		slices.Sort(series)
		t.Logf("%s n=%d median=%s p95=%s", []string{"layout", "layout + dependency", "syntax recovery"}[i], len(series), series[len(series)/2], series[(95*len(series)+99)/100-1])
	}
}
