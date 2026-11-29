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
| `list_previews` | Enumerate `#Preview` blocks (names and indices) discovered in a Swift file. Accepts optional `dep_files` and `jobs`. |
| `render_preview` | Compile and render a single `#Preview` to PNG; returns metadata (`color_space`, `visual_lint`, optional `accessibility_tree`, `view_hierarchy`, `frame_paths`), the image path, inline PNG(s), and any compiler diagnostics. |
| `render_all_previews` | Render every `#Preview` in a file in one call — ideal for verifying Light and Dark appearances or multiple states together. |
| `edit_and_render` | Apply a targeted edit to a Swift file and immediately re-render the chosen preview in a single cycle. |
| `show_preview` | Display or switch the `#Preview` in the live window (`swiftpreview mcp -window`), hot-patching in place to keep `@State`. |
| `run_code_snippet` | Compile and run a standalone Swift snippet without Xcode (`code`, optional `imports`, `timeout_seconds`), returning `stdout`, `stderr`, `exit_code`, `compile_ms`, `run_ms`. |
| `get_skill` | Read a built-in skill document (`preview-rules`, `swift-conventions`, `swift-charts-design`, `rapid-preview-workflow`). |

Core preview tools (`list_previews`, `render_preview`, `render_all_previews`, `edit_and_render`, `show_preview`, `run_code_snippet`) are tagged with `_meta["anthropic/alwaysLoad"]: true`, while the 23 `ax_*` tools stay deferred until needed so agent context stays lean.

### Render & build options

- **`renderer`**: defaults to `"hosting"` (offscreen `NSHostingController` / `NSWindow`), which renders native AppKit controls (`Toggle`, `TextField`, `Slider`, `Picker`, `ScrollView`) faithfully. Pass `"imagerenderer"` to opt into SwiftUI `ImageRenderer`.
- **`fit`**: set `fit: true` to size each PNG to the view's intrinsic `fittingSize` instead of a fixed `width`/`height`.
- **`color_space`**: defaults to `"p3"` (Display-P3 ICC profile); pass `"srgb"` to export sRGB. Output JSON includes `color_space`.
- **`at` & `frames`**: pass `at` for a settle/animation wait duration before capture (e.g. `"0.5s"`), or `frames` (e.g. `["0.08s", "0.51s", "0.94s"]`) to capture multiple animation timestamps from one offscreen window and return `frame_paths` plus inline PNGs for every frame.
- **`include_accessibility_tree`, `include_view_hierarchy`, `accessibility_mode`**: capture the live offscreen `NSAccessibility` tree (`accessibility_tree`) and/or `NSView` subview hierarchy (`view_hierarchy`) alongside the PNG; `accessibility_mode: true` enables high-contrast accessibility appearance and automatically captures `accessibility_tree`.
- **`dep_files` & `jobs`**: pass shared token/model `.swift` files via `dep_files` so their compiled `.o` artifacts are cached separately for fast incremental rebuilds; set `jobs` to cap `swift-frontend` thread count under parallel swarms.
- **`visual_lint`**: `render_preview`, `edit_and_render`, and `render_all_previews` automatically report `visual_lint` (`blank_frame`, `placeholder_pixels`, `warnings`) to catch blank frames or `ImageRenderer` placeholders before spending a vision turn.
- **CLI parity, hook & live control**: `swiftpreview render` supports `-index`, `-name`, `-out-file`, `-renderer`, `-fit`, `-color-space`, `-at`, `-frames`, `-accessibility-tree`, `-view-hierarchy`, `-accessibility-mode`, `-dep`, `-jobs`, and `-json`; `swiftpreview hook` prints a Claude Code `PreToolUse` guard hook; `swiftpreview ctl` controls a running `swiftpreview show` window (`select`, `scheme`, `reload`, `screenshot`).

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

## Fast-cycle habits

- Keep preview files focused and self-contained so `swift-frontend` + `ld` rebuilds stay sub-second.
- Make one targeted visual change per iteration (for example, fix axis headroom or adjust card padding) so each diff's effect is obvious in the PNG.
- Always fix compiler diagnostics first before tuning visual polish.
- Run `render_all_previews` as a final check whenever a file defines both Light and Dark `#Preview` blocks.
