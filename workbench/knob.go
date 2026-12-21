//go:build darwin && arm64

package workbench

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"

	ui "github.com/tmc/swiftui"
)

// Only literal defaults are editable. Never interpret arbitrary Swift or
// rewrite a declaration inferred from a partial source match.
const number = `-?[0-9]+(?:\.[0-9]+)?`

var knobLine = regexp.MustCompile(`(?m)^[ \t]*@Knob\("([^"\\\n]+)"(?:,\s*range:\s*(` + number + `)\s*\.\.\.\s*(` + number + `))?\)\s+(?:private\s+)?var\s+([A-Za-z_][A-Za-z_0-9]*)\s*=\s*(true|false|` + number + `)[ \t]*$`)

type knob struct {
	key, field, file, initial string
	min, max                  float64
}

func readKnobs(files []string) []knob {
	var knobs []knob
	seen := map[string]bool{}
	for _, file := range files {
		src, err := os.ReadFile(file)
		if err != nil {
			continue
		}
		for _, m := range knobLine.FindAllStringSubmatch(string(src), -1) {
			k := knob{key: m[1], field: m[4], file: filepath.Base(file), initial: m[5]}
			if seen[k.key] {
				continue
			}
			if m[2] != "" {
				lo, err := strconv.ParseFloat(m[2], 64)
				if err != nil {
					continue
				}
				hi, err := strconv.ParseFloat(m[3], 64)
				if err != nil || lo >= hi {
					continue
				}
				k.min, k.max = lo, hi
			} else if k.initial != "true" && k.initial != "false" {
				continue
			}
			seen[k.key] = true
			knobs = append(knobs, k)
		}
	}
	return knobs
}

func (w *Session) knobControls() []ui.Viewable {
	knobs := w.knobs.Get()
	if len(knobs) == 0 {
		return nil
	}
	rows := []ui.Viewable{ui.Divider(), ui.Text("Parameters").Font(ui.FontHeadline)}
	w.inputsRevision.Get()
	for _, k := range knobs {
		w.data.mu.Lock()
		raw := w.data.Values[k.key]
		w.data.mu.Unlock()
		if raw == nil {
			raw = []byte(k.initial)
		}
		set := func(v any) {
			if _, err := w.SetData(k.key, v); err != nil {
				w.status.Set(err.Error())
			}
		}
		var literal string
		if k.min == k.max {
			var value bool
			if json.Unmarshal(raw, &value) != nil {
				continue
			}
			rows = append(rows, ui.Toggle(k.key, ui.NewBinding(func() bool { return value }, func(v bool) { set(v) })))
			literal = strconv.FormatBool(value)
		} else {
			var value float64
			if json.Unmarshal(raw, &value) != nil {
				continue
			}
			rows = append(rows, ui.Slider(k.key, ui.NewBinding(func() float64 { return value }, func(v float64) { set(v) }), k.min, k.max))
			literal = fmt.Sprintf("%.2f", value)
		}
		rows = append(rows, ui.Text(fmt.Sprintf("%s = %s", k.field, literal)).Font(ui.FontCaption).Help(k.file+" · default "+k.initial))
	}
	return rows
}
