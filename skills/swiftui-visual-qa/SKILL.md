---
name: swiftui-visual-qa
description: "Guide for automated visual QA of SwiftUI previews using compare_preview, WCAG/HIG audit, declarative assert expressions, variant contact sheets, animation frames/actions reels, and swiftpreview test. Use when verifying visual regressions, checking contrast or hit targets, writing // swiftpreview: pragmas, or running headless visual test suites."
---

# SwiftUI Visual QA with swiftpreview

Use `swiftpreview`'s built-in visual oracle to catch regressions, contrast failures, clipping, and broken interactions automatically — without spending vision tokens on passing checks.

## Perceptual diffing with `compare_preview`

Compare two PNGs directly, or render a `#Preview` against a `reference_png` baseline:

- Returns `changed_pct`, `ssim` (8×8 windowed), `delta_e` (CIELAB ΔE2000), `hotspots` (top-5 worst-matching regions mapped to accessibility elements), and an optional diff heatmap PNG.
- Pass `image_policy: "on_fail"` to attach the heatmap only when diff thresholds or assertions fail.

## WCAG & HIG `audit`

Set `audit: true` on `render_preview` or `edit_and_render` (or `// swiftpreview:audit AA` / `AAA` in source files) to detect:

- Blank frames and `ImageRenderer` yellow placeholder boxes
- Large uniform pure-black bar/region artifacts (`large_black_region`, such as macOS selected `List` rows or segmented `Picker` black rows)
- Intrinsic overflow/clipping (`intrinsic_overflow`) when a view's `fittingSize` exceeds the rendered frame
- Low text/control contrast against WCAG AA (4.5:1) or AAA (7:1)
- Undersized HIG hit targets
- Overlapping sibling elements and out-of-bounds clipping

When a view triggers `placeholder_yellow` or `large_black_region` in offscreen capture (for example `Chart3D`, segmented `Picker`, or selected `List` rows), re-render using hosted-window capture (`CaptureMode: "window"`).

## Declarative `assert` DSL

Pass `assert: [...]` to `render_preview`, `edit_and_render`, or `compare_preview` (or `// swiftpreview:assert <expr>` for `swiftpreview test`):

- `not_blank`, `has_marks` (verifies at least 120 non-background colored pixels, catching empty `Chart3D`/RealityKit plots), `no_placeholders`, `no_black_bars`, `no_overlaps`, `no_clipping` (checks both `out_of_bounds` and `intrinsic_overflow`)
- `colored_pixels >= 500`, `content_coverage >= 5.0` (percentage of non-background pixels; supports `>=`, `>`, `<=`, `<`)
- `contrast >= 4.5` (supports `>=`, `>`, `<=`, `<`)
- `text 'Submit' visible`, `role 'AXButton' exists`
- `ssim >= 0.98`, `delta_e <= 2.0`, `changed_pct <= 0.5`, `changed_from_prev`

Combine with `image_policy: "on_fail"` or `"never"` to keep agent turns lean when all assertions pass.

## Variant matrices & interaction reels

- **Variants**: pass `variants: ["light", "dark", "large"]` (also supports `"compact"`, `"ax"`, `"fit"`, `"800x600"`, or combos like `"dark-ax"`) to render each variant and stitch a single labeled contact sheet PNG.
- **Animation frames**: pass `frames: ["0.08s", "0.51s", "0.94s"]` (with optional `export_format: "apng"`) to capture multi-frame Display-P3 reels.
- **Headless actions**: pass `actions: [{"kind":"snapshot"}, {"kind":"click","label":"Toggle"}, {"kind":"wait","duration":"200ms"}, {"kind":"snapshot"}]` to verify stateful transitions without opening a window.
- **Vector export**: pass `export_format: "pdf"` for crisp resolution-independent PDFs.

## Running `swiftpreview test`

```bash
swiftpreview test ./Views
swiftpreview test -golden-dir ./goldens -update ./Views
swiftpreview test -golden-dir ./goldens -junit report.xml ./Views
swiftpreview test -json ./Views
```

`swiftpreview test` discovers all `.swift` files containing `#Preview`, parses `// swiftpreview:assert`, `// swiftpreview:variants`, `// swiftpreview:audit`, and `// swiftpreview:size` pragmas, compares against `-golden-dir`, and exits non-zero on any failure.
