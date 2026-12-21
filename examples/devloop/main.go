//go:build darwin && arm64

// Command devloop demonstrates Go-owned state in a window or menu-bar popover.
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"

	"github.com/tmc/swiftpreview/capture"
	"github.com/tmc/swiftpreview/workbench"
	ui "github.com/tmc/swiftui"
)

type handoff struct {
	Version int     `json:"version"`
	Time    int     `json:"timeMS"`
	Split   float64 `json:"split"`
	A       bool    `json:"gutterA"`
	B       bool    `json:"gutterB"`
	Moved   bool    `json:"moved"`
}

func main() {
	menu := flag.Bool("menu", false, "show a synthetic job queue in a popover")
	record := flag.String("record", "", "write three logical samples and replay records in a new directory")
	flag.Parse()
	if *record != "" {
		var cases []capture.Recipe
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
				log.Fatal(err)
			}
			cases = append(cases, r)
		}
		if _, err := capture.Series(context.Background(), ".", "", *record, cases); err != nil {
			log.Fatal(err)
		}
		return
	}
	ui.Main(func() {
		var err error
		if *menu {
			err = queue()
		} else {
			err = routes()
		}
		if err != nil {
			log.Fatal(err)
		}
	})
}

func routes() error {
	raw, err := os.ReadFile("Sources/Routes/Fixtures/handoff.json")
	if err != nil {
		return err
	}
	var initial handoff
	if err := json.Unmarshal(raw, &initial); err != nil {
		return err
	}
	state := ui.NewState(initial)
	var s *workbench.Session
	publish := func(v handoff) {
		if _, err := s.SetData("handoff", v); err != nil {
			log.Print(err)
			return
		}
		state.Set(v)
	}
	inspector := func() ui.View {
		h := state.Get()
		return ui.VStack(
			ui.Text(fmt.Sprintf("Paused · %d ms", h.Time)).Font(ui.FontHeadline),
			ui.Slider("Time", ui.NewBinding(func() float64 { return float64(state.Peek().Time) }, func(n float64) { v := state.Peek(); v.Time = int(n); publish(v) }), 0, 1000),
			ui.Slider("Split", ui.NewBinding(func() float64 { return state.Peek().Split }, func(n float64) { v := state.Peek(); v.Split = n; publish(v) }), 0.1, 0.9),
			ui.Toggle("Other tab", ui.NewBinding(func() bool { return state.Peek().Moved }, func(b bool) { v := state.Peek(); v.Moved = b; publish(v) })),
			ui.Toggle("A uses gutter", ui.NewBinding(func() bool { return state.Peek().A }, func(b bool) { v := state.Peek(); v.A = b; publish(v) })),
			ui.Toggle("B uses gutter", ui.NewBinding(func() bool { return state.Peek().B }, func(b bool) { v := state.Peek(); v.B = b; publish(v) })),
			ui.Button("Reset fixture", func() { publish(initial) }),
		).Alignment(ui.HorizontalLeading).Spacing(10).Padding(2)
	}
	snap := &workbench.Experiment{
		Save: func() (int, []byte, error) { v := state.Peek(); b, err := json.Marshal(v); return v.Version, b, err },
		Restore: func(version int, b []byte) error {
			if version != 1 {
				return fmt.Errorf("unknown fixture version %d", version)
			}
			var v handoff
			if err := json.Unmarshal(b, &v); err != nil {
				return err
			}
			state.Set(v)
			return nil
		},
	}
	s, err = workbench.Open(context.Background(), workbench.Options{Files: []string{"Live.swift"}, Dark: true, Watch: true, LiveData: true, Inspector: inspector, Experiment: snap})
	if err != nil {
		return err
	}
	defer s.Close()
	publish(initial)
	return ui.Run(ui.App{StandardMenus: true, Windows: []ui.WindowConfig{{ID: "handoff", Title: "Handoff", Width: 1120, Height: 660, Render: func() ui.Viewable { return s.View() }}}})
}

func queue() error {
	s, err := workbench.Open(context.Background(), workbench.Options{Files: []string{"Queue.swift"}, Watch: true, LiveData: true})
	if err != nil {
		return err
	}
	defer s.Close()
	selection := ui.NewState(1)
	send := func(key string, n int) {
		if _, err := s.SetData(key, n); err != nil {
			log.Print(err)
		}
	}
	content := ui.DynamicView(selection, func(n int) ui.View {
		return ui.VStack(
			ui.HStack(ui.Button("0 jobs", func() { send("count", 0) }), ui.Button("1 job", func() { send("count", 1) }), ui.Button("200 jobs", func() { send("count", 200) })),
			ui.Stepper(fmt.Sprintf("Selected: %d", n), selection.Binding().OnChange(func(n int) { send("selection", n) }), 1, 200),
			s.Canvas(),
			ui.Button("Quit", func() { s.Close(); os.Exit(0) }),
		).Padding(12)
	})
	return ui.Run(ui.App{MenuBar: &ui.MenuBarConfig{Label: "Jobs", Width: 320, Height: 420, Content: content, OpenOnLaunch: true}})
}
