// Package capture renders SwiftUI previews in a separate swiftpreview process.
package capture

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image/png"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/tmc/swiftpreview/internal/visualoracle"
	"github.com/tmc/swiftui/preview"
)

// Options configures a [Render] invocation of "swiftpreview render -json".
// The zero value is usable and returns PNG bytes.
type Options struct {
	// Assets lists project-relative fixture resources to include in recipe hashes.
	Assets []string
	// Geometry requests named JSON reports from a single opt-in preview.
	Geometry []string
	// Environment overrides that the CLI cannot apply are reported in Unsupported.
	Locale, Calendar, TimeZone, ContentSize, Contrast string
	ReducedMotion                                     *bool

	Names                   []string
	ColorSpace, CaptureMode string
	Transparent             bool
	At, Settle, Timeout     time.Duration
	// GalleryTile explicitly publishes to a local gallery. Keep OutDir alive
	// while the gallery needs its images. Gallery can name a socket or gallery.
	GalleryTile, Gallery string
	// LogicalMS is read only by fixtures that opt into SWIFTPREVIEW_LOGICAL_MS.
	LogicalMS *int64
	Seed      int64
	// RequireProtocol rejects older CLIs without versioned receipts.
	RequireProtocol bool
	// Golden maps preview names to read-only reference images.
	Golden    map[string]string
	MaxDeltaE float64

	// Binary is the path to the swiftpreview executable. If empty, Render checks
	// the SWIFTPREVIEW_BIN environment variable and falls back to "swiftpreview"
	// on PATH.
	Binary string

	// Name selects a single #Preview by name (-name).
	Name string

	// OutDir is the directory for rendered PNGs (-out). If empty, Render returns PNG bytes.
	OutDir string

	// Width and Height override the render size in points (-width, -height).
	Width  float64
	Height float64

	// Scale overrides the backing scale factor (-scale).
	Scale float64

	// Fit renders at the view's intrinsic fitting size (-fit).
	Fit bool

	// Scheme selects the color scheme, e.g. "light" or "dark" (-scheme).
	Scheme string

	// Renderer selects the rendering backend, e.g. "hosting" or "imagerenderer" (-renderer).
	Renderer string

	// Deps lists additional Swift dependency files passed via repeatable -dep flags.
	Deps []string

	// ExtraArgs appends arbitrary additional flags before the Swift file path.
	ExtraArgs []string
}

// Preview describes a single rendered #Preview entry from "swiftpreview render -json".
type Preview struct {
	PNG         []byte   `json:"-"`
	Scheme      string   `json:"scheme"`
	CaptureMode string   `json:"capture_mode"`
	Settled     bool     `json:"settled"`
	Failure     string   `json:"failure,omitempty"`
	DeltaE      *float64 `json:"delta_e,omitempty"`

	Index       int     `json:"index"`
	Name        string  `json:"name"`
	Location    string  `json:"location"`
	PNGPath     string  `json:"png_path"`
	Width       float64 `json:"width"`
	Height      float64 `json:"height"`
	PixelWidth  int     `json:"pixel_width,omitempty"`
	PixelHeight int     `json:"pixel_height,omitempty"`
	ColorSpace  string  `json:"color_space,omitempty"`
	Renderer    string  `json:"renderer,omitempty"`
	RenderMS    int64   `json:"render_ms"`
	Error       string  `json:"error,omitempty"`
}

// Result is the parsed output of [Render].
type Result struct {
	Geometry          map[string]json.RawMessage `json:"-"`
	Unsupported       []string                   `json:"unsupported,omitempty"`
	Protocol          int                        `json:"protocol"`
	Cached            bool                       `json:"cached"`
	Failure           string                     `json:"failure,omitempty"`
	Diagnostics       []preview.Diagnostic       `json:"diagnostics,omitempty"`
	Stderr            string                     `json:"-"`
	Started, Finished time.Time
	Scale             float64
	Transparent       bool
	LogicalMS         *int64

	CompileMS  int64     `json:"compile_ms"`
	OutDir     string    `json:"out_dir,omitempty"`
	Renderer   string    `json:"renderer,omitempty"`
	ColorSpace string    `json:"color_space,omitempty"`
	Previews   []Preview `json:"previews"`

	// PNGPath is a convenience copy of Previews[0].PNGPath when at least one
	// preview was rendered.
	PNGPath string `json:"-"`
}

func buildRenderArgs(file, outDir string, opts Options) []string {
	args := []string{"render", "-json", "-out", outDir}
	if opts.Name != "" {
		args = append(args, "-name", opts.Name)
	}
	if opts.Width > 0 {
		args = append(args, "-width", strconv.FormatFloat(opts.Width, 'f', -1, 64))
	}
	if opts.Height > 0 {
		args = append(args, "-height", strconv.FormatFloat(opts.Height, 'f', -1, 64))
	}
	if opts.Scale > 0 {
		args = append(args, "-scale", strconv.FormatFloat(opts.Scale, 'f', -1, 64))
	}
	if opts.Fit {
		args = append(args, "-fit")
	}
	if opts.Scheme != "" {
		args = append(args, "-scheme", opts.Scheme)
	}
	if opts.Renderer != "" {
		args = append(args, "-renderer", opts.Renderer)
	}
	for _, dep := range opts.Deps {
		if dep != "" {
			args = append(args, "-dep", dep)
		}
	}
	for _, name := range opts.Names {
		args = append(args, "-name", name)
	}
	if opts.ColorSpace != "" {
		args = append(args, "-color-space", opts.ColorSpace)
	}
	if opts.CaptureMode != "" {
		args = append(args, "-capture-mode", opts.CaptureMode)
	}
	if opts.GalleryTile != "" {
		args = append(args, "-gallery-tile", opts.GalleryTile, "-fail-on-publish")
		if opts.Gallery != "" {
			args = append(args, "-gallery", opts.Gallery)
		}
	}
	if opts.Transparent {
		args = append(args, "-transparent")
	}
	if opts.At > 0 {
		args = append(args, "-at", opts.At.String())
	}
	if opts.Timeout > 0 {
		args = append(args, "-timeout", opts.Timeout.String())
	}
	if opts.Settle > 0 {
		args = append(args, "-settle", opts.Settle.String())
	}
	args = append(args, opts.ExtraArgs...)
	args = append(args, file)
	return args
}

// Render compiles file once and renders all selected names in isolated workers.
// A non-nil error may accompany successful siblings. With OutDir set the caller
// owns those files. Otherwise PNG holds the image and temporary files are removed.
func Render(ctx context.Context, file string, o Options) (r Result, err error) {
	if err := ctx.Err(); err != nil {
		return r, err
	}
	if o.GalleryTile != "" && o.OutDir == "" {
		return r, errors.New("gallery publication requires a persistent output directory")
	}
	bin := o.Binary
	if bin == "" {
		bin = os.Getenv("SWIFTPREVIEW_BIN")
	}
	if bin == "" {
		bin = "swiftpreview"
	}
	dir := o.OutDir
	if dir == "" {
		dir, err = os.MkdirTemp("", "swiftpreview-capture-")
		if err != nil {
			return r, err
		}
		defer os.RemoveAll(dir)
	}
	cmd := exec.CommandContext(ctx, bin, buildRenderArgs(file, dir, o)...)
	isolate(cmd)
	for _, env := range os.Environ() {
		if !strings.HasPrefix(env, "SWIFTPREVIEW_LOGICAL_MS=") && !strings.HasPrefix(env, "SWIFTPREVIEW_GEOMETRY=") {
			cmd.Env = append(cmd.Env, env)
		}
	}
	cmd.Env = append(cmd.Env, "SWIFTPREVIEW_SEED="+strconv.FormatInt(o.Seed, 10))
	var geometry string
	if len(o.Geometry) > 0 {
		if !(o.Name != "" && len(o.Names) == 0 || o.Name == "" && len(o.Names) == 1) {
			return r, errors.New("geometry requires one named preview")
		}
		for _, key := range o.Geometry {
			if key == "" || !filepath.IsLocal(key) || filepath.Base(key) != key {
				return r, fmt.Errorf("invalid geometry key %q", key)
			}
		}
		geometry, err = os.MkdirTemp("", "swiftpreview-geometry-")
		if err != nil {
			return r, err
		}
		defer os.RemoveAll(geometry)
		cmd.Env = append(cmd.Env, "SWIFTPREVIEW_GEOMETRY="+geometry)
	}
	for _, pair := range [][2]string{{"locale", o.Locale}, {"calendar", o.Calendar}, {"timeZone", o.TimeZone}, {"contentSize", o.ContentSize}, {"contrast", o.Contrast}} {
		if pair[1] != "" {
			r.Unsupported = append(r.Unsupported, pair[0])
		}
	}
	if o.ReducedMotion != nil {
		r.Unsupported = append(r.Unsupported, "reducedMotion")
	}
	if o.LogicalMS != nil {
		cmd.Env = append(cmd.Env, "SWIFTPREVIEW_LOGICAL_MS="+strconv.FormatInt(*o.LogicalMS, 10))
	}
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	r.Started = time.Now()
	runErr := cmd.Run()
	r.Finished = time.Now()
	r.Stderr = strings.TrimSpace(stderr.String())
	if ctx.Err() != nil {
		r.Failure = "canceled"
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			r.Failure = "timeout"
		}
		return r, ctx.Err()
	}
	if cmd.Process == nil {
		r.Failure = "tool"
		return r, runErr
	}
	if err := json.Unmarshal(stdout.Bytes(), &r); err != nil {
		r.Diagnostics = preview.ParseDiagnostics(r.Stderr)
		r.Failure = "protocol"
		if runErr != nil {
			r.Failure = "build"
			if cmd.ProcessState.ExitCode() < 0 {
				r.Failure = "crash"
			}
			return r, fmt.Errorf("%w: %s", runErr, r.Stderr)
		}
		return r, fmt.Errorf("decode render result: %w", err)
	}
	if r.Protocol > 1 || (o.RequireProtocol && r.Protocol != 1) {
		r.Failure = "protocol"
		return r, fmt.Errorf("unsupported render protocol %d", r.Protocol)
	}
	r.Scale = o.Scale
	if r.Scale == 0 {
		r.Scale = 2
	}
	r.Transparent = o.Transparent
	if o.LogicalMS != nil {
		ms := *o.LogicalMS
		r.LogicalMS = &ms
	}
	if len(r.Previews) == 0 {
		r.Failure = "empty"
		return r, errors.New("render returned no previews")
	}
	var failures []error
	for i := range r.Previews {
		p := &r.Previews[i]
		if p.CaptureMode == "" {
			p.CaptureMode = o.CaptureMode
		}
		if p.Renderer == "" {
			p.Renderer = r.Renderer
		}
		if p.ColorSpace == "" {
			p.ColorSpace = r.ColorSpace
		}
		if p.Error != "" {
			p.Failure = "render"
			msg := strings.ToLower(p.Error)
			switch {
			case strings.Contains(msg, "timeout") || strings.Contains(msg, "deadline"):
				p.Failure = "timeout"
			case strings.Contains(msg, "crash") || strings.Contains(msg, "signal"):
				p.Failure = "crash"
			}
		} else if err := check(p, o); err != nil {
			p.Error = err.Error()
		}
		if p.Error != "" {
			failures = append(failures, fmt.Errorf("preview %q: %s", p.Name, p.Error))
		}
		if o.OutDir == "" {
			p.PNGPath = ""
		}
	}
	if o.OutDir == "" {
		r.OutDir = ""
	}
	r.PNGPath = r.Previews[0].PNGPath
	if runErr != nil {
		failures = append(failures, fmt.Errorf("%w: %s", runErr, r.Stderr))
	}
	if geometry != "" && len(failures) == 0 {
		r.Geometry = make(map[string]json.RawMessage)
		for _, key := range o.Geometry {
			raw, err := os.ReadFile(filepath.Join(geometry, key+".json"))
			if err != nil || !json.Valid(raw) {
				r.Failure = "geometry"
				return r, fmt.Errorf("missing or malformed geometry %q", key)
			}
			r.Geometry[key] = raw
		}
	}
	return r, errors.Join(failures...)
}

func check(p *Preview, o Options) error {
	raw, err := os.ReadFile(p.PNGPath)
	if err != nil {
		p.Failure = "empty"
		return err
	}
	img, err := png.Decode(bytes.NewReader(raw))
	if err != nil {
		p.Failure = "empty"
		return err
	}
	if o.OutDir == "" {
		p.PNG = raw
	}
	path := o.Golden[p.Name]
	if path == "" {
		return nil
	}
	p.Failure = "golden"
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	ref, err := png.Decode(f)
	if err != nil {
		return err
	}
	p.Failure = "mismatch"
	if ref.Bounds().Size() != img.Bounds().Size() {
		return errors.New("golden size mismatch")
	}
	diff := visualoracle.CompareImages(ref, img, nil, 1, 2, 100)
	p.DeltaE = &diff.MeanDeltaE
	if diff.MeanDeltaE > o.MaxDeltaE {
		return fmt.Errorf("mean delta E %.3f exceeds %.3f", diff.MeanDeltaE, o.MaxDeltaE)
	}
	p.Failure = ""
	return nil
}
