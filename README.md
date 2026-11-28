# swiftpreview

`swiftpreview` compiles and renders unmodified SwiftUI `#Preview` files directly on macOS (`darwin/arm64`) without Xcode or cgo. It provides both a CLI and a Model Context Protocol (MCP) server for rapid agentic SwiftUI and Swift Charts iteration.

## Install / Build

```sh
CGO_ENABLED=0 go build -o swiftpreview .
```

## CLI Usage

```sh
# Run the MCP server over stdio (headless PNG mode)
swiftpreview mcp

# Run the MCP server with a live interactive macOS preview window synced to MCP edits
swiftpreview mcp -window examples/charts/WeatherAndStocksCharts.swift

# Open the live interactive macOS preview window directly (auto-reloads on save, preserves @State)
swiftpreview show examples/charts/WeatherAndStocksCharts.swift

# Discover all #Preview blocks in one or more Swift files
swiftpreview list examples/charts/*.swift
swiftpreview list -json examples/charts/*.swift

# Render all #Preview blocks to PNGs (or pass -window to open the interactive window)
swiftpreview render -out /tmp/previews -width 640 -height 480 -scale 2 -scheme dark examples/charts/*.swift

# List or print baked-in skills
swiftpreview skills
swiftpreview skills preview-rules
```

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
| `list_previews` | Compile `.swift` files and list discovered `#Preview` entries (`index`, `name`, `location`, `file_id`, `line`). |
| `render_preview` | Compile and render one `#Preview` to PNG, returning JSON metadata and inline `image/png` content (optional `show_window: true`). |
| `render_all_previews` | Compile once and render every `#Preview` in the file set to PNGs in `out_dir`. |
| `edit_and_render` | Atomically edit a `.swift` file (`target`+`replacement` or `content`), compile (returning full `swiftc` diagnostics on failure), and return the rendered PNG in a single round-trip (optional `show_window: true`). |
| `show_preview` | Compile and display (or hot-patch in place preserving `@State`) a `#Preview` in the live macOS window (`swiftpreview mcp -window`). |
| `list_skills` | List all embedded SwiftUI/Swift/Charts skill guides. |
| `get_skill` | Read the full markdown content of an embedded skill by name. |

## Baked-in Skills

Each skill in `skills/` is a directory holding a `SKILL.md` with YAML frontmatter (`name`, `description`), in the Agent Skills format. All of them are embedded in the binary and exposed over MCP:

1. **MCP Skills extension** (`io.modelcontextprotocol/skills`): declared in the server capabilities, with `skills/list` and `skills/get` returning each skill's frontmatter and a sha256 file manifest. Clients that support the extension load skills on demand.
2. **MCP Resources**: every skill file as `skill://<name>/<file>` (`text/markdown`), for example `skill://preview-rules/SKILL.md`.
3. **MCP Prompts**: registered with underscores (for example `preview_rules`, `swift_conventions`, `swift_charts_design`).
4. **MCP Tools**: `list_skills` and `get_skill`.

The go-sdk rejects methods it does not know, so `skills/list` and `skills/get` are answered by `mcpserver.SkillsTransport`, which wraps the stdio transport.

## Examples

See `examples/charts` for SwiftUI + Swift Charts `#Preview` examples that can be listed and rendered directly with `swiftpreview`.
