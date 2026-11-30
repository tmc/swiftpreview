import Charts
import Spatial
import SwiftUI

// The previews in this file each push one Swift Charts API to the edge
// of what it does well: function plots with singularities, vectorized
// plots at 100k points, log scales, long scrollable axes, selection on
// tiny sectors, annotation overflow, and Chart3D surfaces.

// MARK: - Card shell

// LimitCard is the shared surface for every preview in this file: a
// title, a one-line note on the limit being exercised, and the chart.
private struct LimitCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let limit: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.09, green: 0.10, blue: 0.12)
            : Color(red: 0.98, green: 0.98, blue: 0.99)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(limit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if let trailing {
                    Text(trailing)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                .padding(8)
        )
    }
}

private let quietGrid = Color.primary.opacity(0.10)

// lcg is a small deterministic generator so sample data is identical
// on every render.
private struct LCG {
    var state: UInt64

    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }

    // gaussian returns a standard normal sample (Box–Muller).
    mutating func gaussian() -> Double {
        let u = max(next(), 1e-12)
        let v = next()
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}

// FrameClock reports seconds since the view appeared and the frame rate
// a TimelineView actually achieves. It is a reference type so ticking it
// from body does not invalidate the view.
@MainActor
private final class FrameClock {
    private let start = Date()
    private var last: Date?
    private(set) var fps: Double = 0

    func tick(_ now: Date) -> Double {
        if let last {
            let dt = now.timeIntervalSince(last)
            if dt > 0 {
                fps = fps == 0 ? 1 / dt : 0.9 * fps + 0.1 / dt
            }
        }
        last = now
        return max(0, now.timeIntervalSince(start))
    }

    // fpsLabel pads to three digits with figure spaces (U+2007), which
    // match digit width under monospacedDigit, so the badge keeps its width
    // as the rate crosses 10 or 100.
    var fpsLabel: String {
        let n = fps == 0 ? "–" : String(Int(fps.rounded()))
        return String(repeating: "\u{2007}", count: max(0, 3 - n.count)) + n + " fps"
    }
}

// MARK: - Function Plot Singularities

// LinePlot(x:y:domain:function:) samples a closure adaptively. Returning
// .nan breaks the line, which is the only way to draw tan(x) without
// vertical streaks joining +∞ to −∞. The y scale must be clamped by
// hand: the plot never clips on its own. Function plots are not
// animatable; the phase shift re-samples both closures every frame.
private let twoPi = 2 * Double.pi

private struct FunctionPlotCard: View {
    @State private var clock = FrameClock()
    private let xTicks: [Double] = stride(from: -2.0, through: 2.0, by: 0.5).map { $0 * Double.pi }

    // asymptotes returns the x positions of tan(x − phase) poles.
    private func asymptotes(_ phase: Double) -> [Double] {
        let p = phase.truncatingRemainder(dividingBy: .pi)
        return (-3...2).map { (Double($0) + 0.5) * Double.pi + p }
            .filter { (-twoPi...twoPi).contains($0) }
    }

    var body: some View {
        TimelineView(.animation) { ctx in
            let phase = 0.6 * clock.tick(ctx.date)
            card(phase: phase)
        }
    }

    private func card(phase: Double) -> some View {
        LimitCard(
            title: "Function Plot Singularities",
            limit: "LinePlot / AreaPlot closures re-sampled every frame · NaN breaks the path at each asymptote",
            trailing: "tan(x − φ) · \(clock.fpsLabel)"
        ) {
            Chart {
                AreaPlot(
                    x: "x", yStart: "sin", yEnd: "cos",
                    domain: -twoPi...twoPi
                ) { x in
                    (yStart: sin(x + phase), yEnd: cos(x - phase))
                }
                .foregroundStyle(Color.indigo.opacity(0.22))

                LinePlot(x: "x", y: "tan", domain: -twoPi...twoPi) { x in
                    let y = tan(x - phase)
                    return abs(y) > 6 ? .nan : y
                }
                .foregroundStyle(Color.orange)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))

                ForEach(asymptotes(phase), id: \.self) { x in
                    RuleMark(x: .value("asymptote", x))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        .foregroundStyle(Color.secondary.opacity(0.5))
                }
            }
            .chartXScale(domain: -twoPi...twoPi)
            .chartYScale(domain: -6...6)
            .chartXAxis {
                AxisMarks(values: xTicks) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(piLabel(v / .pi))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: [-6, -3, 0, 3, 6]) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                    AxisValueLabel().font(.caption2.monospacedDigit()).foregroundStyle(Color.secondary)
                }
            }
            .chartPlotStyle { $0.clipped() }
        }
    }

    private func piLabel(_ k: Double) -> String {
        switch k {
        case 0: return "0"
        case 1: return "π"
        case -1: return "−π"
        default:
            if k == k.rounded() { return k < 0 ? "−\(Int(-k))π" : "\(Int(k))π" }
            let halves = Int((k * 2).rounded())
            let num = abs(halves) == 1 ? "π" : "\(abs(halves))π"
            return (halves < 0 ? "−" : "") + num + "/2"
        }
    }
}

// MARK: - 100k Vectorized Points

private struct ScatterPoint {
    let x: Double
    let y: Double
    let cluster: String
}

// scatterPoints returns n deterministic samples from a three-component
// Gaussian mixture.
private func scatterPoints(_ n: Int) -> [ScatterPoint] {
    var rng = LCG(state: 0x5EED)
    let clusters: [(name: String, mx: Double, my: Double, sx: Double, sy: Double, w: Double)] = [
        ("A", -1.6, 0.4, 0.9, 0.55, 0.45),
        ("B", 1.4, 1.2, 0.6, 0.9, 0.35),
        ("C", 0.6, -1.5, 1.2, 0.35, 0.20),
    ]
    var pts = [ScatterPoint]()
    pts.reserveCapacity(n)
    for _ in 0..<n {
        let r = rng.next()
        let c = r < clusters[0].w ? clusters[0] : r < clusters[0].w + clusters[1].w ? clusters[1] : clusters[2]
        pts.append(ScatterPoint(
            x: c.mx + c.sx * rng.gaussian(),
            y: c.my + c.sy * rng.gaussian(),
            cluster: c.name
        ))
    }
    return pts
}

// PointPlot over a collection is the vectorized path: one ChartContent
// for the whole array instead of one PointMark per element. A
// ForEach of 100k PointMarks is unusably slow; this draws in one pass.
// Vectorized plots do not animate between data sets, so each frame
// rotates and re-plots every point on the main thread; the fps badge
// shows the cost. Measured live: about 5 fps at 10k and 1 fps at 100k,
// and the whole window stalls with it.
private struct VectorizedScatterCard: View {
    private static let counts = [1_000, 10_000, 100_000]
    private let points = scatterPoints(Self.counts.last!)
    @State private var clock = FrameClock()
    @State private var count = Self.counts[0]

    var body: some View {
        TimelineView(.animation) { ctx in
            let angle = 0.25 * clock.tick(ctx.date)
            card(points: rotated(by: angle))
        }
    }

    private func rotated(by angle: Double) -> [ScatterPoint] {
        let c = cos(angle), s = sin(angle)
        return points.prefix(count).map { p in
            ScatterPoint(x: c * p.x - s * p.y, y: s * p.x + c * p.y, cluster: p.cluster)
        }
    }

    private func card(points: [ScatterPoint]) -> some View {
        LimitCard(
            title: "100k Vectorized Points",
            limit: "PointPlot(data, x:, y:) draws the whole array as one mark; every frame rotates and re-plots all of it",
            trailing: count.formatted(.number.notation(.compactName)) + " pts · " + clock.fpsLabel
        ) {
            ZStack(alignment: .bottomTrailing) {
                chart(points)
                Picker("Points", selection: $count) {
                    ForEach(Self.counts, id: \.self) { n in
                        Text(n.formatted(.number.notation(.compactName))).tag(n)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 160)
                .padding(.trailing, 36)
            }
        }
    }

    private func chart(_ points: [ScatterPoint]) -> some View {
        Chart {
            PointPlot(points, x: .value("x", \.x), y: .value("y", \.y))
                .foregroundStyle(by: .value("Cluster", \.cluster))
                .symbolSize(2)
                .opacity(0.35)
        }
        .chartForegroundStyleScale([
            "A": Color.teal,
            "B": Color.pink,
            "C": Color.yellow,
        ])
        .chartXScale(domain: -5.5...5.5)
        .chartYScale(domain: -4.5...4.5)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                AxisValueLabel().font(.caption2.monospacedDigit()).foregroundStyle(Color.secondary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                AxisValueLabel().font(.caption2.monospacedDigit()).foregroundStyle(Color.secondary)
            }
        }
        .chartLegend(position: .bottom, alignment: .leading)
    }
}

// MARK: - Log-Scale Latency Heatmap

private struct HeatCell: Identifiable {
    let id: Int
    let minute: Int
    let lo: Double
    let hi: Double
    let count: Int
}

// latencyBuckets are log-spaced bucket edges from 1 ms to 10 s, four
// per decade.
private let latencyBuckets: [Double] = (0...16).map { pow(10, Double($0) / 4) }

// heatCells returns the 60-minute × 16-bucket latency histogram ending
// at minute now: a bimodal body, a slow tail, and a 7-minute incident
// once an hour. Each minute's noise is seeded by its absolute index,
// so a cell keeps its value as the window slides.
private func heatCells(now: Int) -> [HeatCell] {
    var cells = [HeatCell]()
    for m in 0..<60 {
        let abs = now - 59 + m
        var rng = LCG(state: UInt64(bitPattern: Int64(abs)) &* 2654435761 &+ 42)
        let incident = (38...44).contains(((abs % 60) + 60) % 60)
        for b in 0..<(latencyBuckets.count - 1) {
            let center = Double(b) + 0.5
            let fast = exp(-pow(center - 5.0, 2) / 1.6) * 900
            let slow = exp(-pow(center - 9.5, 2) / 2.5) * (incident ? 700 : 90)
            let tail = exp(-pow(center - 14, 2) / 1.2) * (incident ? 160 : 4)
            let noise = 0.85 + 0.3 * rng.next()
            cells.append(HeatCell(
                id: m * 100 + b,
                minute: m,
                lo: latencyBuckets[b],
                hi: latencyBuckets[b + 1],
                count: Int((fast + slow + tail) * noise)
            ))
        }
    }
    return cells
}

// A heatmap on a log axis: RectangleMark with explicit yStart/yEnd edges
// lands each bucket on its log-spaced band. ScaleType.log rejects zero
// and negative values, so the domain must start above 0. The window
// streams one minute per second; cells keep their position-based ids,
// so .animation(_:value:) cross-fades all 960 colors at once.
private struct LogHeatmapCard: View {
    @State private var clock = FrameClock()

    private func color(_ count: Int) -> Color {
        let t = min(1, log10(Double(max(count, 1))) / 3)
        return Color(hue: 0.62 - 0.55 * t, saturation: 0.85, brightness: 0.18 + 0.82 * t)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let now = 59 + Int(clock.tick(ctx.date))
            card(now: now)
        }
    }

    private func card(now: Int) -> some View {
        LimitCard(
            title: "Log-Scale Latency Heatmap",
            limit: "960 RectangleMarks on .chartYScale(type: .log), streaming 1 min/s with animated color changes",
            trailing: "t+\(now - 59)m · 60 × 16"
        ) {
            Chart(heatCells(now: now)) { c in
                RectangleMark(
                    xStart: .value("Start", c.minute),
                    xEnd: .value("End", c.minute + 1),
                    yStart: .value("Lo", c.lo),
                    yEnd: .value("Hi", c.hi)
                )
                .foregroundStyle(color(c.count))
            }
            .chartXScale(domain: 0...60)
            .chartYScale(domain: 1...10_000, type: .log)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [1, 10, 100, 1_000, 10_000]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(v >= 1000 ? "\(Int(v / 1000)) s" : "\(Int(v)) ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: [0, 15, 30, 45, 60]) { value in
                    AxisValueLabel {
                        if let v = value.as(Int.self) {
                            Text("−\(60 - v)m")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartPlotStyle { $0.background(Color.black.opacity(0.25)) }
            .animation(.easeInOut(duration: 0.6), value: now)
        }
    }
}

// MARK: - Scrollable Decade

private struct DailyValue: Identifiable {
    let id: Int
    let day: Int
    let value: Double
}

// decade returns ten years of deterministic daily values with weekly
// and yearly seasonality.
private func decade() -> [DailyValue] {
    var rng = LCG(state: 7)
    return (0..<3650).map { d in
        let t = Double(d)
        let v = 50 + 0.008 * t
            + 18 * sin(2 * .pi * t / 365)
            + 6 * sin(2 * .pi * t / 7)
            + 8 * rng.gaussian()
        return DailyValue(id: d, day: d, value: max(2, v))
    }
}

// 3,650 bars in a scrollable plot. Only 90 days are visible; the scroll
// snaps to 30-day pages and the header follows chartScrollPosition. The
// y scale is fixed because automatic scaling over the visible window
// makes bars jump while scrolling. On appear all 3,650 bars spring up
// from zero in one transaction, including the ones scrolled out of view.
private struct ScrollableDecadeCard: View {
    private let values = decade()
    @State private var scrollX: Int = 3650 - 90
    @State private var grown = false

    private var visibleMean: Double {
        let lo = max(0, scrollX)
        let hi = min(values.count, lo + 90)
        let slice = values[lo..<hi]
        return slice.reduce(0) { $0 + $1.value } / Double(max(slice.count, 1))
    }

    var body: some View {
        LimitCard(
            title: "Scrollable Decade",
            limit: "3,650 BarMarks spring in on appear (tap to replay) · scrollable, 90 visible days, 30-day paging",
            trailing: "day \(scrollX)–\(scrollX + 90) · μ \(visibleMean.formatted(.number.precision(.fractionLength(1))))"
        ) {
            Chart(values) { v in
                BarMark(
                    x: .value("Day", v.day),
                    y: .value("Value", grown ? v.value : 0)
                )
                .foregroundStyle(v.value > 80 ? Color.orange : Color.mint.opacity(0.8))
            }
            .chartScrollableAxes(.horizontal)
            .chartXVisibleDomain(length: 90)
            .chartScrollTargetBehavior(.valueAligned(unit: 30))
            .chartScrollPosition(x: $scrollX)
            .chartYScale(domain: 0...130)
            .chartXAxis {
                AxisMarks(values: .stride(by: 30)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                    AxisValueLabel {
                        if let d = value.as(Int.self) {
                            Text("Y\(d / 365 + 1) D\(d % 365)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: [0, 40, 80, 120]) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                    AxisValueLabel().font(.caption2.monospacedDigit()).foregroundStyle(Color.secondary)
                }
            }
            .onAppear {
                withAnimation(.spring(duration: 1.4, bounce: 0.25)) { grown = true }
            }
            .onTapGesture {
                grown = false
                withAnimation(.spring(duration: 1.4, bounce: 0.25).delay(0.05)) { grown = true }
            }
        }
    }
}

// MARK: - Long-Tail Donut

private struct Share: Identifiable {
    let id: String
    let value: Double
}

private let marketShares: [Share] = [
    ("Chrome", 64.7), ("Safari", 18.6), ("Edge", 5.1), ("Firefox", 2.8),
    ("Samsung", 2.4), ("Opera", 2.1), ("UC", 1.2), ("Yandex", 0.9),
    ("QQ", 0.6), ("Whale", 0.4), ("Vivaldi", 0.3), ("Brave", 0.2),
    ("DuckDuckGo", 0.15), ("Arc", 0.1), ("Lynx", 0.01),
].map { Share(id: $0.0, value: $0.1) }

// chartAngleSelection returns a cumulative value, not an element; the
// card maps it back to a slice. Slices under ~0.5% are thinner than the
// angular inset and corner radius, so they vanish unless the inset is
// dropped for them — and the pointer can barely land on them. On
// appear the ring morphs from equal slices to the real shares; sector
// angles and radii interpolate, but the cumulative selection value is
// only meaningful against the angles currently drawn.
private struct LongTailDonutCard: View {
    @State private var selectedAngle: Double? = 0.5
    @State private var morphed = false

    private func shown(_ s: Share) -> Double {
        morphed ? s.value : 100 / Double(marketShares.count)
    }

    private var selected: Share? {
        guard let a = selectedAngle else { return nil }
        var acc = 0.0
        for s in marketShares {
            acc += shown(s)
            if a <= acc { return s }
        }
        return marketShares.last
    }

    private func color(_ i: Int) -> Color {
        let palette: [Color] = [.blue, .teal, .mint, .green, .yellow, .orange, .pink, .purple, .indigo]
        return palette[i % palette.count]
    }

    var body: some View {
        LimitCard(
            title: "Long-Tail Donut",
            limit: "15 SectorMarks, smallest 0.01% · chartAngleSelection yields a cumulative value, not a slice",
            trailing: "hover a slice"
        ) {
            HStack(spacing: 20) {
                Chart(Array(marketShares.enumerated()), id: \.element.id) { i, s in
                    SectorMark(
                        angle: .value("Share", shown(s)),
                        innerRadius: .ratio(0.62),
                        outerRadius: .ratio(selected?.id == s.id ? 1.0 : 0.92),
                        angularInset: s.value < 1 ? 0 : 1.2
                    )
                    .cornerRadius(s.value < 1 ? 0 : 3)
                    .foregroundStyle(color(i))
                    .opacity(selected == nil || selected?.id == s.id ? 1 : 0.35)
                }
                .chartAngleSelection(value: $selectedAngle)
                .chartLegend(.hidden)
                .animation(.spring(response: 0.3, dampingFraction: 0.65), value: selected?.id)
                .onAppear {
                    withAnimation(.smooth(duration: 1.4).delay(0.2)) { morphed = true }
                }
                .chartBackground { proxy in
                    GeometryReader { geo in
                        if let frame = proxy.plotFrame, let s = selected {
                            let rect = geo[frame]
                            VStack(spacing: 2) {
                                Text(s.id)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(s.value.formatted(.number.precision(.significantDigits(1...3))) + "%")
                                    .font(.system(.title2, design: .rounded, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                            }
                            .position(x: rect.midX, y: rect.midY)
                        }
                    }
                }
                .aspectRatio(1, contentMode: .fit)

                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(marketShares.enumerated()), id: \.element.id) { i, s in
                        HStack(spacing: 6) {
                            Circle().fill(color(i)).frame(width: 7, height: 7)
                            Text(s.id)
                                .font(.caption2)
                                .foregroundStyle(selected?.id == s.id ? .primary : .secondary)
                            Spacer(minLength: 8)
                            Text(s.value.formatted(.number.precision(.significantDigits(1...3))))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 150)
            }
        }
    }
}

// MARK: - Annotation Overflow

private struct Spike: Identifiable {
    let id: Int
    let x: Int
    let y: Double
}

private let spikeNames: [Int: String] = [
    0: "cold start",
    13: "deploy",
    14: "rollback",
    27: "GC pause",
    40: "now",
]

// spikeSeries returns 41 bars for the given tick: a slow baseline plus
// five labeled spikes whose heights are re-rolled every tick.
private func spikeSeries(tick: Int) -> [Spike] {
    var rng = LCG(state: UInt64(tick) &* 0x9E3779B97F4A7C15 &+ 1)
    return (0...40).map { i in
        let base = 20 + 6 * sin(Double(i + tick) / 3)
        let y = spikeNames[i] == nil ? base : 55 + 44 * rng.next()
        return Spike(id: i, x: i, y: y.rounded())
    }
}

// Annotations at the plot's corners and on adjacent bars collide.
// overflowResolution .fit(to: .chart) pulls edge labels inside; it does
// nothing for two labels one bar apart, which still overlap whenever
// their heights land within a label's height of each other. Heights
// re-roll every 1.5 s; bars animate, annotations ride along with them.
private struct AnnotationOverflowCard: View {
    @State private var clock = FrameClock()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.5)) { ctx in
            let tick = Int(clock.tick(ctx.date) / 1.5)
            card(tick: tick)
        }
    }

    private func card(tick: Int) -> some View {
        LimitCard(
            title: "Annotation Overflow",
            limit: "Edge labels use .fit(to: .chart); adjacent labels (13, 14) collide when heights are close — no collision avoidance",
            trailing: "tick \(tick) · 5 labels"
        ) {
            Chart(spikeSeries(tick: tick)) { s in
                BarMark(x: .value("t", s.x), y: .value("ms", s.y))
                    .foregroundStyle(spikeNames[s.x] == nil ? Color.blue.opacity(0.55) : Color.red)
                    .annotation(
                        position: .top,
                        alignment: .center,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        if let name = spikeNames[s.x] {
                            Text("\(name) \(Int(s.y))")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.18), in: Capsule())
                        }
                    }
            }
            .chartYScale(domain: 0...100)
            .chartXAxis {
                AxisMarks(values: .stride(by: 10)) { _ in
                    AxisValueLabel().font(.caption2.monospacedDigit()).foregroundStyle(Color.secondary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: [0, 25, 50, 75, 100]) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(quietGrid)
                    AxisValueLabel().font(.caption2.monospacedDigit()).foregroundStyle(Color.secondary)
                }
            }
            .animation(.smooth(duration: 0.8), value: tick)
        }
    }
}

// MARK: - Surface Plot 3D

// Chart3D with a SurfacePlot of a damped ripple, colored by height
// (macOS 26). The plot box uses one unit length for all three axes, so
// y is scaled by 6 to be visible against a ±12 x/z domain; there is no
// per-axis aspect control. Values outside the y domain are cut off. Chart3D draws only a placeholder under
// offscreen rendering (ImageRenderer), so it needs a live window. It
// has no axis customization, selection, or annotations, and accepts
// only PointMark, RuleMark, RectangleMark, and SurfacePlot.
//
// Chart3D has no animation API and Chart3DPose is not Animatable. Spin
// drives the pose from a TimelineView every frame; Ripple also passes a
// new phase into the SurfacePlot closure, which re-meshes the surface
// every frame.
// The pose buttons set the binding inside withAnimation, and the camera
// snaps: there is no tween (checked live on macOS 26.6 with a 4 s
// animation). The .heightBased preset colors the surface; the
// .heightBased(Gradient(...)) overload drew one flat color here.
private struct SurfacePlotCard: View {
    @State private var clock = FrameClock()
    @State private var spinning = true
    @State private var rippling = false
    @State private var pose = Chart3DPose(
        azimuth: .degrees(35),
        inclination: .degrees(25)
    )

    var body: some View {
        TimelineView(.animation(paused: !spinning && !rippling)) { ctx in
            let t = clock.tick(ctx.date)
            card(t: t)
        }
    }

    private func card(t: Double) -> some View {
        let phase = rippling ? 2 * t : 0
        let spinPose = Chart3DPose(
            azimuth: .degrees(35 + 20 * t),
            inclination: .degrees(25)
        )
        return LimitCard(
            title: "Surface Plot 3D",
            limit: "Chart3D + SurfacePlot · Spin moves the camera, Ripple re-meshes per frame · Chart3DPose is not Animatable",
            trailing: spinning || rippling ? clock.fpsLabel : "drag to rotate"
        ) {
            ZStack(alignment: .bottomLeading) {
                Chart3D {
                    SurfacePlot(x: "x", y: "y", z: "z") { x, z in
                        let r = (x * x + z * z).squareRoot()
                        return 6 * cos(r - phase) * exp(-r / 7)
                    }
                    .foregroundStyle(.heightBased)
                    .roughness(0.4)
                }
                .chartXScale(domain: -12...12)
                .chartZScale(domain: -12...12)
                .chartYScale(domain: -7...7)
                .chart3DPose(spinning ? .constant(spinPose) : $pose)
                .chart3DCameraProjection(.perspective)

                HStack(spacing: 6) {
                    Toggle("Spin", isOn: $spinning)
                    Toggle("Ripple", isOn: $rippling)
                    Divider().frame(height: 14)
                    Button("Default") { animatePose(.default) }
                    Button("Top") { animatePose(.top) }
                    Button("Front") { animatePose(.front) }
                }
                .buttonStyle(.bordered)
                .toggleStyle(.button)
                .controlSize(.small)
            }
        }
    }

    private func animatePose(_ target: Chart3DPose) {
        spinning = false
        withAnimation(.easeInOut(duration: 1.2)) { pose = target }
    }
}

// MARK: - Previews

#Preview("Function Plot Singularities") {
    FunctionPlotCard()
        .frame(width: 640, height: 420)
}

#Preview("100k Vectorized Points") {
    VectorizedScatterCard()
        .frame(width: 640, height: 420)
}

#Preview("Log-Scale Latency Heatmap") {
    LogHeatmapCard()
        .frame(width: 640, height: 420)
}

#Preview("Scrollable Decade") {
    ScrollableDecadeCard()
        .frame(width: 640, height: 420)
}

#Preview("Long-Tail Donut") {
    LongTailDonutCard()
        .frame(width: 640, height: 420)
}

#Preview("Annotation Overflow") {
    AnnotationOverflowCard()
        .frame(width: 640, height: 420)
}

#Preview("Surface Plot 3D") {
    SurfacePlotCard()
        .frame(width: 640, height: 420)
}
