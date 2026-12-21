package capture

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"time"

	"github.com/tmc/swiftpreview/internal/previewdeps"
)

// Recipe describes a fixture capture relative to the project's root.
// Only explicitly selected settings are recorded. It excludes live data,
// arbitrary command flags, raw diagnostics, executable and cache paths.
type Recipe struct {
	Assets, Geometry                          []string
	Version                                   int
	File                                      string
	Deps, Names                               []string
	Inputs                                    map[string]string
	Width, Height, Scale                      float64
	Fit, Transparent                          bool
	Scheme, ColorSpace, Renderer, CaptureMode string
	LogicalMS                                 *int64
	Seed                                      int64
	At, Settle                                time.Duration
}

// Record describes a completed capture, including partial failures.
type Record struct {
	Recipe               Recipe
	OS, Swift            string
	Started, Finished    time.Time
	CompileMS            int64
	Outputs              []string
	Failures             []string
	Renderer, ColorSpace string
	Cached               bool
	Diagnostics          []string
	Unsupported          []string
}

// NewRecipe hashes file, its Swift dependencies and declared shaders. Use
// project-relative file and dependency names. ExtraArgs are not replayable.
func NewRecipe(root, file string, o Options) (Recipe, error) {
	if o.GalleryTile != "" || o.Gallery != "" {
		return Recipe{}, fmt.Errorf("gallery publication cannot be replayed")
	}
	if o.Locale != "" || o.Calendar != "" || o.TimeZone != "" || o.ContentSize != "" || o.Contrast != "" || o.ReducedMotion != nil {
		return Recipe{}, fmt.Errorf("unsupported environment in recipe")
	}
	if len(o.ExtraArgs) > 0 {
		return Recipe{}, fmt.Errorf("cannot record arbitrary render flags")
	}
	if !filepath.IsLocal(file) {
		return Recipe{}, fmt.Errorf("expected project-relative file")
	}
	root, err := filepath.Abs(root)
	if err != nil {
		return Recipe{}, err
	}
	paths := []string{filepath.Join(root, file)}
	var deps []string
	for _, d := range o.Deps {
		if !filepath.IsLocal(d) {
			return Recipe{}, fmt.Errorf("expected project-relative dependency")
		}
		deps = append(deps, filepath.Join(root, d))
	}
	deps, err = previewdeps.Files(paths, deps, nil)
	if err != nil {
		return Recipe{}, err
	}
	paths = append(paths, deps...)
	metal, err := previewdeps.Metals(paths)
	if err != nil {
		return Recipe{}, err
	}
	for _, asset := range o.Assets {
		if !filepath.IsLocal(asset) {
			return Recipe{}, fmt.Errorf("expected project-relative asset")
		}
		paths = append(paths, filepath.Join(root, asset))
	}
	inputs := map[string]string{}
	for _, p := range append(paths, metal...) {
		rel, err := filepath.Rel(root, p)
		if err != nil || !filepath.IsLocal(rel) {
			return Recipe{}, fmt.Errorf("input outside project")
		}
		b, err := os.ReadFile(p)
		if err != nil {
			return Recipe{}, err
		}
		inputs[rel] = fmt.Sprintf("%x", sha256.Sum256(b))
	}
	names := slices.Clone(o.Names)
	if o.Name != "" {
		names = append([]string{o.Name}, names...)
	}
	r := Recipe{
		Version:     1,
		Assets:      slices.Clone(o.Assets),
		Geometry:    slices.Clone(o.Geometry),
		File:        file,
		Deps:        slices.Clone(o.Deps),
		Inputs:      inputs,
		Names:       names,
		Width:       o.Width,
		Height:      o.Height,
		Scale:       o.Scale,
		Fit:         o.Fit,
		Transparent: o.Transparent,
		Scheme:      o.Scheme,
		Renderer:    o.Renderer,
		ColorSpace:  o.ColorSpace,
		CaptureMode: o.CaptureMode,
		Seed:        o.Seed,
		At:          o.At,
		Settle:      o.Settle,
	}
	if o.LogicalMS != nil {
		ms := *o.LogicalMS
		r.LogicalMS = &ms
	}
	return r, nil
}

// Replay checks the recorded input hashes before and after capture.
// It never invokes an executable named by the manifest.
func (r Recipe) Replay(ctx context.Context, root, binary, out string) (Result, error) {
	if r.Version != 1 {
		return Result{}, fmt.Errorf("unsupported recipe version %d", r.Version)
	}
	opts := Options{
		Binary:          binary,
		Assets:          r.Assets,
		Geometry:        r.Geometry,
		OutDir:          out,
		Names:           r.Names,
		Width:           r.Width,
		Height:          r.Height,
		Scale:           r.Scale,
		Fit:             r.Fit,
		Transparent:     r.Transparent,
		Scheme:          r.Scheme,
		Renderer:        r.Renderer,
		ColorSpace:      r.ColorSpace,
		CaptureMode:     r.CaptureMode,
		Seed:            r.Seed,
		LogicalMS:       r.LogicalMS,
		At:              r.At,
		Settle:          r.Settle,
		RequireProtocol: true,
		Deps:            r.Deps,
	}
	verify := func() error {
		current, err := NewRecipe(root, r.File, opts)
		if err != nil {
			return err
		}
		if len(current.Inputs) != len(r.Inputs) {
			return fmt.Errorf("input set changed")
		}
		for path, sum := range current.Inputs {
			if r.Inputs[path] != sum {
				return fmt.Errorf("input changed: %s", path)
			}
		}
		return nil
	}
	if err := verify(); err != nil {
		return Result{}, err
	}
	run := opts
	run.Deps = nil
	for _, d := range r.Deps {
		run.Deps = append(run.Deps, filepath.Join(root, d))
	}
	result, err := Render(ctx, filepath.Join(root, r.File), run)
	if stale := verify(); stale != nil {
		return Result{}, stale
	}
	return result, err
}

// WriteRecord saves a compact JSON record alongside a capture. Use public
// fixture names only. Paths to images are reduced to their base names.
func (r Recipe) WriteRecord(ctx context.Context, path string, res Result) error {
	info := Record{
		Recipe:    r,
		OS:        runtime.GOOS + "/" + runtime.GOARCH,
		Started:   res.Started,
		Finished:  res.Finished,
		CompileMS: res.CompileMS,
	}
	info.Renderer = res.Renderer
	info.ColorSpace = res.ColorSpace
	info.Cached = res.Cached
	info.Unsupported = res.Unsupported
	for _, d := range res.Diagnostics {
		info.Diagnostics = append(info.Diagnostics, fmt.Sprintf("%s:%d:%d %s", filepath.Base(d.File), d.Line, d.Column, d.Severity))
	}
	if b, err := exec.CommandContext(ctx, "sw_vers", "-productVersion").Output(); err == nil {
		info.OS += " " + strings.TrimSpace(string(b))
	}
	if b, err := exec.CommandContext(ctx, "swiftc", "--version").Output(); err == nil {
		info.Swift, _, _ = strings.Cut(string(b), "\n")
	}
	if res.Failure != "" {
		info.Failures = append(info.Failures, res.Failure)
	}
	for _, p := range res.Previews {
		if p.Failure != "" {
			info.Failures = append(info.Failures, p.Failure)
		} else if p.PNGPath != "" {
			info.Outputs = append(info.Outputs, filepath.Base(p.PNGPath))
		}
	}
	b, err := json.MarshalIndent(info, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(b, '\n'), 0600)
}
