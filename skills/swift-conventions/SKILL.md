---
name: swift-conventions
description: "Swift 6 and SwiftUI coding conventions: platform-appropriate APIs, state and observation, typography and SF Symbols, composition, concurrency, and code hygiene. Use when writing or reviewing SwiftUI view code, or when choosing between @State, @Observable, and bindings."
---

# Swift 6 and SwiftUI Conventions

## Platform awareness

- Match APIs to the target platform (`macOS`, `iOS`, `iPadOS`, `watchOS`, `tvOS`, `visionOS`).
- Do not use UIKit-only APIs (`UIColor`, `.navigationBarTitleDisplayMode`, `.listStyle(.insetGrouped)`) in macOS previews without `#if os(iOS)` guards.
- Prefer cross-platform SwiftUI types (`Color`, `Image`, `Font`, `ShapeStyle`) over `NSColor`/`UIColor` when possible.

## State and observation

- Use `private @State` for view-local value state.
- Use `@Observable` (`import Observation`) for reference models instead of `ObservableObject`, `@Published`, `@StateObject`, and `@ObservedObject`.
- Pass read-only inputs as plain `let` properties; use `@Binding` or `@Bindable` only when a child view mutates parent state.
- Read `@Environment(\.colorScheme)` (`ColorScheme`) when custom drawing, gradients, or chart palettes need explicit light/dark adaptation.

```swift
import Observation
import SwiftUI

@Observable
final class MetricsModel {
    var selectedRange: TimeRange = .week
    var points: [DataPoint] = DataPoint.sample
}
```

## Typography and SF Symbols

- Apply `.monospacedDigit()` to all numeric readouts — KPIs, percentages, deltas, counters, timestamps, and chart axis labels — so digits align cleanly and never jitter.
- Use `.font(.system(..., design: .rounded))` for modern Apple metric callouts and dashboard headers:

```swift
Text("$142.80")
    .font(.system(size: 32, weight: .bold, design: .rounded))
    .monospacedDigit()
```

- Use SF Symbols (`Image(systemName:)`) with `.symbolRenderingMode(.hierarchical)` or `.palette`, and align symbol weight and scale to neighboring text.

## Composition and concurrency

- Break complex views into small, single-purpose `View` structs with explicit inputs rather than deeply nested `body` closures.
- Extract repeated layout metrics (spacing, corner radius, padding) into `private enum Layout` constants when reused across subviews.
- Prefer Swift Concurrency (`async`/`await`, `actor`, `.task`) over Combine or `DispatchQueue`.
- Prefer Apple-native frameworks (`SwiftUI`, `Charts`, `Observation`, `Foundation`) over third-party dependencies.

## Code hygiene

- Zero dead code: delete unused properties, helpers, imports, and commented-out blocks completely.
- Mark preview-only fixtures and helper views `private` so they do not pollute module API.
- Limit edits to what was requested; keep diffs small, focused, and easy to verify visually.
