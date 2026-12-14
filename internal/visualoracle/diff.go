package visualoracle

import (
	"image"
	"image/color"
	"math"
	"sort"
)

// Hotspot identifies a UI node or image region with high perceptual divergence.
type Hotspot struct {
	Role       string  `json:"role"`
	Label      string  `json:"label,omitempty"`
	Rect       [4]int  `json:"rect"` // x, y, w, h in image pixels
	MeanDeltaE float64 `json:"mean_delta_e"`
	ChangedPct float64 `json:"changed_pct"`
}

// DiffReport summarizes pixel, perceptual (CIELAB ΔE2000), and structural
// (8x8 windowed SSIM) differences between a reference and candidate image.
type DiffReport struct {
	Passed             bool      `json:"passed"`
	SSIM               float64   `json:"ssim"`
	MeanDeltaE         float64   `json:"mean_delta_e"`
	ChangedPct         float64   `json:"changed_pct"`
	ChangedRect        [4]int    `json:"changed_rect"` // x, y, w, h in image pixels
	ColorSpaceMismatch bool      `json:"color_space_mismatch,omitempty"`
	Hotspots           []Hotspot `json:"hotspots,omitempty"`
}

// CompareImages compares refImg against candImg using per-channel tolerance,
// 8x8 windowed SSIM, CIELAB ΔE2000, and top-5 worst-matching Hotspots mapped
// onto nodes.
func CompareImages(refImg, candImg image.Image, nodes []Node, scale float64, pixelTol uint8, maxChangedPct float64) DiffReport {
	if scale <= 0 {
		scale = 1.0
	}
	if refImg == nil || candImg == nil || refImg.Bounds().Empty() || candImg.Bounds().Empty() {
		return DiffReport{Passed: false}
	}

	ref := toNRGBA(refImg)
	cand := toNRGBA(candImg)
	rb := ref.Bounds()
	cb := cand.Bounds()
	refW, refH := rb.Dx(), rb.Dy()
	candW, candH := cb.Dx(), cb.Dy()

	ovW := minInt(refW, candW)
	ovH := minInt(refH, candH)
	maxW := maxInt(refW, candW)
	maxH := maxInt(refH, candH)
	// The union excludes corners outside both images.
	totalPixels := refW*refH + candW*candH - ovW*ovH
	var deltaGrid []float32
	var changedGrid []uint8
	if len(nodes) > 0 {
		deltaGrid = make([]float32, ovW*ovH)
		changedGrid = make([]uint8, ovW*ovH)
	}

	var (
		changedCount int
		sumDeltaE    float64
		minX, minY   = maxW, maxH
		maxX, maxY   = -1, -1
	)

	refBase := ref.PixOffset(rb.Min.X, rb.Min.Y)
	candBase := cand.PixOffset(cb.Min.X, cb.Min.Y)

	for y := 0; y < ovH; y++ {
		rRow := ref.Pix[refBase+y*ref.Stride : refBase+y*ref.Stride+ovW*4]
		cRow := cand.Pix[candBase+y*cand.Stride : candBase+y*cand.Stride+ovW*4]
		gridRow := y * ovW
		for x := 0; x < ovW; x++ {
			off := x * 4
			r1, g1, b1, a1 := rRow[off], rRow[off+1], rRow[off+2], rRow[off+3]
			r2, g2, b2, a2 := cRow[off], cRow[off+1], cRow[off+2], cRow[off+3]
			if a1 == a2 && (a1 == 0 || r1 == r2 && g1 == g2 && b1 == b2) {
				continue
			}

			if absDiffU8(r1, r2) > pixelTol ||
				absDiffU8(g1, g2) > pixelTol ||
				absDiffU8(b1, b2) > pixelTol ||
				absDiffU8(a1, a2) > pixelTol {
				changedCount++
				if changedGrid != nil {
					changedGrid[gridRow+x] = 1
				}
				if x < minX {
					minX = x
				}
				if y < minY {
					minY = y
				}
				if x > maxX {
					maxX = x
				}
				if y > maxY {
					maxY = y
				}
			}

			de := pixelDelta(r1, g1, b1, a1, r2, g2, b2, a2)
			if deltaGrid != nil {
				deltaGrid[gridRow+x] = float32(de)
			}
			sumDeltaE += de
		}
	}

	// Count pixels outside the overlap when dimensions differ.
	extraPixels := totalPixels - ovW*ovH
	if extraPixels > 0 {
		changedCount += extraPixels
		sumDeltaE += float64(extraPixels) * 100.0
		if maxW > ovW {
			minX = min(minX, ovW)
			minY = 0
		}
		if maxH > ovH {
			minX = 0
			minY = min(minY, ovH)
		}
		maxX, maxY = maxW-1, maxH-1
	}

	var changedRect [4]int
	if maxX >= minX && maxY >= minY {
		changedRect = [4]int{minX, minY, maxX - minX + 1, maxY - minY + 1}
	}

	changedPct := float64(changedCount) / float64(totalPixels) * 100.0
	meanDeltaE := sumDeltaE / float64(totalPixels)
	ssim := computeWindowedSSIM(ref, cand, ovW, ovH)
	if extraPixels > 0 {
		// Scale SSIM proportionally to overlapping area when dimensions differ.
		ssim *= float64(ovW*ovH) / float64(totalPixels)
	}

	hotspots := computeHotspots(nodes, scale, ovW, ovH, deltaGrid, changedGrid, changedRect, changedPct, meanDeltaE)

	return DiffReport{
		Passed:      changedPct <= maxChangedPct,
		SSIM:        ssim,
		MeanDeltaE:  meanDeltaE,
		ChangedPct:  changedPct,
		ChangedRect: changedRect,
		Hotspots:    hotspots,
	}
}

// RenderDiffHeatmap renders a perceptual diff heatmap over a dimmed grayscale
// backdrop of candImg so UI layout remains legible underneath yellow/orange/red
// divergence highlights.
func RenderDiffHeatmap(refImg, candImg image.Image) *image.NRGBA {
	if refImg == nil && candImg == nil {
		return image.NewNRGBA(image.Rect(0, 0, 1, 1))
	}
	if refImg == nil {
		return toNRGBACopy(candImg)
	}
	if candImg == nil {
		return toNRGBACopy(refImg)
	}

	ref := toNRGBA(refImg)
	cand := toNRGBA(candImg)
	rb, cb := ref.Bounds(), cand.Bounds()
	refW, refH := rb.Dx(), rb.Dy()
	candW, candH := cb.Dx(), cb.Dy()
	outW, outH := maxInt(refW, candW), maxInt(refH, candH)

	out := image.NewNRGBA(image.Rect(0, 0, outW, outH))
	refBase := ref.PixOffset(rb.Min.X, rb.Min.Y)
	candBase := cand.PixOffset(cb.Min.X, cb.Min.Y)

	for y := 0; y < outH; y++ {
		outOff := y * out.Stride
		for x := 0; x < outW; x++ {
			inRef := x < refW && y < refH
			inCand := x < candW && y < candH
			if !inRef && !inCand {
				outOff += 4
				continue
			}
			if !inRef || !inCand {
				// Dimension mismatch region: highlight in vivid red-magenta.
				out.Pix[outOff] = 235
				out.Pix[outOff+1] = 45
				out.Pix[outOff+2] = 110
				out.Pix[outOff+3] = 255
				outOff += 4
				continue
			}

			rOff := refBase + y*ref.Stride + x*4
			cOff := candBase + y*cand.Stride + x*4
			r1, g1, b1, a1 := ref.Pix[rOff], ref.Pix[rOff+1], ref.Pix[rOff+2], ref.Pix[rOff+3]
			r2, g2, b2, a2 := cand.Pix[cOff], cand.Pix[cOff+1], cand.Pix[cOff+2], cand.Pix[cOff+3]

			if a1 == a2 && (a1 == 0 || r1 == r2 && g1 == g2 && b1 == b2) {
				// Dimmed grayscale backdrop (35% luma) for spatial context.
				gray := uint8(luma(cand.Pix[cOff:]) * 0.35)
				out.Pix[outOff] = gray
				out.Pix[outOff+1] = gray
				out.Pix[outOff+2] = gray
				out.Pix[outOff+3] = 255
			} else {
				de := pixelDelta(r1, g1, b1, a1, r2, g2, b2, a2)
				hr, hg, hb := heatmapColor(de)
				out.Pix[outOff] = hr
				out.Pix[outOff+1] = hg
				out.Pix[outOff+2] = hb
				out.Pix[outOff+3] = 255
			}
			outOff += 4
		}
	}
	return out
}

// pixelDelta compares translucent pixels over both black and white so
// changes in opacity remain visible even for black or white artwork.
func pixelDelta(r1, g1, b1, a1, r2, g2, b2, a2 uint8) float64 {
	if a1 == 255 && a2 == 255 {
		return deltaE2000RGB(r1, g1, b1, r2, g2, b2)
	}
	premul := func(c, alpha uint8) uint8 { return uint8((int(c)*int(alpha) + 127) / 255) }
	r1, g1, b1 = premul(r1, a1), premul(g1, a1), premul(b1, a1)
	r2, g2, b2 = premul(r2, a2), premul(g2, a2), premul(b2, a2)
	x, y := 255-a1, 255-a2
	return max(deltaE2000RGB(r1, g1, b1, r2, g2, b2), deltaE2000RGB(r1+x, g1+x, b1+x, r2+y, g2+y, b2+y))
}

// luma composites a pixel over neutral gray for structural comparison.
func luma(p []byte) float64 {
	y := 0.299*float64(p[0]) + 0.587*float64(p[1]) + 0.114*float64(p[2])
	if p[3] == 255 {
		return y
	}
	return 127.5 + (y-127.5)*float64(p[3])/255
}

// heatmapColor maps perceptual ΔE to a yellow -> orange -> red gradient.
func heatmapColor(de float64) (uint8, uint8, uint8) {
	if de <= 0 {
		return 60, 60, 60
	}
	// Normalize ΔE in [0, 40] -> [0, 1].
	t := de / 40.0
	if t > 1 {
		t = 1
	}
	// t=0: yellow (255, 224, 50) -> t=0.5: orange (255, 130, 24) -> t=1: red (255, 36, 36).
	if t < 0.5 {
		u := t * 2.0
		g := uint8(math.Round(224 + (130-224)*u))
		b := uint8(math.Round(50 + (24-50)*u))
		return 255, g, b
	}
	u := (t - 0.5) * 2.0
	g := uint8(math.Round(130 + (36-130)*u))
	b := uint8(math.Round(24 + (36-24)*u))
	return 255, g, b
}

func computeHotspots(nodes []Node, scale float64, w, h int, deltaGrid []float32, changedGrid []uint8, changedRect [4]int, changedPct, overallDeltaE float64) []Hotspot {
	if w <= 0 || h <= 0 {
		return nil
	}

	var hotspots []Hotspot
	for _, n := range nodes {
		if n.Width <= 0 || n.Height <= 0 || isContainerRole(n.Role) {
			continue
		}
		rect := nodeRectPx(n, scale)
		x0 := maxInt(0, rect[0])
		y0 := maxInt(0, rect[1])
		x1 := minInt(w, rect[0]+rect[2])
		y1 := minInt(h, rect[1]+rect[3])
		if x1 <= x0 || y1 <= y0 {
			continue
		}
		var (
			sumDE float64
			chg   int
			area  = (x1 - x0) * (y1 - y0)
		)
		for y := y0; y < y1; y++ {
			row := y * w
			for x := x0; x < x1; x++ {
				sumDE += float64(deltaGrid[row+x])
				chg += int(changedGrid[row+x])
			}
		}
		if sumDE == 0 && chg == 0 {
			continue
		}
		hotspots = append(hotspots, Hotspot{
			Role:       n.Role,
			Label:      nodeDisplayName(n),
			Rect:       [4]int{x0, y0, x1 - x0, y1 - y0},
			MeanDeltaE: sumDE / float64(area),
			ChangedPct: float64(chg) / float64(area) * 100.0,
		})
	}

	if len(hotspots) == 0 && changedPct > 0 && changedRect[2] > 0 && changedRect[3] > 0 {
		hotspots = append(hotspots, Hotspot{
			Role:       "region",
			Label:      "changed_bounds",
			Rect:       changedRect,
			MeanDeltaE: overallDeltaE,
			ChangedPct: changedPct,
		})
		return hotspots
	}

	sort.Slice(hotspots, func(i, j int) bool {
		if hotspots[i].MeanDeltaE != hotspots[j].MeanDeltaE {
			return hotspots[i].MeanDeltaE > hotspots[j].MeanDeltaE
		}
		return hotspots[i].ChangedPct > hotspots[j].ChangedPct
	})
	if len(hotspots) > 5 {
		hotspots = hotspots[:5]
	}
	return hotspots
}

// computeWindowedSSIM computes mean SSIM over 8x8 blocks on BT.601 luma.
func computeWindowedSSIM(ref, cand *image.NRGBA, w, h int) float64 {
	if w <= 0 || h <= 0 {
		return 0
	}
	const (
		c1 = 6.5025  // (0.01 * 255)^2
		c2 = 58.5225 // (0.03 * 255)^2
	)
	rb, cb := ref.Bounds(), cand.Bounds()
	refBase := ref.PixOffset(rb.Min.X, rb.Min.Y)
	candBase := cand.PixOffset(cb.Min.X, cb.Min.Y)

	var sumSSIM float64
	for by := 0; by < h; by += 8 {
		blockH := min(8, h-by)
		for bx := 0; bx < w; bx += 8 {
			blockW := min(8, w-bx)
			n := float64(blockW * blockH)
			var sumX, sumY, sumXX, sumYY, sumXY float64
			for dy := 0; dy < blockH; dy++ {
				rOff := refBase + (by+dy)*ref.Stride + bx*4
				cOff := candBase + (by+dy)*cand.Stride + bx*4
				for dx := 0; dx < blockW; dx++ {
					lx := luma(ref.Pix[rOff:])
					ly := luma(cand.Pix[cOff:])
					sumX += lx
					sumY += ly
					sumXX += lx * lx
					sumYY += ly * ly
					sumXY += lx * ly
					rOff += 4
					cOff += 4
				}
			}
			muX := sumX / n
			muY := sumY / n
			varX := sumXX/n - muX*muX
			varY := sumYY/n - muY*muY
			covXY := sumXY/n - muX*muY
			if varX < 0 {
				varX = 0
			}
			if varY < 0 {
				varY = 0
			}
			num := (2*muX*muY + c1) * (2*covXY + c2)
			den := (muX*muX + muY*muY + c1) * (varX + varY + c2)
			if den > 0 {
				sumSSIM += n * (num / den)
			} else {
				sumSSIM += n
			}

		}
	}
	return sumSSIM / float64(w*h)
}

// rgbToLab converts sRGB 8-bit channels to CIE L*a*b* (D65 illuminant).
func rgbToLab(r, g, b uint8) (L, a, lb float64) {
	rl := srgbLinearLUT[r]
	gl := srgbLinearLUT[g]
	bl := srgbLinearLUT[b]

	// Linear sRGB to CIE XYZ (D65).
	x := (0.4124564*rl + 0.3575761*gl + 0.1804375*bl) / 0.95047
	y := (0.2126729*rl + 0.7151522*gl + 0.0721750*bl) / 1.00000
	z := (0.0193339*rl + 0.1191920*gl + 0.9503041*bl) / 1.08883

	fx := labF(x)
	fy := labF(y)
	fz := labF(z)

	L = 116*fy - 16
	a = 500 * (fx - fy)
	lb = 200 * (fy - fz)
	return L, a, lb
}

func labF(t float64) float64 {
	const delta = 6.0 / 29.0
	const delta3 = delta * delta * delta
	if t > delta3 {
		return math.Cbrt(t)
	}
	return t/(3*delta*delta) + 4.0/29.0
}

// deltaE2000RGB computes CIEDE2000 perceptual color difference between two RGB colors.
func deltaE2000RGB(r1, g1, b1, r2, g2, b2 uint8) float64 {
	L1, a1, lb1 := rgbToLab(r1, g1, b1)
	L2, a2, lb2 := rgbToLab(r2, g2, b2)
	return deltaE2000(L1, a1, lb1, L2, a2, lb2)
}

func deltaE2000(L1, a1, b1, L2, a2, b2 float64) float64 {
	const (
		rad2deg = 180.0 / math.Pi
		deg2rad = math.Pi / 180.0
		pow25_7 = 6103515625.0 // 25^7
	)

	c1 := math.Hypot(a1, b1)
	c2 := math.Hypot(a2, b2)
	cBar := 0.5 * (c1 + c2)
	cBar7 := math.Pow(cBar, 7)
	g := 0.5 * (1 - math.Sqrt(cBar7/(cBar7+pow25_7)))

	a1p := (1 + g) * a1
	a2p := (1 + g) * a2
	c1p := math.Hypot(a1p, b1)
	c2p := math.Hypot(a2p, b2)

	h1p := hueAngleDeg(b1, a1p, rad2deg)
	h2p := hueAngleDeg(b2, a2p, rad2deg)

	dLp := L2 - L1
	dCp := c2p - c1p

	var dhp float64
	if c1p*c2p == 0 {
		dhp = 0
	} else {
		diff := h2p - h1p
		switch {
		case math.Abs(diff) <= 180:
			dhp = diff
		case diff > 180:
			dhp = diff - 360
		default:
			dhp = diff + 360
		}
	}
	dHp := 2 * math.Sqrt(c1p*c2p) * math.Sin(0.5*dhp*deg2rad)

	LBarp := 0.5 * (L1 + L2)
	CBarp := 0.5 * (c1p + c2p)

	var hBarp float64
	if c1p*c2p == 0 {
		hBarp = h1p + h2p
	} else if math.Abs(h1p-h2p) <= 180 {
		hBarp = 0.5 * (h1p + h2p)
	} else if h1p+h2p < 360 {
		hBarp = 0.5 * (h1p + h2p + 360)
	} else {
		hBarp = 0.5 * (h1p + h2p - 360)
	}

	T := 1 -
		0.17*math.Cos((hBarp-30)*deg2rad) +
		0.24*math.Cos((2*hBarp)*deg2rad) +
		0.32*math.Cos((3*hBarp+6)*deg2rad) -
		0.20*math.Cos((4*hBarp-63)*deg2rad)

	dTheta := 30 * math.Exp(-math.Pow((hBarp-275)/25, 2))
	CBarp7 := math.Pow(CBarp, 7)
	Rc := 2 * math.Sqrt(CBarp7/(CBarp7+pow25_7))
	l50 := LBarp - 50
	Sl := 1 + (0.015*l50*l50)/math.Sqrt(20+l50*l50)
	Sc := 1 + 0.045*CBarp
	Sh := 1 + 0.015*CBarp*T
	Rt := -math.Sin(2*dTheta*deg2rad) * Rc

	tL := dLp / Sl
	tC := dCp / Sc
	tH := dHp / Sh
	return math.Sqrt(tL*tL + tC*tC + tH*tH + Rt*tC*tH)
}

func hueAngleDeg(b, ap, rad2deg float64) float64 {
	if b == 0 && ap == 0 {
		return 0
	}
	h := math.Atan2(b, ap) * rad2deg
	if h < 0 {
		h += 360
	}
	return h
}

// toNRGBA returns img directly if it is already *image.NRGBA, else converts it.
func toNRGBA(img image.Image) *image.NRGBA {
	if m, ok := img.(*image.NRGBA); ok {
		return m
	}
	return toNRGBACopy(img)
}

func toNRGBACopy(img image.Image) *image.NRGBA {
	b := img.Bounds()
	dst := image.NewNRGBA(image.Rect(0, 0, b.Dx(), b.Dy()))
	for y := 0; y < b.Dy(); y++ {
		for x := 0; x < b.Dx(); x++ {
			c := color.NRGBAModel.Convert(img.At(b.Min.X+x, b.Min.Y+y)).(color.NRGBA)
			off := y*dst.Stride + x*4
			dst.Pix[off] = c.R
			dst.Pix[off+1] = c.G
			dst.Pix[off+2] = c.B
			dst.Pix[off+3] = c.A
		}
	}
	return dst
}
