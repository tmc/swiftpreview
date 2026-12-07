---
name: swift-charts-design
description: "Design patterns for Swift Charts in SwiftUI: range capsules, intraday area and line charts, health ranges, donuts, and multi-series latency charts, with card typography, color contrast, and axis formatting. Use when building or polishing a chart with import Charts, or when a chart looks cluttered, clipped, or low contrast."
---

# Swift Charts Design Craft

Use `import Charts` with `Identifiable` value types and deterministic sample data to produce publication-grade Apple HIG charts.

## Chart archetypes

### 1. Range capsules (`BarMark(yStart:yEnd:)`)

Ideal for temperature ranges, sleep windows, or min–max latency spans.

```swift
Chart(days) { day in
    BarMark(
        x: .value("Day", day.label),
        yStart: .value("Low", day.low),
        yEnd: .value("High", day.high),
        width: .fixed(12)
    )
    .clipShape(Capsule())
    .foregroundStyle(
        LinearGradient(colors: [.cyan, .orange], startPoint: .bottom, endPoint: .top)
    )
}
```

### 2. Intraday stocks (`AreaMark` + `LineMark` + dashed `RuleMark`)

Pair a crisp `LineMark`, a soft fading `AreaMark`, and a dashed baseline `RuleMark` for previous close.

```swift
Chart(ticks) { tick in
    RuleMark(y: .value("Previous Close", prevClose))
        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
        .foregroundStyle(.secondary.opacity(0.6))

    AreaMark(
        x: .value("Time", tick.time),
        yStart: .value("Baseline", domainMin),
        yEnd: .value("Price", tick.price)
    )
    .foregroundStyle(
        LinearGradient(
            colors: [.green.opacity(0.28), .green.opacity(0.0)],
            startPoint: .top,
            endPoint: .bottom
        )
    )

    LineMark(
        x: .value("Time", tick.time),
        y: .value("Price", tick.price)
    )
    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    .foregroundStyle(.green)
}
.chartYScale(domain: domainMin...domainMax)
```

### 3. Health ranges (`RuleMark` + `PointMark`)

Show heart-rate or blood-pressure intervals with a vertical stem and endpoint dots.

```swift
Chart(readings) { r in
    RuleMark(
        x: .value("Hour", r.hour),
        yStart: .value("Min", r.minBPM),
        yEnd: .value("Max", r.maxBPM)
    )
    .lineStyle(StrokeStyle(lineWidth: 4, lineCap: .round))
    .foregroundStyle(.pink.opacity(0.45))

    PointMark(x: .value("Hour", r.hour), y: .value("Min", r.minBPM))
        .symbolSize(36)
        .foregroundStyle(.pink)

    PointMark(x: .value("Hour", r.hour), y: .value("Max", r.maxBPM))
        .symbolSize(36)
        .foregroundStyle(.pink)
}
```

### 4. Composition donut (`SectorMark` + `chartBackground`)

Use `innerRadius: .ratio(0.62)` with small `angularInset` and center the headline KPI inside the ring via `chartBackground`.

```swift
Chart(slices) { slice in
    SectorMark(
        angle: .value("Share", slice.value),
        innerRadius: .ratio(0.62),
        angularInset: 1.5
    )
    .cornerRadius(4)
    .foregroundStyle(by: .value("Category", slice.name))
}
.chartBackground { proxy in
    GeometryReader { geo in
        if let frame = proxy.plotFrame {
            let rect = geo[frame]
            VStack(spacing: 2) {
                Text("Total")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("128 GB")
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .monospacedDigit()
            }
            .position(x: rect.midX, y: rect.midY)
        }
    }
}
```

### 5. Multi-series latency and throughput (`.catmullRom`)

Differentiate percentile or service series with `.interpolationMethod(.catmullRom)` and an explicit color scale.

```swift
Chart(samples) { s in
    LineMark(
        x: .value("Minute", s.minute),
        y: .value("Latency (ms)", s.ms),
        series: .value("Percentile", s.series)
    )
    .interpolationMethod(.catmullRom)
    .lineStyle(StrokeStyle(lineWidth: 2))
    .foregroundStyle(by: .value("Percentile", s.series))
}
.chartForegroundStyleScale([
    "p50": Color.teal,
    "p95": Color.blue,
    "p99": Color.orange,
])
```

## Card typography hierarchy

Build every chart card with a clear top-to-bottom rhythm:

1. **Title**: `.subheadline.weight(.medium)` in `.secondary` (include units here so axis labels stay clean).
2. **Primary KPI**: `.font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()`.
3. **Delta badge**: compact capsule with SF Symbol (`arrow.up.right` / `arrow.down.right`) + `.caption.weight(.semibold).monospacedDigit()` on a 12–15% tinted background.
4. **Chart plot**: explicit `.frame(height: 160...220)` matching card proportions.
5. **Legend**: compact horizontal legend below the chart when displaying multiple series.

## Color and contrast discipline

- Prefer Apple semantic colors (`.blue`, `.teal`, `.mint`, `.orange`, `.pink`, `.indigo`, `.green`, `.red`); they automatically maintain legibility across light and dark mode.
- Keep gridlines quiet (`Color.primary.opacity(0.08)` in light mode, `0.10` in dark mode) and axis labels `.secondary`.
- Cap simultaneous series at 3–4 colors; use dashed `RuleMark` or lower opacity for baselines and targets.

## Axis formatting and avoiding clipping

- Constrain tick density with `.automatic(desiredCount:)` so axes never crowd:

```swift
.chartYAxis {
    AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
            .foregroundStyle(Color.primary.opacity(0.08))
        AxisValueLabel()
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}
.chartXAxis {
    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
        AxisValueLabel()
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
    }
}
```

- Set `.chartYScale(domain:)` with ~10% headroom so peaks and point caps never touch or clip against the top border.
- Format large numbers compactly (`.formatted(.number.notation(.compactName))`) and dates concisely (`.dateTime.hour()`, `.dateTime.weekday(.abbreviated)`).
- Add small outer `.padding()` and `.chartPlotStyle { $0.padding(.trailing, 4) }` when trailing labels or right-edge marks sit close to the card edge.

## Motivated UI / Restraint

Every visual element in a chart card should earn its pixels by communicating state or guiding action. Avoid common decorative clutter:

- **No redundant eyebrows**: omit tracked ALL-CAPS monospace eyebrows above headers that are already self-explanatory.
- **No decorative status pills**: do not add pulsing dots or `LIVE`/`ACTIVE`/`READY` pills to static or healthy states; reserve status badges for exceptions, warnings, and in-flight work.
- **Restrained color and shadows**: avoid unprovoked indigo/purple gradients, aurora blobs, or colored glow shadows; ground the card in high-contrast neutrals with one deliberate accent (and semantic series colors).
- **No card inception**: separate chart plots, summaries, and legends with whitespace, typography scale, and hairline dividers rather than nesting bordered cards inside cards.
- **SF Symbols over emojis**: never place emojis in chart controls, legends, or headings; use SF Symbols (`Image(systemName:)`) consistently.
- **Plain, literal copy**: write direct user-facing titles and metric labels; avoid marketing verbs (*Elevate*, *Unleash*, *Supercharge*) and internal architecture/context leakage.
