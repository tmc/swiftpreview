package visualoracle

import (
	"image"
	"image/color"
	"image/draw"
	"strings"
)

// SheetPanel is one cell in a contact sheet rendered by StitchContactSheet.
type SheetPanel struct {
	Image image.Image
	Label string
	Badge string
	Pass  *bool
}

// AnnotatedBox describes a labeled colored rectangle to draw over an image.
type AnnotatedBox struct {
	Rect  [4]int      // x, y, w, h in image pixels
	Label string      // optional label drawn in a tag at the top-left
	Kind  string      // "ax_boxes", "lint", "diff", "human"
	Color color.NRGBA // optional override; when A == 0, derived from Kind
}

var (
	sheetBgColor     = color.NRGBA{R: 20, G: 22, B: 26, A: 255}
	sheetHeaderColor = color.NRGBA{R: 34, G: 38, B: 46, A: 255}
	sheetBorderColor = color.NRGBA{R: 56, G: 62, B: 74, A: 255}
	sheetTextColor   = color.NRGBA{R: 235, G: 238, B: 245, A: 255}
	sheetBadgeBg     = color.NRGBA{R: 52, G: 58, B: 70, A: 255}
	sheetPassColor   = color.NRGBA{R: 52, G: 211, B: 153, A: 255}
	sheetFailColor   = color.NRGBA{R: 248, G: 113, B: 113, A: 255}
)

// StitchContactSheet stitches panels into a dark-framed labeled grid or strip.
func StitchContactSheet(panels []SheetPanel, cols int) *image.NRGBA {
	if len(panels) == 0 {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	if cols <= 0 {
		cols = len(panels)
		if cols > 4 {
			cols = 4
		}
	}
	if cols > len(panels) {
		cols = len(panels)
	}
	rows := (len(panels) + cols - 1) / cols

	var cellW, cellH int
	for _, p := range panels {
		if p.Image == nil {
			continue
		}
		b := p.Image.Bounds()
		if b.Dx() > cellW {
			cellW = b.Dx()
		}
		if b.Dy() > cellH {
			cellH = b.Dy()
		}
	}
	if cellW < 120 {
		cellW = 120
	}
	if cellH < 60 {
		cellH = 60
	}

	const (
		pad     = 12
		headerH = 26
		border  = 1
	)
	tileW := cellW + 2*border
	tileH := headerH + cellH + 2*border
	outW := pad + cols*(tileW+pad)
	outH := pad + rows*(tileH+pad)

	dst := image.NewNRGBA(image.Rect(0, 0, outW, outH))
	fillRect(dst, dst.Bounds(), sheetBgColor)

	for idx, p := range panels {
		r := idx / cols
		c := idx % cols
		tx := pad + c*(tileW+pad)
		ty := pad + r*(tileH+pad)

		// Outer border frame.
		fillRect(dst, image.Rect(tx, ty, tx+tileW, ty+tileH), sheetBorderColor)
		// Header bar.
		fillRect(dst, image.Rect(tx+border, ty+border, tx+tileW-border, ty+border+headerH), sheetHeaderColor)
		// Panel canvas background.
		fillRect(dst, image.Rect(tx+border, ty+border+headerH, tx+tileW-border, ty+tileH-border), sheetBgColor)

		// Draw panel image centered inside cell area.
		if p.Image != nil && !p.Image.Bounds().Empty() {
			sb := p.Image.Bounds()
			ox := tx + border + (cellW-sb.Dx())/2
			oy := ty + border + headerH + (cellH-sb.Dy())/2
			draw.Draw(dst, image.Rect(ox, oy, ox+sb.Dx(), oy+sb.Dy()), p.Image, sb.Min, draw.Src)
		}

		// Render header label + optional badge + optional pass/fail glyph.
		fontScale := 2
		if cellW < 220 {
			fontScale = 1
		}
		textY := ty + border + (headerH-7*fontScale)/2
		rightEdge := tx + tileW - border - 8

		if p.Pass != nil {
			glyph := "✗"
			col := sheetFailColor
			if *p.Pass {
				glyph = "✓"
				col = sheetPassColor
			}
			gw := measureText(glyph, fontScale)
			rightEdge -= gw
			drawText(dst, rightEdge, textY, glyph, fontScale, col)
			rightEdge -= 6
		}

		if p.Badge != "" {
			bw := measureText(p.Badge, fontScale)
			pillW := bw + 8
			pillH := 7*fontScale + 4
			pillX := rightEdge - pillW
			pillY := ty + border + (headerH-pillH)/2
			if pillX > tx+border+20 {
				fillRect(dst, image.Rect(pillX, pillY, pillX+pillW, pillY+pillH), sheetBadgeBg)
				drawText(dst, pillX+4, textY, p.Badge, fontScale, sheetTextColor)
				rightEdge = pillX - 6
			}
		}

		if p.Label != "" {
			labelX := tx + border + 8
			maxLabelW := rightEdge - labelX
			label := truncateText(p.Label, maxLabelW, fontScale)
			drawText(dst, labelX, textY, label, fontScale, sheetTextColor)
		}
	}

	return dst
}

// CropAndZoom extracts rect ([4]int{x, y, w, h}) expanded by padPx from img,
// scales it by an integer nearest-neighbor zoom factor, and draws a crisp
// border rectangle around the original rect inside the zoomed crop.
func CropAndZoom(img image.Image, rect [4]int, padPx, zoom int, border color.NRGBA) *image.NRGBA {
	if img == nil || img.Bounds().Empty() {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	if padPx < 0 {
		padPx = 0
	}
	if zoom < 1 {
		zoom = 1
	}
	if border.A == 0 {
		border = color.NRGBA{R: 255, G: 59, B: 48, A: 255}
	}

	src := toNRGBA(img)
	b := src.Bounds()
	cropX0 := maxInt(b.Min.X, b.Min.X+rect[0]-padPx)
	cropY0 := maxInt(b.Min.Y, b.Min.Y+rect[1]-padPx)
	cropX1 := minInt(b.Max.X, b.Min.X+rect[0]+rect[2]+padPx)
	cropY1 := minInt(b.Max.Y, b.Min.Y+rect[1]+rect[3]+padPx)
	if cropX1 <= cropX0 || cropY1 <= cropY0 {
		cropX0, cropY0, cropX1, cropY1 = b.Min.X, b.Min.Y, b.Max.X, b.Max.Y
	}

	cw := cropX1 - cropX0
	ch := cropY1 - cropY0
	outW := cw * zoom
	outH := ch * zoom
	dst := image.NewNRGBA(image.Rect(0, 0, outW, outH))

	for y := 0; y < ch; y++ {
		for x := 0; x < cw; x++ {
			off := src.PixOffset(cropX0+x, cropY0+y)
			r, g, bl, a := src.Pix[off], src.Pix[off+1], src.Pix[off+2], src.Pix[off+3]
			for dy := 0; dy < zoom; dy++ {
				dstRow := (y*zoom + dy) * dst.Stride
				for dx := 0; dx < zoom; dx++ {
					doff := dstRow + (x*zoom+dx)*4
					dst.Pix[doff] = r
					dst.Pix[doff+1] = g
					dst.Pix[doff+2] = bl
					dst.Pix[doff+3] = a
				}
			}
		}
	}

	// Draw border around the original unpadded rect inside the zoomed output.
	bx := (b.Min.X + rect[0] - cropX0) * zoom
	by := (b.Min.Y + rect[1] - cropY0) * zoom
	bw := rect[2] * zoom
	bh := rect[3] * zoom
	if bw > 0 && bh > 0 {
		strokeRect(dst, image.Rect(bx, by, bx+bw, by+bh), maxInt(2, zoom), border)
	}
	return dst
}

// DrawAnnotations clones img and draws labeled colored bounding boxes directly
// onto the copy.
func DrawAnnotations(img image.Image, boxes []AnnotatedBox) *image.NRGBA {
	if img == nil || img.Bounds().Empty() {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	dst := toNRGBACopy(img)
	db := dst.Bounds()

	for _, box := range boxes {
		if box.Rect[2] <= 0 || box.Rect[3] <= 0 {
			continue
		}
		col := box.Color
		if col.A == 0 {
			col = annotationColor(box.Kind)
		}
		r := image.Rect(box.Rect[0], box.Rect[1], box.Rect[0]+box.Rect[2], box.Rect[1]+box.Rect[3])
		strokeRect(dst, r, 2, col)

		if box.Label != "" {
			const scale = 1
			tw := measureText(box.Label, scale)
			tagW := tw + 6
			tagH := 7*scale + 4
			tx := maxInt(db.Min.X, minInt(r.Min.X, db.Max.X-tagW))
			ty := r.Min.Y - tagH
			if ty < db.Min.Y {
				ty = r.Min.Y
			}
			fillRect(dst, image.Rect(tx, ty, tx+tagW, ty+tagH), col)
			textCol := color.NRGBA{R: 15, G: 18, B: 22, A: 255}
			drawText(dst, tx+3, ty+2, box.Label, scale, textCol)
		}
	}
	return dst
}

func annotationColor(kind string) color.NRGBA {
	switch strings.ToLower(strings.TrimSpace(kind)) {
	case "ax_boxes":
		return color.NRGBA{R: 56, G: 189, B: 248, A: 255}
	case "lint":
		return color.NRGBA{R: 251, G: 146, B: 60, A: 255}
	case "diff":
		return color.NRGBA{R: 248, G: 113, B: 113, A: 255}
	case "human":
		return color.NRGBA{R: 192, G: 132, B: 252, A: 255}
	default:
		return color.NRGBA{R: 52, G: 211, B: 153, A: 255}
	}
}

func fillRect(dst *image.NRGBA, r image.Rectangle, c color.NRGBA) {
	r = r.Intersect(dst.Bounds())
	if r.Empty() {
		return
	}
	for y := r.Min.Y; y < r.Max.Y; y++ {
		off := dst.PixOffset(r.Min.X, y)
		for x := r.Min.X; x < r.Max.X; x++ {
			dst.Pix[off] = c.R
			dst.Pix[off+1] = c.G
			dst.Pix[off+2] = c.B
			dst.Pix[off+3] = c.A
			off += 4
		}
	}
}

func strokeRect(dst *image.NRGBA, r image.Rectangle, thickness int, c color.NRGBA) {
	if thickness < 1 {
		thickness = 1
	}
	fillRect(dst, image.Rect(r.Min.X, r.Min.Y, r.Max.X, r.Min.Y+thickness), c)
	fillRect(dst, image.Rect(r.Min.X, r.Max.Y-thickness, r.Max.X, r.Max.Y), c)
	fillRect(dst, image.Rect(r.Min.X, r.Min.Y, r.Min.X+thickness, r.Max.Y), c)
	fillRect(dst, image.Rect(r.Max.X-thickness, r.Min.Y, r.Max.X, r.Max.Y), c)
}

func measureText(s string, scale int) int {
	n := len([]rune(s))
	if n == 0 {
		return 0
	}
	return (n*6 - 1) * scale
}

func truncateText(s string, maxPx, scale int) string {
	if maxPx <= 0 || scale <= 0 {
		return ""
	}
	runes := []rune(s)
	maxChars := (maxPx/scale + 1) / 6
	if len(runes) <= maxChars {
		return s
	}
	if maxChars <= 3 {
		if maxChars <= 0 {
			return ""
		}
		return string(runes[:maxChars])
	}
	return string(runes[:maxChars-3]) + "..."
}

func drawText(dst *image.NRGBA, x, y int, s string, scale int, c color.NRGBA) {
	if scale < 1 {
		scale = 1
	}
	b := dst.Bounds()
	cx := x
	for _, r := range s {
		glyph := glyph5x7(r)
		for row := 0; row < 7; row++ {
			bits := glyph[row]
			for col := 0; col < 5; col++ {
				if (bits>>(4-col))&1 == 0 {
					continue
				}
				px := cx + col*scale
				py := y + row*scale
				for dy := 0; dy < scale; dy++ {
					yy := py + dy
					if yy < b.Min.Y || yy >= b.Max.Y {
						continue
					}
					for dx := 0; dx < scale; dx++ {
						xx := px + dx
						if xx < b.Min.X || xx >= b.Max.X {
							continue
						}
						off := dst.PixOffset(xx, yy)
						dst.Pix[off] = c.R
						dst.Pix[off+1] = c.G
						dst.Pix[off+2] = c.B
						dst.Pix[off+3] = c.A
					}
				}
			}
		}
		cx += 6 * scale
	}
}

// Embedded compact 5x7 bitmap font (5 columns MSB-first, 7 rows).
var font5x7 = map[rune][7]uint8{
	' ':  {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00},
	'!':  {0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04},
	'"':  {0x0A, 0x0A, 0x00, 0x00, 0x00, 0x00, 0x00},
	'#':  {0x0A, 0x1F, 0x0A, 0x0A, 0x1F, 0x0A, 0x00},
	'$':  {0x04, 0x0F, 0x14, 0x0E, 0x05, 0x1E, 0x04},
	'%':  {0x18, 0x19, 0x02, 0x04, 0x08, 0x13, 0x03},
	'&':  {0x0C, 0x12, 0x14, 0x08, 0x15, 0x12, 0x0D},
	'\'': {0x04, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00},
	'(':  {0x02, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02},
	')':  {0x08, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08},
	'*':  {0x00, 0x04, 0x15, 0x0E, 0x15, 0x04, 0x00},
	'+':  {0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00},
	',':  {0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x08},
	'-':  {0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00},
	'.':  {0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C},
	'/':  {0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10},
	'0':  {0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E},
	'1':  {0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E},
	'2':  {0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F},
	'3':  {0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E},
	'4':  {0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02},
	'5':  {0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E},
	'6':  {0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E},
	'7':  {0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08},
	'8':  {0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E},
	'9':  {0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C},
	':':  {0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00},
	';':  {0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x04, 0x08},
	'<':  {0x02, 0x04, 0x08, 0x10, 0x08, 0x04, 0x02},
	'=':  {0x00, 0x00, 0x1F, 0x00, 0x1F, 0x00, 0x00},
	'>':  {0x08, 0x04, 0x02, 0x01, 0x02, 0x04, 0x08},
	'?':  {0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04},
	'@':  {0x0E, 0x11, 0x17, 0x15, 0x17, 0x10, 0x0E},
	'A':  {0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11},
	'B':  {0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E},
	'C':  {0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E},
	'D':  {0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C},
	'E':  {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F},
	'F':  {0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10},
	'G':  {0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F},
	'H':  {0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11},
	'I':  {0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E},
	'J':  {0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C},
	'K':  {0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11},
	'L':  {0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F},
	'M':  {0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11},
	'N':  {0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11},
	'O':  {0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E},
	'P':  {0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10},
	'Q':  {0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D},
	'R':  {0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11},
	'S':  {0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E},
	'T':  {0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04},
	'U':  {0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E},
	'V':  {0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04},
	'W':  {0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11},
	'X':  {0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11},
	'Y':  {0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04},
	'Z':  {0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F},
	'[':  {0x0E, 0x08, 0x08, 0x08, 0x08, 0x08, 0x0E},
	'\\': {0x10, 0x08, 0x08, 0x04, 0x02, 0x02, 0x01},
	']':  {0x0E, 0x02, 0x02, 0x02, 0x02, 0x02, 0x0E},
	'^':  {0x04, 0x0A, 0x11, 0x00, 0x00, 0x00, 0x00},
	'_':  {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x1F},
	'a':  {0x00, 0x00, 0x0E, 0x01, 0x0F, 0x11, 0x0F},
	'b':  {0x10, 0x10, 0x1E, 0x11, 0x11, 0x11, 0x1E},
	'c':  {0x00, 0x00, 0x0E, 0x10, 0x10, 0x11, 0x0E},
	'd':  {0x01, 0x01, 0x0F, 0x11, 0x11, 0x11, 0x0F},
	'e':  {0x00, 0x00, 0x0E, 0x11, 0x1F, 0x10, 0x0E},
	'f':  {0x06, 0x09, 0x08, 0x1C, 0x08, 0x08, 0x08},
	'g':  {0x00, 0x00, 0x0F, 0x11, 0x0F, 0x01, 0x0E},
	'h':  {0x10, 0x10, 0x16, 0x19, 0x11, 0x11, 0x11},
	'i':  {0x04, 0x00, 0x0C, 0x04, 0x04, 0x04, 0x0E},
	'j':  {0x02, 0x00, 0x06, 0x02, 0x02, 0x12, 0x0C},
	'k':  {0x10, 0x10, 0x12, 0x14, 0x18, 0x14, 0x12},
	'l':  {0x0C, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E},
	'm':  {0x00, 0x00, 0x1A, 0x15, 0x15, 0x11, 0x11},
	'n':  {0x00, 0x00, 0x16, 0x19, 0x11, 0x11, 0x11},
	'o':  {0x00, 0x00, 0x0E, 0x11, 0x11, 0x11, 0x0E},
	'p':  {0x00, 0x00, 0x1E, 0x11, 0x1E, 0x10, 0x10},
	'q':  {0x00, 0x00, 0x0F, 0x11, 0x0F, 0x01, 0x01},
	'r':  {0x00, 0x00, 0x16, 0x19, 0x10, 0x10, 0x10},
	's':  {0x00, 0x00, 0x0E, 0x10, 0x0E, 0x01, 0x1E},
	't':  {0x08, 0x08, 0x1C, 0x08, 0x08, 0x09, 0x06},
	'u':  {0x00, 0x00, 0x11, 0x11, 0x11, 0x13, 0x0D},
	'v':  {0x00, 0x00, 0x11, 0x11, 0x11, 0x0A, 0x04},
	'w':  {0x00, 0x00, 0x11, 0x11, 0x15, 0x15, 0x0A},
	'x':  {0x00, 0x00, 0x11, 0x0A, 0x04, 0x0A, 0x11},
	'y':  {0x00, 0x00, 0x11, 0x11, 0x0F, 0x01, 0x0E},
	'z':  {0x00, 0x00, 0x1F, 0x02, 0x04, 0x08, 0x1F},
	'|':  {0x04, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04},
	'·':  {0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00},
	'×':  {0x00, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x00},
	'Δ':  {0x04, 0x04, 0x0A, 0x0A, 0x11, 0x11, 0x1F},
	'✓':  {0x00, 0x01, 0x02, 0x14, 0x08, 0x00, 0x00},
	'✗':  {0x00, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x00},
}

func glyph5x7(r rune) [7]uint8 {
	if g, ok := font5x7[r]; ok {
		return g
	}
	return font5x7['?']
}
