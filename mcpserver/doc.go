// Package mcpserver implements a Model Context Protocol (MCP) server for
// compiling, discovering, and rendering SwiftUI #Preview blocks without Xcode
// or cgo.
//
// The server exposes:
//   - Preview tools: list_previews, render_preview, render_all_previews, and
//     edit_and_render (atomic edit, compile, and PNG render in one call).
//   - Embedded guidance from [github.com/tmc/swiftpreview/skills] wired as
//     the MCP Skills extension, MCP prompts, MCP resources
//     (skill://<name>/SKILL.md), and MCP tools
//     (list_skills, get_skill).
//
// On macOS, swiftui.RenderPNG must execute on the main OS thread. Pass a
// [MainDispatcher.Dispatch] function in [Options.RenderOnMain] and run
// [MainDispatcher.Run] inside swiftui.Main while the MCP server runs on a
// background goroutine.
package mcpserver
