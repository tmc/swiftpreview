---
name: preview-rules
description: "Rules for writing SwiftUI #Preview blocks that swiftpreview can compile and render: macro syntax, framing and sizing for crisp PNGs, light and dark variants, wrapping, and mock data. Use when adding or editing a #Preview, or when a preview fails to compile, is missing from list_previews, or renders clipped or blank."
---

# SwiftUI Preview Rules for swiftpreview

## Macro syntax

Always use the `#Preview` macro. Never use the deprecated `PreviewProvider` protocol.

```swift
#Preview("Revenue Card") {
    RevenueCardView(metrics: .sample)
        .frame(width: 360, height: 240)
        .padding()
}
```

- Give every `#Preview` block a distinct, descriptive title when a file contains multiple previews so `list_previews` and `render_preview` can target each one unambiguously.
- Add `@available` only when using `@Previewable`.

## How swiftpreview compiles and discovers previews

- `swiftpreview` compiles Swift files directly with `swift-frontend` + `ld` into a loadable `.dylib` (no Xcode or `xcodebuild`).
- Previews are discovered by scanning `__TEXT,__swift5_proto` for `PreviewRegistry` conformances emitted by `#Preview`.
- **AutoSPM**: when a preview file lives inside a Swift Package Manager target (`Package.swift`), `auto_spm` (default `true`) automatically discovers sibling target `.swift` files as `dep_files` and adds `.build/` module and library search paths so internal types and dependencies compile with zero configuration.
- **`virtual_files`**: pass unsaved in-memory Swift source overlays via `virtual_files: {"/path/to/File.swift": "..."}` to test speculative edits without mutating files on disk.
- Keep standalone preview files self-contained and import Apple system frameworks (`SwiftUI`, `Charts`, `Foundation`, `Observation`, `AppKit`) or modules available via `AutoSPM` / `dep_files`.

## Declarative `// swiftpreview:` pragmas

Annotate `#Preview` files with comment pragmas so `swiftpreview test` can verify them automatically in CI or local loops:

```swift
// swiftpreview:audit AA
// swiftpreview:variants light,dark,large
// swiftpreview:assert not_blank
// swiftpreview:assert no_placeholders
// swiftpreview:assert contrast >= 4.5
#Preview("Revenue Card") {
    RevenueCardView(metrics: .sample)
        .frame(width: 360, height: 240)
        .padding()
}
```

- Pragmas at the top of the file apply to all `#Preview` blocks in that file; pragmas placed directly above a `#Preview` block apply to that preview only.
- Supported directives: `assert <expr>`, `variants <csv>`, `audit [AA|AAA]`, and `size <WxH>`.

## Hot-patch vs. full reload

`swiftpreview` compiles with `-enable-implicit-dynamic` and hosts views via `DebugReplaceableView` so live edits patch in place when possible:

- **Hot-patch (preserves `@State`)**: changes inside `var body`, view modifiers, colors, typography, padding, spacing, helper methods, and layout adjustments.
- **Full reload (resets `@State` cleanly)**: adding, removing, or reordering `@State` or stored properties; changing struct/enum memory layout; adding, removing, or renaming `#Preview` blocks; or changing protocol conformances.

## Framing and sizing for crisp PNG snapshots

- Set an explicit `.frame(width: ..., height: ...)` (or a fixed width with `.fixedSize(horizontal: false, vertical: true)`) and `.padding()` on the root preview view so offscreen snapshots have predictable bounds and zero edge clipping.
- Avoid unbounded `GeometryReader` or `Spacer()` without an enclosing frame.
- Give standalone cards an explicit surface background (for example `.background(.background)` or a defined container color) so borders and shadows read clearly in snapshots.

## Dark and light mode testing

Test both appearances explicitly rather than relying on host system appearance:

```swift
#Preview("Light") {
    MetricCard()
        .frame(width: 360)
        .padding()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    MetricCard()
        .frame(width: 360)
        .padding()
        .preferredColorScheme(.dark)
}
```

Use semantic colors (`.primary`, `.secondary`, `.background`) or adaptive colors so contrast holds in both color schemes.

## Wrapping rules

- Wrap in `NavigationStack` **only** if the view uses `.navigation*` modifiers, `NavigationLink`, or `.toolbar*`.
- Wrap in `List` **only** if the view uses `.listRow*`, `.listSection*`, `.listItemTint`, `.selectionDisabled`, or represents a list row.
- Otherwise, preview the view directly.

## Mock data and bindings

- Keep sample data deterministic: avoid `Date.now` drift or `Int.random` flicker between renders.
- Provide ~5 realistic entries for list or collection views.
- Use `@Previewable @State` for `@Binding` parameters (or a small `private` wrapper view if targeting older OS versions).
- Prefer SF Symbols (`Image(systemName:)`) over unbundled asset-catalog image names.
