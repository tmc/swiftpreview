# swiftpreview

`swiftpreview` compiles and renders unmodified SwiftUI `#Preview` files directly on macOS (`darwin/arm64`) without Xcode or cgo. It provides both a CLI and a Model Context Protocol (MCP) server for rapid agentic SwiftUI and Swift Charts iteration.

## Requirements

macOS on Apple silicon (`darwin/arm64`) with the Swift toolchain (Command Line
Tools or full Xcode): `swiftpreview` drives `swiftc` to compile previews, then
loads and hosts them from Go.

| Capability | Command Line Tools | Full Xcode |
| --- | --- | --- |
| `list`, `render`, `show`, `gallery`, `test`, `ctl`, `mcp`, `run_code_snippet` | Yes | Yes |
| Offscreen & hosted-window PNG / PDF / APNG capture | Yes | Yes |
| `ax_*` live-window tools (requires Accessibility / Screen Recording permission) | Yes | Yes |
| `backend: "xcode"` (Xcode Previews bridge) | No | Yes |
| `-xcode-skills` (mirror Xcode bundled skills) | No | Yes |

## Install

```sh
go install github.com/tmc/swiftpreview@latest
```

## Embed the development UI

On an Apple silicon Mac, call `workbench.Run("Card.swift")` from a Go
command's main goroutine to open a live window. In an existing application,
open a session once and return `s.View()` or `s.Canvas()` from the host's
render function. The [library guide](workbench/README.md) covers lifecycle,
data injection, capture and replay.

Try the [self-contained examples](examples/devloop) from this checkout.

```sh
cd examples/devloop
go run .         # pause and compare two routes at 500 ms
go run . -menu   # change a synthetic job queue in a popover
```

For isolated visual tests, use [capture.Render](capture/render.go) or the
[previewtest](previewtest) test helpers. Use [control.Connect](control/control.go)
to drive a running `swiftpreview show` process over its Unix socket.

## CLI Usage

```sh
# Run the MCP server over stdio (headless PNG mode)
swiftpreview mcp

# Run the MCP server with a live interactive macOS preview window synced to MCP edits
# (also registers ax_* accessibility tools for driving the window; -ax=false omits them)
swiftpreview mcp -window Card.swift

# Open the live interactive macOS preview window directly (auto-reloads on save, preserves @State)
swiftpreview show Card.swift

# Opt into live parameters and data for a Swift fixture
swiftpreview show -live-data examples/devloop/Live.swift

# Open the live multi-agent swarm gallery (Live SwiftUI / Snapshot toggle, ghost cursors, Agents & Annotations sidebar)
swiftpreview gallery

# Discover all #Preview blocks in one or more Swift files
swiftpreview list *.swift
swiftpreview list -json *.swift

# Render all #Preview blocks to PNGs (defaults to hosting renderer with Display-P3; -inline prints inline images in iTerm2/Kitty)
swiftpreview render -out /tmp/previews -width 640 -height 480 -scale 2 -scheme dark *.swift
swiftpreview render -inline Card.swift
swiftpreview render -transparent -fit Badge.swift
swiftpreview render -metal Shaders.metal EffectCard.swift

# Run declarative visual QA tests (// swiftpreview:assert, variants, audit, golden diffs)
swiftpreview test -json .

# Render a single #Preview auto-fitted to its intrinsic size with cached shared deps and textual trees
swiftpreview render -name "Primary Card" -fit -accessibility-tree -view-hierarchy -out-file /tmp/card.png -dep DesignTokens.swift -jobs 4 -json Card.swift

# Print a Claude Code PreToolUse guard hook nudging raw swiftc preview commands toward swiftpreview MCP
swiftpreview hook > ~/.claude/hooks/swiftpreview-guard.sh && chmod +x ~/.claude/hooks/swiftpreview-guard.sh

# Control a running `swiftpreview show` or `swiftpreview gallery` window over IPC
swiftpreview ctl select 1
swiftpreview ctl scheme light
swiftpreview ctl reload
swiftpreview ctl screenshot /tmp/live.png
swiftpreview ctl tiles
swiftpreview ctl cursor agent-1 weather 0.5 0.5 auditing "WCAG Check"
swiftpreview ctl annotations

# List or print baked-in skills (pass -xcode-skills on `swiftpreview mcp` to also mirror Xcode 27.3 skills)
swiftpreview skills
swiftpreview skills preview-rules
```

### Multi-file previews (`-dep` and `-module`)

When a preview references types or fixture data defined in sibling Swift files:

```sh
# Pass shared helper or fixture files explicitly (repeatable -dep)
swiftpreview render -dep DesignTokens.swift -dep Fixtures.swift Card.swift

# Compile an entire directory as one Swift module while rendering a target file
swiftpreview render -module ./Sources/Cards ./Sources/Cards/Card.swift
```

Inside a Swift Package Manager project (`Package.swift`), AutoSPM automatically discovers sibling target `.swift` and `.metal` files and `.build/` search paths. You can also declare dependencies at the top of a preview file with `// swiftpreview:dep DesignTokens.swift` and `// swiftpreview:metal Shaders.metal`, or enable transparent-background capture with `-transparent` / `// swiftpreview:transparent`.

### Metal shaders (`-metal` and `// swiftpreview:metal`)

Pass `.metal` shader files via repeatable `-metal` (on `render`, `list`, `show`, `test`), via `// swiftpreview:metal Shaders.metal`, or via `-module <dir>` / AutoSPM discovery. `swiftpreview` compiles `.metal` sources into a cached `default.metallib` for SwiftUI `ShaderLibrary` (`.colorEffect`, `.layerEffect`, `.distortionEffect`) and `MTLDevice.makeLibrary(URL:)` (`SWIFTPREVIEW_METALLIB`), and `swiftpreview show` watches `.metal` files for live reload.

### Offscreen vs. live-window rendering

Offscreen `NSHostingView` captures (`swiftpreview render`, headless MCP) are fast and scriptable, but macOS AppKit behaves slightly differently when a view is not hosted in a key window:

- **Active key appearance**: offscreen views are never the key window, so prominent buttons, toggles, and accent tints can appear slightly muted compared to `swiftpreview show`.
- **Hosted-window capture (`CaptureMode: "window"`)**: views that rely on a real window backing store — such as `Chart3D`, segmented `Picker`, selected `List` rows (which can otherwise draw a black selection bar), or `.chartScrollableAxes` — render accurately when captured in hosted-window mode (`CaptureMode: "window"`).
- **Window chrome & presenters**: `.toolbar` / `.navigationTitle` require window-chrome capture, and modal presenters (`.sheet`, `.popover`, `.alert`) only appear in a live hosted window rather than offscreen bitmaps.

### Visual audits: CLI vs. MCP

| Check | `swiftpreview render` | `swiftpreview test` | MCP (`render_preview` / `compare_preview` / `edit_and_render`) |
| --- | --- | --- | --- |
| Blank frame & placeholder-yellow lint (`visual_lint`) | Yes (`-json` / stderr warnings) | Yes (`// swiftpreview:audit`) | Yes |
| Large pure-black region lint (`large_black_region`) | Yes | Yes (`no_black_bars`) | Yes |
| Intrinsic overflow/clipping lint (`intrinsic_overflow`) | Yes (when fitting size exceeds frame) | Yes (`no_clipping`) | Yes |
| WCAG 2.1 contrast, HIG hit targets, sibling overlaps, out-of-bounds | No (use `test` or MCP) | Yes (`// swiftpreview:audit AA\|AAA`) | Yes (`audit: true`) |
| Declarative assertions (`not_blank`, `has_marks`, `no_black_bars`, `colored_pixels`, `content_coverage`, `contrast`, `text`, `role`, `ssim`, `delta_e`) | No | Yes (`// swiftpreview:assert`) | Yes (`assert: [...]`) |
| Perceptual golden diff (`ssim`, `delta_e`, `changed_pct`, hotspots) | No | Yes (`-golden-dir`) | Yes (`compare_preview` / `reference_png`) |
| Go test integration (`package previewtest`) | — | Wraps `render -json` + PNG assertions | — |

### Running visual checks

Place assertions immediately above a preview to check each variant.

```swift
import SwiftUI

// swiftpreview:variants light,dark
// swiftpreview:assert not_blank
// swiftpreview:assert no_clipping
#Preview("Card") {
    Text("Hello").padding()
}
```

```sh
swiftpreview test -golden-dir goldens -update Card.swift
swiftpreview test -golden-dir goldens -json -junit results.xml Card.swift
```

Each passing case replaces its golden PNG atomically. A failed assertion leaves
that case's baseline intact. Use a file for JUnit when JSON owns stdout.
The JSON report includes paths to temporary PNGs for inspection.

`// swiftpreview:audit AA` and `AAA` check accessibility frames and estimate
contrast from rendered pixels. SwiftPreview uses frame height as a proxy for
text size, so review flagged controls visually. An explicit assertion such as
`// swiftpreview:assert contrast >= 4.5` checks every measured text or button
region and fails when there are no measurements. Comparing two PNG files
alone supplies no accessibility frames.

## MCP Server Configuration

Configure your MCP client (Claude Code, Cursor, Antigravity, etc.) to launch `swiftpreview mcp` over stdio:

```json
{
  "mcpServers": {
    "swiftpreview": {
      "command": "/path/to/swiftpreview",
      "args": ["mcp"]
    }
  }
}
```

## MCP Tools

| Tool | Description |
| --- | --- |
| `list_previews` | Compile `.swift` files (with optional `dep_files`, `metal_files`, and `jobs`) and list discovered `#Preview` entries (`index`, `name`, `location`, `file_id`, `line`). |
| `render_preview` | Compile and render one `#Preview` (defaults to `renderer: "hosting"` and `color_space: "p3"`; supports `fit`, `transparent_background`, `metal_files`, `at`, `frames`, `actions`, `variants`, `reference_png`, `audit`, `assert`, `spatial_graph`, `profile_graph`, `image_policy`, `export_format` (`png`/`pdf`/`apng`), `virtual_files`, `auto_spm`, `gallery_tile`, `agent_id`, `backend` (`direct`/`xcode`), `include_accessibility_tree`, `include_view_hierarchy`, `accessibility_mode`, `include_annotations`, `dep_files`, `jobs`, `show_window`), auto-publishing to a running `swiftpreview gallery` with live ghost cursors. |
| `render_all_previews` | Compile once and render every `#Preview` in the file set to PNGs in `out_dir` with `color_space` and `visual_lint` per preview. |
| `edit_and_render` | Atomically edit a `.swift` file (`target`+`replacement` or `content`, with optional `rollback_on_error`), compile (returning structured SwiftUI diagnostics on failure), and return the rendered output, visual QA results, and optional trees/frames in a single round-trip. |
| `compare_preview` | Compare two PNGs or render a `#Preview` against a `reference_png` using `internal/visualoracle` (`changed_pct`, `ssim`, `delta_e`, node-mapped `hotspots`, declarative `assert`, and optional diff heatmap image). |
| `show_preview` | Compile and display (or hot-patch in place preserving `@State`) a `#Preview` in the live macOS window (`swiftpreview mcp -window`). |
| `run_code_snippet` | Compile and execute a standalone Swift snippet without Xcode (`code`, optional `imports`, `timeout_seconds`), returning `stdout`, `stderr`, `exit_code`, `compile_ms`, and `run_ms`. |
| `list_skills` | List all embedded SwiftUI/Swift/Charts/Visual QA/Gallery skill guides (and optional Xcode 27.3 skills with `-xcode-skills`). |
| `get_skill` | Read the full markdown content of an embedded skill by name. |

Core preview tools (`list_previews`, `render_preview`, `render_all_previews`, `edit_and_render`, `compare_preview`, `show_preview`, `run_code_snippet`) carry `_meta["anthropic/alwaysLoad"]: true`, while the 23 `ax_*` live-window tools remain deferred to keep agent context lean. Human click/marquee selections from the gallery are exposed as the `preview://live/human-selection` MCP resource.

Headless MCP compilation, `#Preview` discovery, and offscreen PNG rendering run in crash-isolated worker subprocesses so Swift runtime traps return structured tool errors without terminating the MCP server.

### Accessibility tools for the live window

With `swiftpreview mcp -window`, the server also registers a subset of the [axmcp](https://github.com/tmc/axmcp) accessibility tools so an agent can click, hover, drag, type into, read, and capture the live preview, for example to check that a button toggles `@State` or that a chart shows a tooltip on hover. Pass `-ax=false` to leave them out.

The `ax_*` tools are confined to the preview window. The server sets each call's `app` to its own process and rejects any other app, and it raises the window before any tool that clicks, types, drags, hovers, or scrolls, so real pointer events cannot land on another app's window. Pointer tools still move the real mouse pointer.

| Purpose | Tools |
| --- | --- |
| Inspect | `ax_tree`, `ax_find`, `ax_snapshot`, `ax_focus`, `ax_list_windows` |
| Act on elements | `ax_click`, `ax_double_click`, `ax_type`, `ax_set_value`, `ax_perform_action`, `ax_scroll`, `ax_drag` |
| Act on window points | `ax_window_click`, `ax_window_hover`, `ax_window_drag`, `ax_window_drag_path`, `ax_window_raise` |
| Read text | `ax_ocr`, `ax_ocr_diff`, `ax_ocr_click`, `ax_ocr_hover` |
| Capture | `ax_screenshot`, `ax_appshot` |

Not registered: app enumeration and pipelines (`ax_apps`, `ax_pipe`), menus and key combinations that could quit or close the server's window (`ax_menu`, `ax_menu_read`, `ax_keystroke`), window move, close, and minimize (`ax_window_move`, `ax_window_action`), and zoom gestures (`ax_zoom`, `ax_pinch`). `ax_action_screenshot` and `ax_ocr_action_diff` are also left out, because their actions must run on the main thread, which would then be blocked while they wait to capture.

The tools need Accessibility permission (System Settings > Privacy & Security > Accessibility) for the app that launches `swiftpreview`, such as your terminal or MCP client. Screenshots and OCR also need Screen Recording permission.

## Baked-in Skills

Each skill in `skills/` is a directory holding a `SKILL.md` with YAML frontmatter (`name`, `description`), in the Agent Skills format. All of them are embedded in the binary and exposed over MCP:

1. **MCP Skills extension** (`io.modelcontextprotocol/skills`): declared in the server capabilities, with `skills/list` and `skills/get` returning each skill's frontmatter and a sha256 file manifest. Clients that support the extension load skills on demand.
2. **MCP Resources**: every skill file as `skill://<name>/<file>` (`text/markdown`), for example `skill://preview-rules/SKILL.md`.
3. **MCP Prompts**: registered with underscores (for example `preview_rules`, `swift_conventions`, `swift_charts_design`).
4. **MCP Tools**: `list_skills` and `get_skill`.

The go-sdk rejects methods it does not know, so `skills/list` and `skills/get` are answered by `mcpserver.SkillsTransport`, which wraps the stdio transport.

## Examples

The examples live on the `examples` branch, built on the current core. Check it out with `git switch examples` (or `git fetch origin examples && git switch examples`):

| Directory | Contents |
| --- | --- |
| `examples/charts` | Swift Charts previews: product charts, API limits, generative and simulation charts |
| `examples/agentui` | SwiftUI ports of the shadcn/ui AI Elements |
| `examples/agentsession` | An agent session rendered with agentui |
| `examples/notebooklm` | Views of a NotebookLM Mac app |
| `examples/swarmui` | Swarm session overview and analysis controls |
| `examples/showcase` | Animated Canvas and TimelineView previews |
| `examples/benchstat` | benchstat output and an agent trajectory rendered as previews |

```sh
git switch examples
swiftpreview list examples/charts/*.swift
```
