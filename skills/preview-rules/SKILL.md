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
- **`List(selection:)` / `ForEach` `.tag` hot-patch trap**: compiling with `-enable-implicit-dynamic` (or opaque-type erasure) can cause a runtime trap when a custom `View` inside `List(selection:)` or `ForEach` uses `.tag(...)`. For offscreen/batch renders, disable hot-patching (`DisableHotPatch`) — `swiftpreview render` and `swiftpreview test` do not need live hot-patching. If a preview still traps under live `show`, move the `List(selection:)` row body into a small helper view or preview the row independently.

## Splitting fixture data via `-dep`

Keep large mock datasets, design tokens, and shared preview helpers in separate `.swift` files and pass them with `-dep` (for example `swiftpreview render -dep DesignTokens.swift -dep Fixtures.swift Card.swift`) or `// swiftpreview:dep Fixtures.swift`. Shared dependency files are compiled and cached independently, keeping preview files focused and fast to iterate on.

## Framing and sizing: `.frame(...)` vs. `-fit`

- **Explicit `.frame(width: ..., height: ...)`**: preferred when you want a deterministic canvas size (for example cards, sidebars, or golden regression tests) and predictable bounds with zero edge clipping.
- **Intrinsic sizing (`-fit`)**: measures the view's `fittingSize` and sizes the snapshot to fit. Use `-fit` for compact components whose height varies with content, or combine a fixed width with `.fixedSize(horizontal: false, vertical: true)`.
- **Avoid unbounded views under `-fit`**: `GeometryReader`, bare `Spacer()`, and `LazyVStack` have zero or unconstrained intrinsic dimensions and can render blank or collapsed under `-fit`. Give them an explicit `.frame(width: ..., height: ...)` instead.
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

## Motivated UI / Restraint

Every visual element should earn its pixels by communicating state or guiding action. Avoid common decorative clutter:

- **No redundant eyebrows**: omit tracked ALL-CAPS monospace eyebrows above headers that are already self-explanatory.
- **No decorative status pills**: do not add pulsing dots or `LIVE`/`ACTIVE`/`READY` pills to static or healthy states; reserve status badges for exceptions, warnings, and in-flight work.
- **Restrained color and shadows**: avoid unprovoked indigo/purple gradients, aurora blobs, or colored glow shadows; ground the layout in high-contrast neutrals with one deliberate accent.
- **No card inception**: separate sections with whitespace, typography scale, and hairline dividers rather than nesting bordered cards inside cards.
- **SF Symbols over emojis**: never place emojis in UI controls, tabs, or headings; use SF Symbols (`Image(systemName:)`) consistently.
- **Plain, literal copy**: write direct user-facing labels; avoid marketing verbs (*Elevate*, *Unleash*, *Supercharge*) and internal architecture/context leakage.
