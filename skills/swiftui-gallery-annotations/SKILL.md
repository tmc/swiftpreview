---
name: swiftui-gallery-annotations
description: "Guide for live multi-agent SwiftUI preview galleries and bidirectional human click/marquee annotations via swiftpreview gallery, gallery_tile / tile_upsert, and the preview://live/human-selection MCP resource. Use when publishing previews to a shared gallery dashboard or responding to human visual feedback on a rendered preview."
---

# Live Multi-Agent Gallery & Human Annotations

`swiftpreview gallery` runs a live macOS dashboard displaying preview cards from one or more agents in real time, and lets a human click or marquee-select any region of a tile to send structured feedback back to the agent.

## Launching the gallery

```bash
swiftpreview gallery
# or pin an explicit socket path for multi-agent swarms:
swiftpreview gallery -ctl-socket /tmp/studio-gallery.sock
```

Export `SWIFTPREVIEW_GALLERY=/tmp/studio-gallery.sock` (and optional `SWIFTPREVIEW_AGENT_ID=worker-1`) in agent environments so every `render_preview` or `edit_and_render` call publishes automatically.

## Publishing tiles from MCP or CLI

- **MCP**: pass `gallery_tile: "revenue-card"` on `render_preview` or `edit_and_render` (or leave it empty when `SWIFTPREVIEW_GALLERY` is set to auto-publish under the preview name). The card updates with the latest PNG, compile/render latency, lint warnings, and assertion pass/fail counts.
- **CLI (`ctl`)**: push or inspect tiles over the Unix socket with `tile_upsert`, `tile_remove`, `tiles`, `annotations`, `annotate`, and `clear_annotations`.

## Reading human click/marquee feedback

When a human clicks or drags a marquee on a preview in `swiftpreview gallery` (or `swiftpreview show`) and leaves a note, `swiftpreview` writes `swiftpreview-annotations.json` containing:

- `preview_name`, `tile_id`, `file`, `note`
- `rect`: `[x, y, width, height]` in top-left preview points
- `hit_node`: deepest `NSAccessibility` element (`role`, `label`, `title`, `value`, frame) under the selection
- `crop_png_path`: 2× zoomed, red-bordered PNG crop centered on the selection

Read this feedback in two ways:

1. **MCP Resource**: read `preview://live/human-selection` to fetch the latest annotation and full history without adding extra tools.
2. **Inline on render**: pass `include_annotations: true` to `render_preview` or `edit_and_render` to attach live annotations alongside the render response.

## Feedback loop

1. Render and publish your component (`edit_and_render` with `gallery_tile`).
2. Read `preview://live/human-selection` when the user says they marked something in the gallery.
3. Inspect `latest.note`, `latest.hit_node`, and `latest.crop_png_path` to pinpoint the exact view and issue.
4. Apply the fix with `edit_and_render` — the gallery tile refreshes live so the human sees the update immediately.
