// Package previewtest provides Go testing helpers for rendering SwiftUI
// #Preview files with swiftpreview and asserting visual invariants on the
// resulting PNGs.
//
// Basic usage in a downstream repository's Go test:
//
//	func TestCardPreview(t *testing.T) {
//		res := previewtest.Render(t, "Card.swift", previewtest.Options{
//			Name:   "Revenue Card",
//			Scheme: "dark",
//			Fit:    true,
//		})
//		previewtest.AssertNotBlank(t, res.PNGPath)
//		previewtest.AssertNoPlaceholders(t, res.PNGPath)
//		previewtest.AssertMatchesGolden(t, res.PNGPath, "testdata/card.golden.png", 1.5)
//	}
//
// [Render] shells out to the swiftpreview binary (from [Options.Binary], the
// SWIFTPREVIEW_BIN environment variable, or PATH) using "swiftpreview render -json".
// The image assertion helpers operate directly on PNG files with no subprocesses
// or cgo.
package previewtest
