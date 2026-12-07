---
name: rapid-preview-workflow
description: "The edit, render, inspect loop for iterating on SwiftUI views with the swiftpreview MCP tools (edit_and_render, render_preview, render_all_previews), interactive click, hover, drag, and OCR testing of the live preview window with the ax_* tools, plus a visual inspection checklist. Use when starting UI work on a .swift file with swiftpreview, when testing how a preview responds to input, or when deciding which tool to call next."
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
| `list_previews` | Enumerate `#Preview` blocks (names and indices) discovered in a Swift file. Accepts `dep_files`, `virtual_files`, `auto_spm`, and `jobs`. |
| `render_preview` | Compile and render a single `#Preview` to PNG/PDF/APNG; supports `variants` contact sheets, `audit`, `assert`, `reference_png` diffing, `spatial_graph`, `profile_graph`, `frames`, `actions`, `image_policy`, `gallery_tile`, `include_annotations`, and opt-in `backend: "xcode"`. |
| `render_all_previews` | Render every `#Preview` in a file in one call — ideal for verifying Light and Dark appearances or multiple states together. |
| `edit_and_render` | Apply a targeted edit to a Swift file (with optional `rollback_on_error: true`) and immediately re-render the chosen preview in a single cycle. |
| `compare_preview` | Diff two PNGs or render a `#Preview` against `reference_png`, returning `changed_pct`, `ssim`, `delta_e`, `hotspots`, assertion results, and an optional diff heatmap. |
| `show_preview` | Display or switch the `#Preview` in the live window (`swiftpreview mcp -window`), hot-patching in place to keep `@State`. |
| `run_code_snippet` | Compile and run a standalone Swift snippet without Xcode (`code`, optional `imports`, `timeout_seconds`), returning `stdout`, `stderr`, `exit_code`, `compile_ms`, `run_ms`. |
| `get_skill` | Read a built-in skill document (`preview-rules`, `swift-conventions`, `swift-charts-design`, `rapid-preview-workflow`, `swiftui-visual-qa`, `swiftui-gallery-annotations`). |

Core preview tools (`list_previews`, `render_preview`, `render_all_previews`, `edit_and_render`, `compare_preview`, `show_preview`, `run_code_snippet`) are tagged with `_meta["anthropic/alwaysLoad"]: true`, while the 23 `ax_*` tools stay deferred until needed so agent context stays lean.

### Render, QA, gallery & export options

- **`renderer` & `backend`**: defaults to `backend: "direct"` and `renderer: "hosting"` (persistent crash-isolated offscreen `NSHostingController` / `NSWindow`). Pass `backend: "xcode"` only when an `.xcodeproj` or iOS Simulator render via `xcrun mcpbridge` is explicitly required.
- **`variants`**: pass `variants: ["light", "dark", "large"]` (or `"compact"`, `"ax"`, `"fit"`, `"800x600"`) to render each variant and stitch a labeled contact sheet PNG.
- **`audit`, `assert` & `reference_png`**: set `audit: true` for WCAG contrast / HIG hit-target / overlap / clipping checks, `assert: ["not_blank", "no_placeholders", "contrast >= 4.5"]` for declarative gates, and `reference_png` (or `compare_preview`) for ΔE2000 / SSIM regression diffs.
- **`image_policy`**: set `"on_fail"` or `"never"` when running automated assertions to save vision tokens when checks pass.
- **`frames`, `actions` & `export_format`**: capture animation timestamps with `frames` or scripted click/drag/wait/snapshot reels with `actions`; set `export_format: "apng"` for lossless Display-P3 APNGs or `"pdf"` for crisp vector PDFs.
- **`fit`, `color_space`, `spatial_graph` & `profile_graph`**: `fit: true` sizes to intrinsic `fittingSize`; `color_space` defaults to `"p3"`; `spatial_graph: true` returns a compact element layout summary; `profile_graph: true` samples `AttributeGraph` counters.
- **Live gallery & human annotations**: set `gallery_tile: "<id>"` (or `SWIFTPREVIEW_GALLERY` env) to publish live cards to `swiftpreview gallery`; read MCP resource `preview://live/human-selection` (or pass `include_annotations: true`) to receive the human's latest click/marquee selection, `HitNode`, and 2× crop PNG.
- **`virtual_files`, `auto_spm`, `rollback_on_error`, `dep_files`, `jobs`**: test unsaved edits with `virtual_files`, rely on `auto_spm: true` inside SwiftPM packages, and pass `rollback_on_error: true` on `edit_and_render` to restore files if compilation fails.
- **CLI parity**: `swiftpreview render -inline` emits iTerm2/Kitty inline images; `swiftpreview test` runs `// swiftpreview:` pragma suites with `-json`, `-junit`, and `-golden-dir` (`-update`); `swiftpreview gallery` launches the live multi-agent gallery dashboard; `swiftpreview mcp -xcode-skills` surfaces exported Xcode 27.3 skills alongside built-in skills.

## Interactive testing in the live window

A PNG shows one frame. To check behavior (a button toggles state, a hover shows a chart tooltip, a drag moves a selection), run `swiftpreview mcp -window` and drive the live preview with the `ax_*` accessibility tools.

The `ax_*` tools are confined to the preview window: the server sets `app` to its own process and rejects any other app, so you can leave `app` out. Before any tool that clicks, types, drags, hovers, or scrolls, the server raises the window so pointer events land on it.

1. **Show the preview**: call `show_preview` or `edit_and_render` so the window shows the preview under test.
2. **Read the structure**: call `ax_tree` or `ax_snapshot` to see roles, labels, and frames; `ax_find` locates one element. Add `.accessibilityLabel` or `.accessibilityIdentifier` to views that are hard to find.
3. **Act**:
   - by element: `ax_click`, `ax_double_click`, `ax_type`, `ax_set_value`, `ax_perform_action`, `ax_scroll`, `ax_drag`;
   - by point in the window (charts, canvases, custom gestures): `ax_window_click`, `ax_window_hover`, `ax_window_drag`, `ax_window_drag_path`;
   - by visible text: `ax_ocr_click`, `ax_ocr_hover`.
4. **Verify**: `ax_ocr` reads rendered text (chart labels, tooltip values); `ax_screenshot` or `ax_appshot` captures the window, and `ax_ocr_diff` reports what text changed.
5. **Iterate**: fix the source with `edit_and_render`; the window hot-reloads, keeping `@State` when it can, so repeat step 3 to confirm.

Point coordinates for the `ax_window_*` tools are measured from the window's top-left corner, title bar included; `ax_ocr` reports text positions in the same space, so its results can be passed straight to `ax_window_click` or `ax_window_hover`.

The `ax_*` tools fail until the app that launched swiftpreview (the terminal or MCP client) has Accessibility permission in System Settings > Privacy & Security > Accessibility; screenshots and OCR also need Screen Recording permission. Report that to the user instead of retrying. Pass `-ax=false` to run without these tools.

## Visual inspection checklist

Check every rendered PNG against these criteria before calling a view done:

- **No clipping or overlap**: text is not truncated with `…`, chart axis labels do not collide, and strokes/points are not cut off at frame edges.
- **Typography hierarchy**: title, KPI callout, delta badge, and footnotes have clear weight/size separation; numeric values use `.monospacedDigit()`.
- **Spacing and alignment**: consistent outer padding, balanced vertical rhythm, aligned baselines across rows and legends.
- **Light and dark parity**: backgrounds, card borders, gridlines, and secondary labels remain legible in both `.light` and `.dark` color schemes.
- **Data fidelity**: chart scales, baselines, legends, and units match the plotted values without misleading truncation.
- **Motivated UI / restraint**: no tracked ALL-CAPS eyebrows above clear headers, no pulsing dots or `LIVE`/`ACTIVE`/`READY` pills on healthy states, no unprovoked indigo/purple glow gradients, no nested card-in-card chrome, no emojis in controls or headings, and plain literal copy.

## Fast-cycle habits

- Keep preview files focused and self-contained so `swift-frontend` + `ld` rebuilds stay sub-second.
- Make one targeted visual change per iteration (for example, fix axis headroom or adjust card padding) so each diff's effect is obvious in the PNG.
- Always fix compiler diagnostics first before tuning visual polish.
- Run `render_all_previews` as a final check whenever a file defines both Light and Dark `#Preview` blocks.
