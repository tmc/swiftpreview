package visualoracle

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"hash/crc32"
	"image"
	"image/color/palette"
	"image/draw"
	"image/gif"
	"os"
)

// EncodeGIF quantizes frames to the Plan 9 palette and writes an animated GIF
// to path with delayCS (hundredths of a second) per frame.
func EncodeGIF(path string, frames []image.Image, delayCS int) error {
	if len(frames) == 0 {
		return fmt.Errorf("encode gif: no frames provided")
	}
	if delayCS <= 0 {
		delayCS = 10
	}

	out := &gif.GIF{
		Image: make([]*image.Paletted, len(frames)),
		Delay: make([]int, len(frames)),
	}
	for i, frame := range frames {
		if frame == nil || frame.Bounds().Empty() {
			return fmt.Errorf("encode gif: frame %d is empty", i)
		}
		b := frame.Bounds()
		pal := image.NewPaletted(image.Rect(0, 0, b.Dx(), b.Dy()), palette.Plan9)
		draw.FloydSteinberg.Draw(pal, pal.Bounds(), frame, b.Min)
		out.Image[i] = pal
		out.Delay[i] = delayCS
	}

	var buf bytes.Buffer
	if err := gif.EncodeAll(&buf, out); err != nil {
		return fmt.Errorf("encode gif: %w", err)
	}
	if err := os.WriteFile(path, buf.Bytes(), 0o644); err != nil {
		return fmt.Errorf("write gif: %w", err)
	}
	return nil
}

// EncodeAPNG assembles raw PNG frames into a lossless APNG file at path,
// preserving ancillary color-profile chunks (including Display-P3 iCCP/cICP)
// from frame 0.
func EncodeAPNG(path string, pngFrames [][]byte, delayMS int) error {
	data, err := AssembleAPNG(pngFrames, delayMS)
	if err != nil {
		return err
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		return fmt.Errorf("write apng: %w", err)
	}
	return nil
}

// AssembleAPNG combines one or more raw PNG byte slices into a valid APNG byte
// stream without re-encoding image data, preserving Display-P3 iCCP/cICP chunks.
func AssembleAPNG(pngFrames [][]byte, delayMS int) ([]byte, error) {
	if len(pngFrames) == 0 {
		return nil, fmt.Errorf("encode apng: no frames provided")
	}
	if delayMS <= 0 {
		delayMS = 100
	}
	if delayMS > 0xffff {
		delayMS = 0xffff
	}

	first, err := parsePNGChunks(pngFrames[0])
	if err != nil {
		return nil, fmt.Errorf("encode apng: frame 0: %w", err)
	}
	if len(first.ihdr) < 13 {
		return nil, fmt.Errorf("encode apng: frame 0 missing valid IHDR")
	}
	if len(first.idats) == 0 {
		return nil, fmt.Errorf("encode apng: frame 0 missing IDAT")
	}

	width := binary.BigEndian.Uint32(first.ihdr[0:4])
	height := binary.BigEndian.Uint32(first.ihdr[4:8])

	var out bytes.Buffer
	out.Write(pngSignature)

	// IHDR from frame 0.
	writePNGChunk(&out, "IHDR", first.ihdr)

	// Preserve color-profile and palette ancillary chunks before acTL/IDAT.
	for _, c := range first.ancillary {
		writePNGChunk(&out, c.typ, c.data)
	}

	// acTL: num_frames, num_plays (0 = infinite loop).
	var actl [8]byte
	binary.BigEndian.PutUint32(actl[0:4], uint32(len(pngFrames)))
	binary.BigEndian.PutUint32(actl[4:8], 0)
	writePNGChunk(&out, "acTL", actl[:])

	var seq uint32

	// Frame 0 uses fcTL + verbatim IDAT chunks (also serves as fallback PNG).
	writeFCTL(&out, seq, width, height, uint16(delayMS), 1000)
	seq++
	for _, idat := range first.idats {
		writePNGChunk(&out, "IDAT", idat)
	}

	// Subsequent frames use fcTL + fdAT chunks.
	for i := 1; i < len(pngFrames); i++ {
		fr, err := parsePNGChunks(pngFrames[i])
		if err != nil {
			return nil, fmt.Errorf("encode apng: frame %d: %w", i, err)
		}
		if !bytes.Equal(fr.ihdr, first.ihdr) {
			return nil, fmt.Errorf("encode apng: frame %d IHDR does not match frame 0", i)
		}
		if len(fr.idats) == 0 {
			return nil, fmt.Errorf("encode apng: frame %d missing IDAT", i)
		}

		writeFCTL(&out, seq, width, height, uint16(delayMS), 1000)
		seq++
		for _, idat := range fr.idats {
			payload := make([]byte, 4+len(idat))
			binary.BigEndian.PutUint32(payload[0:4], seq)
			copy(payload[4:], idat)
			writePNGChunk(&out, "fdAT", payload)
			seq++
		}
	}

	writePNGChunk(&out, "IEND", nil)
	return out.Bytes(), nil
}

type pngChunk struct {
	typ  string
	data []byte
}

type parsedPNG struct {
	ihdr      []byte
	ancillary []pngChunk
	idats     [][]byte
}

func parsePNGChunks(b []byte) (parsedPNG, error) {
	if len(b) < 8 || !bytes.Equal(b[:8], pngSignature) {
		return parsedPNG{}, fmt.Errorf("invalid png signature")
	}
	var p parsedPNG
	off := 8
	for off+12 <= len(b) {
		length := int(binary.BigEndian.Uint32(b[off : off+4]))
		typ := string(b[off+4 : off+8])
		dataStart := off + 8
		dataEnd := dataStart + length
		if length < 0 || dataEnd+4 > len(b) {
			return parsedPNG{}, fmt.Errorf("truncated %s chunk", typ)
		}
		data := b[dataStart:dataEnd]
		switch typ {
		case "IHDR":
			p.ihdr = data
		case "IDAT":
			p.idats = append(p.idats, data)
		case "iCCP", "cICP", "gAMA", "cHRM", "sRGB", "PLTE", "tRNS", "pHYs":
			p.ancillary = append(p.ancillary, pngChunk{typ: typ, data: data})
		case "IEND":
			return p, nil
		}
		off = dataEnd + 4
	}
	return p, nil
}

func writeFCTL(out *bytes.Buffer, seq, w, h uint32, delayNum, delayDen uint16) {
	var fctl [26]byte
	binary.BigEndian.PutUint32(fctl[0:4], seq)
	binary.BigEndian.PutUint32(fctl[4:8], w)
	binary.BigEndian.PutUint32(fctl[8:12], h)
	// x_offset=0, y_offset=0 (bytes 12..20 already zero).
	binary.BigEndian.PutUint16(fctl[20:22], delayNum)
	binary.BigEndian.PutUint16(fctl[22:24], delayDen)
	// dispose_op=0 (NONE), blend_op=0 (SOURCE).
	writePNGChunk(out, "fcTL", fctl[:])
}

func writePNGChunk(out *bytes.Buffer, typ string, data []byte) {
	var lenBuf [4]byte
	binary.BigEndian.PutUint32(lenBuf[:], uint32(len(data)))
	out.Write(lenBuf[:])
	out.WriteString(typ)
	out.Write(data)

	h := crc32.NewIEEE()
	_, _ = h.Write([]byte(typ))
	_, _ = h.Write(data)
	var crcBuf [4]byte
	binary.BigEndian.PutUint32(crcBuf[:], h.Sum32())
	out.Write(crcBuf[:])
}
