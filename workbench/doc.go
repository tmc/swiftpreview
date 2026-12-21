// Package workbench embeds trusted SwiftUI previews in Go applications on
// Apple silicon Macs. Call Open once, then call Session.View or Session.Canvas
// from the host's render function. Run owns a window for standalone tools.
//
// Swift images remain mapped for the life of the process. Hot patches can
// invalidate other SwiftUI graphs. The underlying compiler sets the process
// SWIFTPREVIEW_METALLIB environment variable for shader builds. Use separate
// processes for conflicting shader libraries or untrusted preview code.
package workbench
