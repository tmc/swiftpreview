# swiftpreview gaps found building the NotebookLM views

Each entry says what fails, a minimal repro, and what the views do about it.
The views keep the real API in every case; only previews work around it.

## List row tagged directly on a custom view crashes

Inside `List(selection:)`, `.tag` applied directly to a custom `View`
struct aborts the render with `SwiftUI/TableViewListCore_Mac2.swift:5556:
Fatal error`. It is caused by `-enable-implicit-dynamic`, which swiftpreview
passes so it can hot-patch bodies: `swiftc -Xfrontend -enable-implicit-dynamic`
on the program below crashes the same way, and plain `swiftc` does not.

	struct Row: View { var t: String; var body: some View { Text(t) } }
	List(selection: $sel) {
	    ForEach(["x", "y"], id: \.self) { s in Row(t: s).tag(s) } // crashes
	}

Wrapping the row first, `HStack { Row(t: s) }.tag(s)`, or using
`NavigationLink(value:)` avoids it. Workspace.swift's sidebar does this.
Fixing it in swiftpreview means changing how bodies are made replaceable,
which is not a small change.

## Selected List rows draw as a black bar

The selection highlight of a `List(selection:)` row is drawn solid black and
hides the row's text. Plain AppKit `cacheDisplay(in:to:)` of an offscreen
`NSHostingView` does the same, so this is the capture path, not the
compile: the selection material is not drawn into the cached bitmap.
Visible in the "Window" previews (the selected notebook in the sidebar).

## NavigationSplitView ignores dark appearance

With the window's appearance set to Dark Aqua, a `NavigationSplitView`
draws its detail column white and its sidebar text black. Views that are
not in a split view render dark correctly. The window-scale previews are
rendered light; notebooklm_test.go renders everything light.

## Window chrome is not drawn

`.toolbar`, `.navigationTitle`, and `.navigationSubtitle` do not draw: the
offscreen host has no window toolbar. `.searchable(placement: .sidebar)`
does draw. The views declare their toolbars for a real window; panes also
have in-content headers (PaneHeader), which are part of the design, not a
substitute for the toolbar.

## Sheets, popovers, and alerts render blank

A view presenting `.sheet(isPresented: .constant(true))` renders as a blank
window, without even the presenting view. Every sheet and popover body
(add source, share, configure chat, customize studio output, citation card)
is its own view with its own preview.

## TabView's tab bar does not draw

	TabView {
	    Text("one").tabItem { Text("General") }
	    Text("two").tabItem { Text("Account") }
	}

renders a stub with one blank segment and a truncated label, with
`.tabItem` and with the `Tab` API. SettingsView keeps its real `TabView`;
the Settings previews render each pane under a drawn tab strip
(SettingsPreviewWindow in Settings.swift).

## Controls render inactive

The offscreen window is never key, so `.borderedProminent` buttons, switches,
and linear `ProgressView` tints draw in their inactive gray. Usage meters in
Settings are drawn as capsules so their levels keep their color.

## The CLI crops to 640x480 unless asked to fit

`swiftpreview render` ignores a preview root's `.frame` and renders 640x480
unless `-fit` or `-width`/`-height` is given. Window-sized previews need
`-fit`.

## Capsule strokes draw stray ticks

`Capsule().strokeBorder(...)`, `.stroke(...)`, and a `RoundedRectangle`
whose radius is about half its height leave small vertical tick marks on
the straight left and right edges. `Circle`, small radii, `Canvas` path
strokes, and `.drawingGroup()` are fine.

	Capsule().strokeBorder(Color.blue, lineWidth: 1).frame(width: 160, height: 30)

MindMap.swift outlines its nodes with a `Canvas` path (MindMapOutline).

## A segmented Picker header went black in the composed window

In the "Window" previews, a 40-point row holding a segmented `Picker` and a
borderless button at the top of the detail column rendered as a solid black
bar after the 1.5 s wait. It was not isolated further: the Chat/Notes switch
belongs in the toolbar's principal slot anyway, and moving it there removed
the bar.

## -dep files render their own previews

`swiftpreview render -dep Slides.swift Video.swift` renders Slides.swift's
previews as well as Video.swift's.
