# swiftpreview

`swiftpreview` compiles and renders unmodified SwiftUI `#Preview` files directly on macOS (`darwin/arm64`) without Xcode or cgo. It provides both a CLI and a Model Context Protocol (MCP) server for rapid agentic SwiftUI and Swift Charts iteration.

## Install / Build

```sh
CGO_ENABLED=0 go build -o swiftpreview .
```

## CLI Usage

```sh
# Run the MCP server over stdio
swiftpreview mcp

# Discover all #Preview blocks in one or more Swift files
swiftpreview list examples/charts/*.swift
swiftpreview list -json examples/charts/*.swift

# Render all #Preview blocks to PNGs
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
| `render_preview` | Compile and render one `#Preview` to PNG, returning JSON metadata and inline `image/png` content. |
| `render_all_previews` | Compile once and render every `#Preview` in the file set to PNGs in `out_dir`. |
| `edit_and_render` | Atomically edit a `.swift` file (`target`+`replacement` or `content`), compile (returning full `swiftc` diagnostics on failure), and return the rendered PNG in a single round-trip. |
| `list_skills` | List all embedded SwiftUI/Swift/Charts skill guides. |
| `get_skill` | Read the full markdown content of an embedded skill by name. |

## Baked-in Skills

All markdown skills in `skills/` are embedded in the binary and exposed three ways over MCP:

1. **MCP Prompts**: Registered with underscores (for example `preview_rules`, `swift_conventions`, `swift_charts_design`).
2. **MCP Resources**: Registered as `swiftpreview://skills/<name>` (`text/markdown`).
3. **MCP Tools**: Accessible via `list_skills` and `get_skill`.

## Examples

See `examples/charts` for SwiftUI + Swift Charts `#Preview` examples that can be listed and rendered directly with `swiftpreview`.
