package capture

import (
	"context"
	"errors"
	"fmt"
	"image"
	"image/color/palette"
	"image/draw"
	"image/gif"
	"image/png"
	"io"
	"math"
	"os"
	"path/filepath"
)

// Series replays a matrix of fixture recipes in order, preserving successful
// siblings on failure. Each recipe gets a numbered directory and record.json.
// The output directory must be new so failed cases cannot leave stale PNGs.
func Series(ctx context.Context, root, binary, out string, recipes []Recipe) ([]Result, error) {
	if len(recipes) == 0 {
		return nil, errors.New("empty series")
	}
	if err := os.Mkdir(out, 0700); err != nil {
		return nil, err
	}
	var results []Result
	var errs []error
	for i, r := range recipes {
		if err := ctx.Err(); err != nil {
			return results, errors.Join(append(errs, err)...)
		}
		dir := filepath.Join(out, fmt.Sprintf("%03d", i))
		if err := os.Mkdir(dir, 0700); err != nil {
			return results, err
		}
		res, err := r.Replay(ctx, root, binary, dir)
		if err != nil {
			errs = append(errs, fmt.Errorf("case %d: %w", i, err))
			if res.Failure == "" {
				res.Failure = "case"
			}
		}
		results = append(results, res)
		if err := r.WriteRecord(ctx, filepath.Join(dir, "record.json"), res); err != nil {
			errs = append(errs, err)
		}
	}
	return results, errors.Join(errs...)
}

// Review writes a PNG contact sheet and an animated GIF, in result and
// preview order. The GIF uses a fixed 250 ms per image for inspection.
// Results must refer to caller-owned PNGs. Failed frames stop the export.
func Review(sheet, clip io.Writer, results []Result) error {
	var paths []string
	var width, height int
	for _, r := range results {
		if r.Failure != "" {
			return fmt.Errorf("failed case: %s", r.Failure)
		}
		for _, p := range r.Previews {
			if p.Error != "" || p.PNGPath == "" {
				return fmt.Errorf("missing image for %q", p.Name)
			}
			paths = append(paths, p.PNGPath)
			width = max(width, p.PixelWidth)
			height = max(height, p.PixelHeight)
		}
	}
	if width <= 0 || height <= 0 || len(paths) == 0 {
		return errors.New("no sized previews")
	}
	cols := int(math.Ceil(math.Sqrt(float64(len(paths)))))
	rows := (len(paths) + cols - 1) / cols
	if width > 65535 || height > 65535 || float64(width)*float64(height)*float64(cols)*float64(rows) > 64<<20 {
		return errors.New("contact sheet exceeds 64 megapixels")
	}
	grid := image.NewRGBA(image.Rect(0, 0, width*cols, height*rows))
	var anim gif.GIF
	for i, path := range paths {
		f, err := os.Open(path)
		if err != nil {
			return err
		}
		img, err := png.Decode(f)
		f.Close()
		if err != nil {
			return err
		}
		x, y := (width-img.Bounds().Dx())/2, (height-img.Bounds().Dy())/2
		rect := img.Bounds().Add(image.Pt(x, y))
		draw.Draw(grid, rect.Add(image.Pt(i%cols*width, i/cols*height)), img, image.Point{}, draw.Src)
		frame := image.NewPaletted(image.Rect(0, 0, width, height), palette.Plan9)
		draw.FloydSteinberg.Draw(frame, rect, img, image.Point{})
		anim.Image = append(anim.Image, frame)
		anim.Delay = append(anim.Delay, 25)
	}
	if err := png.Encode(sheet, grid); err != nil {
		return err
	}
	return gif.EncodeAll(clip, &anim)
}
