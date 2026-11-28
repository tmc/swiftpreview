---
name: rapid-preview-workflow
description: "The edit, render, inspect loop for iterating on SwiftUI views with the swiftpreview MCP tools (edit_and_render, render_preview, render_all_previews), plus a visual inspection checklist. Use when starting UI work on a .swift file with swiftpreview, or when deciding which tool to call next."
---

# Rapid Visual Iteration Workflow with swiftpreview

`swiftpreview` lets agents iterate on SwiftUI views and charts in ~1 second per cycle without Xcode: edit Swift source, render PNG snapshots via MCP, visually inspect the image, and refine.

## Core iteration loop

1. **Load guidance**: call `get_skill` for `preview-rules`, `swift-conventions`, or `swift-charts-design` before authoring non-trivial views.
2. **Discover previews**: call `list_previews` on the target `.swift` file to see available `#Preview` names and indices.
3. **Render baseline**: call `render_preview` for one `#Preview` or `render_all_previews` for every `#Preview` in the file (e.g., Light + Dark variants).
4. **Inspect the PNG**: view the rendered image directly — never assume a build that compiles also looks right.
5. **Edit and re-render**: call `edit_and_render` to apply a focused source change and immediately produce the updated PNG in one round-trip.
6. **Repeat** until layout, typography, spacing, and contrast pass visual inspection.

## MCP tools

| Tool | When to use |
| --- | --- |
| `list_previews` | Enumerate `#Preview` blocks (names and indices) discovered in a Swift file. |
| `render_preview` | Compile and render a single `#Preview` to PNG; returns the image path and any compiler diagnostics. |
| `render_all_previews` | Render every `#Preview` in a file in one call — ideal for verifying Light and Dark appearances or multiple states together. |
| `edit_and_render` | Apply a targeted edit to a Swift file and immediately re-render the chosen preview in a single cycle. |
| `get_skill` | Read a built-in skill document (`preview-rules`, `swift-conventions`, `swift-charts-design`, `rapid-preview-workflow`). |

## Visual inspection checklist

Check every rendered PNG against these criteria before calling a view done:

- **No clipping or overlap**: text is not truncated with `…`, chart axis labels do not collide, and strokes/points are not cut off at frame edges.
- **Typography hierarchy**: title, KPI callout, delta badge, and footnotes have clear weight/size separation; numeric values use `.monospacedDigit()`.
- **Spacing and alignment**: consistent outer padding, balanced vertical rhythm, aligned baselines across rows and legends.
- **Light and dark parity**: backgrounds, card borders, gridlines, and secondary labels remain legible in both `.light` and `.dark` color schemes.
- **Data fidelity**: chart scales, baselines, legends, and units match the plotted values without misleading truncation.

## Fast-cycle habits

- Keep preview files focused and self-contained so `swift-frontend` + `ld` rebuilds stay sub-second.
- Make one targeted visual change per iteration (for example, fix axis headroom or adjust card padding) so each diff's effect is obvious in the PNG.
- Always fix compiler diagnostics first before tuning visual polish.
- Run `render_all_previews` as a final check whenever a file defines both Light and Dark `#Preview` blocks.
