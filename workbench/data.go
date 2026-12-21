//go:build darwin && arm64

package workbench

import (
	_ "embed"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
)

// Experiment saves host state immediately before remount and restores it
// before rendering. Both callbacks run on the UI thread and must not call
// Session methods. Restore validates the version before mutating host state.
type Experiment struct {
	Save    func() (version int, data []byte, err error)
	Restore func(version int, data []byte) error
}

func (x *Experiment) roundTrip() error {
	v, data, err := x.Save()
	if err != nil {
		return err
	}
	if len(data) > 1<<20 {
		return fmt.Errorf("snapshot exceeds 1 MiB")
	}
	return x.Restore(v, data)
}

//go:embed Inputs.swift.txt
var adapter string

type liveData struct {
	mu       sync.Mutex
	Revision uint64                     `json:"revision"`
	Values   map[string]json.RawMessage `json:"values"`
}

// SetData publishes a JSON value to this session's Swift WorkbenchValue
// properties. The returned revision acknowledges publication, not first draw.
// Updates are latest-value samples. Keep ordered actions in the host model.
func (w *Session) SetData(key string, value any) (uint64, error) {
	if !w.opts.LiveData || key == "" {
		return 0, fmt.Errorf("live data requires LiveData and a nonempty key")
	}
	raw, err := json.Marshal(value)
	if err != nil {
		return 0, err
	}
	d := &w.data
	d.mu.Lock()
	defer d.mu.Unlock()
	if err := w.ctx.Err(); err != nil {
		return 0, err
	}
	if d.Values == nil {
		d.Values = make(map[string]json.RawMessage)
	}
	prev := d.Values[key]
	d.Values[key] = raw
	d.Revision++
	buf, err := json.Marshal(d)
	if len(buf) > 1<<20 {
		err = fmt.Errorf("live data exceeds 1 MiB")
	}
	path := filepath.Join(w.dir, "input.json")
	if err == nil {
		err = os.WriteFile(path+".new", buf, 0600)
	}
	if err == nil {
		err = os.Rename(path+".new", path)
	}
	if err != nil {
		d.Revision--
		if prev == nil {
			delete(d.Values, key)
		} else {
			d.Values[key] = prev
		}
		return 0, err
	}
	if len(w.knobs.Peek()) > 0 {
		w.inputsRevision.Set(d.Revision)
	}
	return d.Revision, nil
}
