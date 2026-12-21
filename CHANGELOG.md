# Changelog

## v0.2.0 (2026-12-20)

- Embed live SwiftUI previews with `workbench.Run` or mount a session in a Go
  application. Keep the last successful build visible while editing and
  opt into live data with `swiftpreview show -live-data`.
- Collect feedback through `OnFeedback`, a JSON snapshot or the MCP resource
  `preview://live/human-selection`. Embedded sessions keep notes in memory
  by default.
- Use `capture.Render` outside tests, record fixture inputs and replay them
  with `swiftpreview replay`. The existing `previewtest.Render` helper uses
  the same renderer.
- Drive a standalone preview over its Unix socket with the `control` package.
  Wait for a build, select a preview, change appearance, capture or close.
- Try the live window and menu bar examples in `examples/devloop` on
  Apple silicon macOS. Use a Swift 6.2 or newer toolchain.

## v0.1.0 (2026-12-19)

- List, render and run SwiftUI previews on Apple silicon Macs from the
  command line or an MCP client. Live previews stay mounted when a build fails.
- Resolve nested Swift dependencies, compile Metal shaders and watch shader
  files for live reload.
- Preserve transparent backgrounds in CLI and MCP captures. Use
  `swiftpreview render -transparent` for a transparent PNG.
- Run visual assertions, compare golden images and update passing cases
  with `swiftpreview test`.
