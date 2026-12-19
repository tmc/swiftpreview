# Changelog

## v0.1.0 (2026-12-19)

- List, render and run SwiftUI previews on Apple silicon Macs from the
  command line or an MCP client. Live previews stay mounted when a build fails.
- Resolve nested Swift dependencies, compile Metal shaders and watch shader
  files for live reload.
- Preserve transparent backgrounds in CLI and MCP captures. Use
  `swiftpreview render -transparent` for a transparent PNG.
- Run visual assertions, compare golden images and update passing cases
  with `swiftpreview test`.
