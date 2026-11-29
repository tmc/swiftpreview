package visualoracle

import (
	"image"
	"math"
)

var srgbLinearLUT [256]float64

func init() {
	for i := 0; i < 256; i++ {
		v := float64(i) / 255.0
		if v <= 0.04045 {
			srgbLinearLUT[i] = v / 12.92
		} else {
			srgbLinearLUT[i] = math.Pow((v+0.055)/1.055, 2.4)
		}
	}
}

// RelativeLuminance returns the WCAG 2.1 relative luminance in [0, 1] for an
// 8-bit RGB triple using either Display-P3 (D65) or sRGB (BT.709) primaries.
func RelativeLuminance(r, g, b uint8, displayP3 bool) float64 {
	rl := srgbLinearLUT[r]
	gl := srgbLinearLUT[g]
	bl := srgbLinearLUT[b]
	if displayP3 {
		// Display-P3 (D65) Y row of the linear RGB -> CIE XYZ matrix.
		return 0.2289745640697488*rl + 0.6917385218365064*gl + 0.079286914093745*bl
	}
	return 0.2126*rl + 0.7152*gl + 0.0722*bl
}

// ContrastRatio returns the WCAG 2.1 contrast ratio between two relative
// luminances (in [1.0, 21.0]).
func ContrastRatio(l1, l2 float64) float64 {
	if l1 < l2 {
		l1, l2 = l2, l1
	}
	return (l1 + 0.05) / (l2 + 0.05)
}

// BoxContrast estimates the foreground-vs-background WCAG 2.1 contrast ratio
// within rect ([4]int{x, y, w, h} in image pixel coordinates) using 1D Otsu
// bimodal luminance thresholding.
func BoxContrast(img image.Image, rect [4]int, displayP3 bool) (float64, bool) {
	if img == nil {
		return 0, false
	}
	b := img.Bounds()
	x0 := maxInt(b.Min.X, b.Min.X+rect[0])
	y0 := maxInt(b.Min.Y, b.Min.Y+rect[1])
	x1 := minInt(b.Max.X, b.Min.X+rect[0]+rect[2])
	y1 := minInt(b.Max.Y, b.Min.Y+rect[1]+rect[3])
	if x1 <= x0 || y1 <= y0 || (x1-x0)*(y1-y0) < 4 {
		return 0, false
	}

	var counts [256]int
	var lumSum [256]float64
	total := 0

	switch m := img.(type) {
	case *image.NRGBA:
		for y := y0; y < y1; y++ {
			off := m.PixOffset(x0, y)
			for x := x0; x < x1; x++ {
				lum := RelativeLuminance(m.Pix[off], m.Pix[off+1], m.Pix[off+2], displayP3)
				bin := lumBin(lum)
				counts[bin]++
				lumSum[bin] += lum
				total++
				off += 4
			}
		}
	case *image.RGBA:
		for y := y0; y < y1; y++ {
			off := m.PixOffset(x0, y)
			for x := x0; x < x1; x++ {
				r, g, bl, _ := unpremul(m.Pix[off], m.Pix[off+1], m.Pix[off+2], m.Pix[off+3])
				lum := RelativeLuminance(r, g, bl, displayP3)
				bin := lumBin(lum)
				counts[bin]++
				lumSum[bin] += lum
				total++
				off += 4
			}
		}
	default:
		for y := y0; y < y1; y++ {
			for x := x0; x < x1; x++ {
				r16, g16, b16, a16 := img.At(x, y).RGBA()
				r, g, bl, _ := unpremul16(r16, g16, b16, a16)
				lum := RelativeLuminance(r, g, bl, displayP3)
				bin := lumBin(lum)
				counts[bin]++
				lumSum[bin] += lum
				total++
			}
		}
	}

	if total == 0 {
		return 0, false
	}

	var totalLum float64
	for i := 0; i < 256; i++ {
		totalLum += lumSum[i]
	}

	// Otsu 1D thresholding over the 256 luminance bins.
	bestVar := -1.0
	bestT := -1
	w0 := 0
	sum0 := 0.0
	for t := 0; t < 255; t++ {
		w0 += counts[t]
		sum0 += lumSum[t]
		if w0 == 0 {
			continue
		}
		w1 := total - w0
		if w1 == 0 {
			break
		}
		mu0 := sum0 / float64(w0)
		mu1 := (totalLum - sum0) / float64(w1)
		diff := mu0 - mu1
		between := float64(w0) * float64(w1) * diff * diff
		if between > bestVar {
			bestVar = between
			bestT = t
		}
	}

	if bestT < 0 {
		// Monochrome region: foreground and background are indistinguishable.
		return 1.0, true
	}

	wDark := 0
	sumDark := 0.0
	for i := 0; i <= bestT; i++ {
		wDark += counts[i]
		sumDark += lumSum[i]
	}
	wLight := total - wDark
	sumLight := totalLum - sumDark
	if wDark == 0 || wLight == 0 {
		return 1.0, true
	}

	meanDark := sumDark / float64(wDark)
	meanLight := sumLight / float64(wLight)
	return ContrastRatio(meanLight, meanDark), true
}

func lumBin(lum float64) int {
	b := int(math.Round(lum * 255.0))
	if b < 0 {
		return 0
	}
	if b > 255 {
		return 255
	}
	return b
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}
