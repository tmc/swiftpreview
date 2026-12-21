# SwiftPreview in a Go application

The module root still installs the `swiftpreview` command. The packages below
can be imported independently. Native previewing requires macOS arm64 and a
Swift toolchain. For a local checkout, use a Go workspace or an explicit
`replace github.com/tmc/swiftpreview => /path/to/swiftpreview` in the
consumer until a release contains these packages.

## Embed one session

```go
package main

import (
    "context"
    "log"

    "github.com/tmc/swiftpreview/workbench"
    ui "github.com/tmc/swiftui"
)

func main() {
    ui.Main(func() {
        s, err := workbench.Open(context.Background(), workbench.Options{
            Files: []string{"Card.swift"}, Watch: true,
        })
        if err != nil {
            log.Fatal(err)
        }
        defer s.Close()
        err = ui.Run(ui.App{Windows: []ui.WindowConfig{{
            ID: "card", Title: "Card", Width: 1100, Height: 700,
            Render: func() ui.Viewable { return s.View() },
        }}})
        if err != nil {
            log.Print(err)
        }
    })
}
```

For a separate development command, `workbench.Run("Card.swift")` supplies the
window. For a custom design, mount `s.Canvas()` alongside your own controls.
An AppKit host can use `ui.NewHostForWindow` with a render function returning
the canvas and attach the result of `host.NSView()` to its view hierarchy.
The host owns the main loop, activation, menus, layout and host teardown.
Supply `Options.Dispatch` for a custom AppKit loop. It must run the callback
synchronously on the main thread, including when called from that thread.
The default waits for `ui.Run` to start. Never wait for compilation on the
main thread.

## Edit and compare

- The sidebar selects a preview. The inspector button opens width and height
  sliders, phone and fit presets, reset, custom controls and recent builds.
  Reset recreates local SwiftUI state. Host state remains with the owner.
- The pin button renders the selected declaration into a fixed reference PNG.
  Press it again to clear the reference. Capture instantiates a fresh view.
  Put important interactive state in the host to reproduce it.
- `Watch` observes paths, file replacement, dependencies and Metal directives.
  `Module` adds a directory of Swift and Metal files and tracks membership.
  Pass `Deps` and `Metal` for explicit files. Call `Reload` for editor events.
- Drain `Events()` on a background goroutine. Each event distinguishes the
  requested revision from the last accepted revision. Discarded builds and
  skipped generations are separate. The channel retains up to 32 events.
  Use `Status()` for a fresh snapshot.
- `patched` means at least one symbol was applied and graph invalidation
  succeeded. SwiftUI can retain identity in that case. The underlying API
  does not report the total eligible symbols. A patch error or zero symbols
  triggers remount. A build error leaves the previous scene mounted.
  Diagnostics include Swift's file, line, column, caret, severity and hints
  when available. The event error retains compiler text.
- Selection follows a unique file and preview name across reordering.
  Duplicate or missing matches trigger `SelectionLost`. Use `Fallback` to
  choose another index. Use numeric indices to disambiguate direct selections.
- `Close` cancels requests and is safe to repeat. Wait for `Done()` off the
  UI thread to join native compilation, watches and private file cleanup.
  The native compiler has no mid-build cancellation. Use `MaxLoads` to
  bound successful native loads, then restart the host process. Closing a
  session cannot unload Swift images.

Only load trusted code. Hot patches invalidate graphs process-wide. Metal sets
`SWIFTPREVIEW_METALLIB` process-wide even with separate module names and shader
artifacts. Isolate conflicting shaders in separate processes. A render worker
limits the effects of a crash but has the caller's filesystem permissions.

## Collect feedback

In `Session.View()`, choose **Annotate**, click or drag over the preview,
enter a note and choose **Save Feedback**. Embedded sessions keep notes in
memory by default. Enable either option below or combine them.

```go
// Coalesce wakeups. The consumer reads the complete snapshot on each wakeup.
changed := make(chan struct{}, 1)
s, err := workbench.Open(ctx, workbench.Options{
    Files: []string{"Card.swift"},
    AnnotationsPath: reviewPath,
    OnFeedback: func(a workbench.Annotation) {
        select {
        case changed <- struct{}{}:
        default:
        }
    },
})
```

`OnFeedback` receives the saved note on the UI thread. Queue slow work
elsewhere. A consumer can read `s.Annotations()` and deduplicate by ID.
The note includes the preview name, accepted revision, scheme and rectangle
in points. A crop and accessibility node are best effort. Copy any crop you
need before clearing notes or closing the session. Programmatic `Annotate`
and `ClearAnnotations` update the snapshot without calling the callback.

`AnnotationsPath` is an atomically replaced JSON array, with one writer per
path. The first save replaces previous session data. Use a fresh, private
path for each review. Give `mcpserver.Options.AnnotationsPath` the same path,
or set `SWIFTPREVIEW_ANNOTATIONS` for the standalone CLI and MCP server.
Agents can subscribe to `preview://live/human-selection` and reread it on
change. This exposes notes and local file paths to connected readers.
SwiftPreview does not start an agent or send a network request on save.

## Keep the experiment in the host

[The handoff example](../examples/devloop/main.go) owns the split, time and
two route settings in a Go state cell. Its inspector uses Go bindings.
`Experiment.Save` and `Restore` run before replacing a working scene. They
must be fast and must not reenter the session. The snapshot size limit is
1 MiB. Check `Restored` and `RestoreError` for the outcome.

Enable `LiveData` or `show -live-data` to compile the optional Swift adapter.
No custom macro or package is required.

```swift
@WorkbenchValue("count") var count = 1
@Knob("Padding", range: 0...48) var inset = 8.0
@Knob("Show border") var border = true
```

`s.SetData("count", 200)` publishes a session-local JSON value without a build.
The Swift adapter observes atomic updates and decodes values into the property
type. Each label identifies a key. Keep ordered events in the Go model and
send the resulting state. Rapid samples may coalesce. The returned revision
acknowledges publication. A first-draw timestamp is unavailable.

The inspector recognizes simple literal Double and Bool knob declarations
in primary Swift files. A knob's current value appears next to its field.
Changing it leaves source untouched. For computed defaults or more complex
controls, provide `Options.Inspector`.

## Capture and replay

Use a CLI built from this checkout with the same version of the render
protocol. From the repository root, run the following in a shell.

```sh
scratch=$(mktemp -d)
go build -o "$scratch/swiftpreview" .
export SWIFTPREVIEW_BIN="$scratch/swiftpreview"
cd examples/devloop
go run . -record "$scratch/frames"
"$SWIFTPREVIEW_BIN" replay -root . -out "$scratch/replayed" "$scratch"/frames/*/record.json
open "$scratch/replayed/contact.png"
```

The three samples bracket 500 ms. The replay directory includes the PNG
frames, a contact sheet, a fixed-speed review GIF and per-case JSON records.
Send the records and matching fixture sources to reproduce the run elsewhere.
Use synthetic fixtures. The record includes hashes, relative input paths,
public preview names, settings, times and tool versions. It omits host data,
raw error text and arbitrary flags. Declare resource files in `Assets`.
Only declared inputs and resolved directives are hashed. A replay rejects
changes to those inputs before or during capture.

```go
result, err := capture.Render(ctx, "Card.swift", capture.Options{
    Names: []string{"Ready", "Empty"}, Width: 390, Height: 844,
    Scale: 2, Scheme: "dark", ColorSpace: "srgb", RequireProtocol: true,
})
```

Inspect `result.Previews` even when `err` is non-nil. Names share one compile.
Separate recipes can reuse the CLI cache. Omit `OutDir` for in-memory PNGs.
`Golden` references are read-only. Gallery publication requires an explicit
`GalleryTile` and persistent output directory. Use `CaptureMode: "window"`
for a hosted backing store. `Unsupported` reports environment settings the
CLI cannot apply.

`At` pumps elapsed run-loop time and `Settle` requests convergence. Only
opted-in fixtures read `SWIFTPREVIEW_LOGICAL_MS` or `SWIFTPREVIEW_SEED`.
Neither setting rewinds arbitrary clocks or animations. For one named
preview, `Geometry` requests JSON reports written into a fresh directory
named by `SWIFTPREVIEW_GEOMETRY`. See [Routes.swift](../examples/devloop/Sources/Routes/Routes.swift)
and its [phase regression test](../examples/devloop/main_test.go).

## Verification

From the repository root with the built CLI in `SWIFTPREVIEW_BIN`, run

```sh
GOWORK=off go test ./...
SWIFTPREVIEW_SHOW_BIN="$SWIFTPREVIEW_BIN" go test -count=1 ./control
SWIFTPREVIEW_STRESS=1 go test -timeout 15m -v -run TestEditSeries ./workbench
```

The control test opens and closes its own window. The stress test measures
build acceptance and peak process RSS. It uses a synthetic executor without
a displayed window. Use the native UI to evaluate drawing and focus.
