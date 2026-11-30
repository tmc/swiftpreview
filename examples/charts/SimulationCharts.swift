import Charts
import SwiftUI

// The previews in this file drive Swift Charts from small simulations:
// a damped harmonograph drawn by a parametric function plot, two double
// pendulums diverging from a 10⁻⁹ rad difference, a spectrogram computed
// by a DFT every frame, and four sorting algorithms racing on one input.

// MARK: - Card shell

private struct SimCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let subtitle: String
    var trailing: String? = nil
    @ViewBuilder let content: Content

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.07, green: 0.08, blue: 0.10)
            : Color(red: 0.98, green: 0.98, blue: 0.99)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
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

// SimClock reports seconds since the view appeared and the frame rate a
// TimelineView actually achieves. It is a reference type so ticking it
// from body does not invalidate the view.
@MainActor
private final class SimClock {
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
    // match digit width under monospacedDigit, so the badge keeps its width.
    var fpsLabel: String {
        let n = fps == 0 ? "–" : String(Int(fps.rounded()))
        return String(repeating: "\u{2007}", count: max(0, 3 - n.count)) + n + " fps"
    }
}

private struct Cell {
    let x0: Double
    let x1: Double
    let y0: Double
    let y1: Double
    let color: Color
}

private struct TracePoint {
    let x: Double
    let y: Double
    let series: Int
    let color: Color
}

// MARK: - Harmonograph

// Harmonograph is two damped pendulums per axis, as on the Victorian
// drawing machine:
//
//	x(s) = e^(−ds)·(sin(fx·s + p1) + sin(gx·s + p2))
//	y(s) = e^(−ds)·(sin(fy·s + p3) + sin(gy·s + p4))
private struct Harmonograph: Sendable {
    var fx = 2.0, gx = 3.0, fy = 3.0, gy = 2.0
    var p1 = 0.0, p2 = 0.0, p3 = 0.0, p4 = 0.0
    var decay = 0.012

    func point(_ s: Double) -> (x: Double, y: Double) {
        let e = exp(-decay * s)
        return (
            x: e * (sin(fx * s + p1) + sin(gx * s + p2)),
            y: e * (sin(fy * s + p3) + sin(gy * s + p4))
        )
    }
}

// The whole figure is one parametric LinePlot(x:y:t:domain:) evaluated
// over 160 radians; Charts picks the sampling. The phases and a small
// detuning drift with time, so the figure never repeats, and a second
// short LinePlot runs along it as the pen.
private struct HarmonographCard: View {
    private static let length = 160.0
    @State private var clock = SimClock()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { ctx in
            let t = clock.tick(ctx.date)
            card(t: t)
        }
    }

    private func card(t: Double) -> some View {
        var h = Harmonograph()
        h.fx = 2.0 + 0.015 * sin(0.05 * t)
        h.gy = 2.0 + 0.010 * cos(0.04 * t)
        h.p1 = 0.35 * t
        h.p3 = Double.pi / 2 + 0.21 * t
        h.p4 = Double.pi / 3
        let curve = h
        let pen = (t * 14).truncatingRemainder(dividingBy: Self.length - 10)
        let ratio = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(3))
        return SimCard(
            title: "Harmonograph",
            subtitle: "One parametric LinePlot(x:y:t:) over 160 rad, detuned \(curve.fx.formatted(ratio)) : 3 · the pen is a second plot",
            trailing: clock.fpsLabel
        ) {
            Chart {
                LinePlot(x: "x", y: "y", t: "s", domain: 0...Self.length) { s in curve.point(s) }
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.cyan, .purple, .pink],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
                    .lineStyle(StrokeStyle(lineWidth: 0.8))
                    .opacity(0.55)
                LinePlot(x: "x", y: "y", t: "s", domain: pen...(pen + 10)) { s in curve.point(s) }
                    .foregroundStyle(Color.white.opacity(0.9))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            .chartXScale(domain: -2.1...2.1)
            .chartYScale(domain: -2.1...2.1)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Double Pendulum

private struct PendulumState {
    var a1: Double
    var a2: Double
    var w1: Double
    var w2: Double

    static func + (l: Self, r: Self) -> Self {
        Self(a1: l.a1 + r.a1, a2: l.a2 + r.a2, w1: l.w1 + r.w1, w2: l.w2 + r.w2)
    }

    static func * (k: Double, s: Self) -> Self {
        Self(a1: k * s.a1, a2: k * s.a2, w1: k * s.w1, w2: k * s.w2)
    }

    // tip returns the position of the second bob for unit arms and masses.
    var tip: (x: Double, y: Double) {
        (x: sin(a1) + sin(a2), y: -cos(a1) - cos(a2))
    }
}

// pendulumRate is the equation of motion for two unit masses on unit
// arms under g = 9.81.
private func pendulumRate(_ s: PendulumState) -> PendulumState {
    let g = 9.81
    let d = s.a1 - s.a2
    let den = 3 - cos(2 * d)
    let acc1 = (-3 * g * sin(s.a1) - g * sin(s.a1 - 2 * s.a2)
        - 2 * sin(d) * (s.w2 * s.w2 + s.w1 * s.w1 * cos(d))) / den
    let acc2 = 2 * sin(d) * (2 * s.w1 * s.w1 + 2 * g * cos(s.a1) + s.w2 * s.w2 * cos(d)) / den
    return PendulumState(a1: s.w1, a2: s.w2, w1: acc1, w2: acc2)
}

private func rk4(_ s: PendulumState, _ h: Double) -> PendulumState {
    let k1 = pendulumRate(s)
    let k2 = pendulumRate(s + (h / 2) * k1)
    let k3 = pendulumRate(s + (h / 2) * k2)
    let k4 = pendulumRate(s + h * k3)
    return s + (h / 6) * (k1 + 2 * k2 + 2 * k3 + k4)
}

private struct SeparationSample {
    let t: Double
    let d: Double
}

// PendulumPair integrates two pendulums whose second arms start 10⁻⁹ rad
// apart. It advances once per distinct frame time, at a fixed 480 Hz step.
@MainActor
private final class PendulumPair {
    static let trailLength = 360
    static let runLength = 40.0

    private(set) var a = PendulumState(a1: 0, a2: 0, w1: 0, w2: 0)
    private(set) var b = PendulumState(a1: 0, a2: 0, w1: 0, w2: 0)
    private(set) var trailA: [(x: Double, y: Double)] = []
    private(set) var trailB: [(x: Double, y: Double)] = []
    private(set) var separation: [SeparationSample] = []
    private(set) var simTime = 0.0
    private var last: Double?

    init() { reset() }

    func reset() {
        a = PendulumState(a1: 2.6, a2: 2.2, w1: 0, w2: 0)
        b = a
        b.a2 += 1e-9
        trailA = []
        trailB = []
        separation = []
        simTime = 0
        // Start mid-swing, with a trail, rather than from rest.
        for _ in 0..<90 {
            integrate(steps: 8)
        }
    }

    func advance(to t: Double) {
        guard let last else {
            self.last = t
            return
        }
        let h = 1.0 / 480
        let steps = Int(min(t - last, 1.0 / 15) / h)
        guard steps > 0 else { return }
        self.last = last + Double(steps) * h
        integrate(steps: steps)
    }

    // integrate advances both pendulums by steps fixed 480 Hz steps and
    // records one trail and separation sample.
    private func integrate(steps: Int) {
        let h = 1.0 / 480
        for _ in 0..<steps {
            a = rk4(a, h)
            b = rk4(b, h)
        }
        simTime += Double(steps) * h
        trailA.append(a.tip)
        trailB.append(b.tip)
        if trailA.count > Self.trailLength {
            trailA.removeFirst(trailA.count - Self.trailLength)
            trailB.removeFirst(trailB.count - Self.trailLength)
        }
        let dx = a.tip.x - b.tip.x
        let dy = a.tip.y - b.tip.y
        separation.append(SeparationSample(t: simTime, d: max(1e-12, (dx * dx + dy * dy).squareRoot())))
        if simTime > Self.runLength {
            reset()
        }
    }
}

// fadingTrail splits a trail into short series whose opacity rises toward
// the head. A vectorized LinePlot has one style per series, so fading
// along one line takes many series.
private func fadingTrail(_ trail: [(x: Double, y: Double)], base: Int, color: Color) -> [TracePoint] {
    let chunk = 18
    var out = [TracePoint]()
    out.reserveCapacity(trail.count + trail.count / chunk + 1)
    var start = 0
    var series = base
    while start < trail.count - 1 {
        let end = min(start + chunk + 1, trail.count)
        let alpha = 0.05 + 0.95 * Double(end) / Double(trail.count)
        let c = color.opacity(alpha * alpha)
        for i in start..<end {
            out.append(TracePoint(x: trail[i].x, y: trail[i].y, series: series, color: c))
        }
        start = end - 1
        series += 1
    }
    return out
}

private func arm(_ s: PendulumState, series: Int, color: Color) -> [TracePoint] {
    let x1 = sin(s.a1)
    let y1 = -cos(s.a1)
    return [
        TracePoint(x: 0, y: 0, series: series, color: color),
        TracePoint(x: x1, y: y1, series: series, color: color),
        TracePoint(x: x1 + sin(s.a2), y: y1 - cos(s.a2), series: series, color: color),
    ]
}

// Two pendulums, orange and cyan, start 10⁻⁹ rad apart and trace one
// path for about ten seconds before chaos pulls them apart. The chart
// at right plots their separation on a log axis: the straight climb is the
// exponential divergence, and its slope is the Lyapunov exponent.
private struct DoublePendulumCard: View {
    @State private var clock = SimClock()
    @State private var pair = PendulumPair()

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = clock.tick(ctx.date)
            let _ = pair.advance(to: t)
            card()
        }
        .contentShape(Rectangle())
        .onTapGesture { pair.reset() }
    }

    private func card() -> some View {
        let orange = Color(red: 1.0, green: 0.62, blue: 0.25)
        let cyan = Color(red: 0.35, green: 0.85, blue: 1.0)
        var lines = fadingTrail(pair.trailA, base: 0, color: orange)
        lines += fadingTrail(pair.trailB, base: 10_000, color: cyan)
        lines += arm(pair.a, series: -1, color: orange)
        lines += arm(pair.b, series: -2, color: cyan)
        let bobs = [pair.a.tip, pair.b.tip].enumerated().map { i, p in
            TracePoint(x: p.x, y: p.y, series: i, color: i == 0 ? orange : cyan)
        }
        let gap = pair.separation.last?.d ?? 1e-9
        return SimCard(
            title: "Double Pendulum",
            subtitle: "Two RK4 pendulums started 10⁻⁹ rad apart · log-scale separation at right · tap to restart",
            trailing: "Δ \(gap.formatted(.number.notation(.scientific).precision(.significantDigits(2)))) · \(clock.fpsLabel)"
        ) {
            HStack(alignment: .center, spacing: 16) {
                Chart {
                    LinePlot(lines, x: .value("x", \.x), y: .value("y", \.y), series: .value("s", \.series))
                        .foregroundStyle(\.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    PointPlot(bobs, x: .value("x", \.x), y: .value("y", \.y))
                        .foregroundStyle(\.color)
                        .symbolSize(70)
                }
                .chartXScale(domain: -2.1...2.1)
                .chartYScale(domain: -2.1...2.1)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .aspectRatio(1, contentMode: .fit)

                Chart {
                    LinePlot(pair.separation, x: .value("t", \.t), y: .value("Δ", \.d))
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                }
                .chartXScale(domain: 0...PendulumPair.runLength)
                .chartYScale(domain: 1e-10...10, type: .log)
                .chartXAxis {
                    AxisMarks(values: [0, 10, 20, 30, 40]) { v in
                        AxisGridLine().foregroundStyle(Color.secondary.opacity(0.2))
                        AxisValueLabel { Text("\(v.as(Int.self) ?? 0)s").foregroundStyle(Color.secondary) }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: [1e-9, 1e-6, 1e-3, 1.0]) { v in
                        AxisGridLine().foregroundStyle(Color.secondary.opacity(0.2))
                        AxisValueLabel {
                            Text((v.as(Double.self) ?? 0).formatted(.number.notation(.scientific).precision(.significantDigits(1))))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Live Spectrogram

// heat maps v in 0...1 through black, violet, red, orange and pale yellow.
private func heat(_ v: Double) -> Color {
    let stops: [(Double, Double, Double)] = [
        (0.00, 0.00, 0.02),
        (0.28, 0.07, 0.45),
        (0.75, 0.15, 0.35),
        (0.98, 0.50, 0.12),
        (1.00, 0.95, 0.65),
    ]
    let x = min(max(v, 0), 1) * Double(stops.count - 1)
    let i = min(Int(x), stops.count - 2)
    let f = x - Double(i)
    let (r0, g0, b0) = stops[i]
    let (r1, g1, b1) = stops[i + 1]
    return Color(red: r0 + (r1 - r0) * f, green: g0 + (g1 - g0) * f, blue: b0 + (b1 - b0) * f)
}

// Spectrogram synthesizes a signal and keeps the magnitude spectrum of
// its most recent windows. Each column is a 128-sample Hann-windowed DFT
// of a fresh block, 64 bins from 0 to the 4 kHz Nyquist limit.
@MainActor
private final class Spectrogram {
    static let window = 128
    static let bins = 64
    static let columns = 100
    static let columnsPerSecond = 30.0
    private static let fs = 8000.0

    private(set) var cols: [[Color]] = []
    private var n = 0
    private var chirpPhase = 0.0
    private var tonePhase = 0.0
    private var rng: UInt64 = 0x9E37_79B9_7F4A_7C15
    private var last: Double?
    private var pending = 0.0
    private let cosTable: [Double]
    private let sinTable: [Double]
    private let hann: [Double]

    init() {
        let w = Self.window
        cosTable = (0..<w).map { cos(2 * Double.pi * Double($0) / Double(w)) }
        sinTable = (0..<w).map { sin(2 * Double.pi * Double($0) / Double(w)) }
        hann = (0..<w).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(w - 1)) }
        for _ in 0..<Self.columns {
            addColumn()
        }
    }

    func advance(to t: Double) {
        guard let last else {
            self.last = t
            return
        }
        pending += min(t - last, 0.25) * Self.columnsPerSecond
        self.last = t
        while pending >= 1 {
            pending -= 1
            addColumn()
        }
    }

    private func noise() -> Double {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        return Double(rng >> 11) / Double(1 << 53) * 2 - 1
    }

    private func addColumn() {
        let w = Self.window
        let fs = Self.fs
        var buf = [Double](repeating: 0, count: w)
        for i in 0..<w {
            let time = Double(n) / fs
            let fc = 1900 + 1500 * sin(2 * Double.pi * time / 2.5)
            chirpPhase += 2 * Double.pi * fc / fs
            let ft = 1000 + 70 * sin(2 * Double.pi * 5 * time)
            tonePhase += 2 * Double.pi * ft / fs
            let gate = sin(2 * Double.pi * time / 1.6) > 0 ? 1.0 : 0.0
            var s = 0.6 * sin(chirpPhase) + 0.25 * sin(2 * chirpPhase)
            s += 0.3 * gate * sin(tonePhase)
            s += (n % 9600 < 96 ? 1.2 : 0.015) * noise()
            buf[i] = s * hann[i]
            n += 1
        }
        var col = [Color]()
        col.reserveCapacity(Self.bins)
        for k in 0..<Self.bins {
            var re = 0.0
            var im = 0.0
            for i in 0..<w {
                let j = (k * i) % w
                re += buf[i] * cosTable[j]
                im -= buf[i] * sinTable[j]
            }
            let db = 20 * log10((re * re + im * im).squareRoot() + 1e-6)
            col.append(heat((db + 30) / 60))
        }
        cols.append(col)
        if cols.count > Self.columns {
            cols.removeFirst(cols.count - Self.columns)
        }
    }

    var cells: [Cell] {
        var out = [Cell]()
        out.reserveCapacity(cols.count * Self.bins)
        for (x, col) in cols.enumerated() {
            for (y, c) in col.enumerated() {
                out.append(Cell(x0: Double(x), x1: Double(x + 1), y0: Double(y), y1: Double(y + 1), color: c))
            }
        }
        return out
    }
}

// A spectrogram computed live: each new column is a DFT of a synthetic
// signal (a swept chirp with its second harmonic, a gated vibrato tone,
// and periodic clicks). Above 4 kHz the harmonic folds back down, which
// is aliasing, not a rendering bug. 6,400 RectanglePlot cells per frame.
private struct SpectrogramCard: View {
    @State private var clock = SimClock()
    @State private var spec = Spectrogram()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { ctx in
            let t = clock.tick(ctx.date)
            let _ = spec.advance(to: t)
            card()
        }
    }

    private func card() -> some View {
        let cells = spec.cells
        return SimCard(
            title: "Live Spectrogram",
            subtitle: "128-point DFT per column, \(Spectrogram.columns)×\(Spectrogram.bins) RectanglePlot cells · the folded harmonic is aliasing",
            trailing: clock.fpsLabel
        ) {
            Chart {
                RectanglePlot(
                    cells,
                    xStart: .value("x0", \.x0), xEnd: .value("x1", \.x1),
                    yStart: .value("y0", \.y0), yEnd: .value("y1", \.y1)
                )
                .foregroundStyle(\.color)
            }
            .chartXScale(domain: 0...Spectrogram.columns)
            .chartYScale(domain: 0...Spectrogram.bins)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 16, 32, 48, 64]) { v in
                    AxisValueLabel {
                        Text("\((v.as(Int.self) ?? 0) / 16) kHz").foregroundStyle(Color.secondary)
                    }
                }
            }
            .chartPlotStyle { $0.background(Color.black) }
        }
    }
}

// MARK: - Sorting Race

private struct SortFrame {
    let values: [Int]
    let hot: [Int]
}

private func bubbleSortFrames(_ input: [Int]) -> [SortFrame] {
    var a = input
    var frames = [SortFrame]()
    for i in 0..<a.count {
        for j in 0..<(a.count - 1 - i) {
            frames.append(SortFrame(values: a, hot: [j, j + 1]))
            if a[j] > a[j + 1] {
                a.swapAt(j, j + 1)
            }
        }
    }
    frames.append(SortFrame(values: a, hot: []))
    return frames
}

private func insertionSortFrames(_ input: [Int]) -> [SortFrame] {
    var a = input
    var frames = [SortFrame]()
    for i in 1..<a.count {
        var j = i
        while j > 0 {
            frames.append(SortFrame(values: a, hot: [j - 1, j]))
            guard a[j - 1] > a[j] else { break }
            a.swapAt(j - 1, j)
            j -= 1
        }
    }
    frames.append(SortFrame(values: a, hot: []))
    return frames
}

private func quickSortFrames(_ input: [Int]) -> [SortFrame] {
    var a = input
    var frames = [SortFrame]()
    func sort(_ lo: Int, _ hi: Int) {
        guard lo < hi else { return }
        let pivot = a[hi]
        var i = lo
        for j in lo..<hi {
            frames.append(SortFrame(values: a, hot: [j, hi]))
            if a[j] < pivot {
                a.swapAt(i, j)
                i += 1
            }
        }
        a.swapAt(i, hi)
        sort(lo, i - 1)
        sort(i + 1, hi)
    }
    sort(0, a.count - 1)
    frames.append(SortFrame(values: a, hot: []))
    return frames
}

// mergeSortFrames records each write of a bottom-up merge sort.
private func mergeSortFrames(_ input: [Int]) -> [SortFrame] {
    var a = input
    var frames = [SortFrame]()
    var width = 1
    while width < a.count {
        var lo = 0
        while lo < a.count {
            let mid = min(lo + width, a.count)
            let hi = min(lo + 2 * width, a.count)
            var merged = [Int]()
            var i = lo
            var j = mid
            while i < mid || j < hi {
                if j >= hi || (i < mid && a[i] <= a[j]) {
                    merged.append(a[i])
                    i += 1
                } else {
                    merged.append(a[j])
                    j += 1
                }
            }
            for (k, v) in merged.enumerated() {
                a[lo + k] = v
                frames.append(SortFrame(values: a, hot: [lo + k]))
            }
            lo = hi
        }
        width *= 2
    }
    frames.append(SortFrame(values: a, hot: []))
    return frames
}

private struct SortLane {
    let name: String
    let frames: [SortFrame]
}

// SortRace shuffles one input, records every algorithm's frames, and
// starts over with a new shuffle once the slowest has finished.
@MainActor
private final class SortRace {
    static let count = 40
    static let stepsPerSecond = 90.0

    private(set) var lanes: [SortLane] = []
    private var seed: UInt64 = 42
    private var start: Double?

    init() { shuffle() }

    private func shuffle() {
        var values = Array(1...Self.count)
        for i in stride(from: values.count - 1, to: 0, by: -1) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            values.swapAt(i, Int(seed >> 33) % (i + 1))
        }
        lanes = [
            SortLane(name: "Bubble", frames: bubbleSortFrames(values)),
            SortLane(name: "Insertion", frames: insertionSortFrames(values)),
            SortLane(name: "Merge", frames: mergeSortFrames(values)),
            SortLane(name: "Quick", frames: quickSortFrames(values)),
        ]
    }

    // step returns the frame index every lane has reached at time t.
    func step(at t: Double) -> Int {
        let s = start ?? t
        start = s
        let longest = lanes.map(\.frames.count).max() ?? 0
        let step = Int((t - s) * Self.stepsPerSecond)
        if step > longest + Int(2 * Self.stepsPerSecond) {
            shuffle()
            start = t
            return 0
        }
        return step
    }
}

private struct SortLaneView: View {
    let lane: SortLane
    let step: Int

    var body: some View {
        let i = min(step, lane.frames.count - 1)
        let frame = lane.frames[i]
        let done = i == lane.frames.count - 1
        let n = Double(SortRace.count)
        let cells = frame.values.enumerated().map { x, v in
            let hot = frame.hot.contains(x)
            let color = hot
                ? Color.white
                : Color(hue: 0.78 * Double(v) / n, saturation: done ? 0.75 : 0.45, brightness: done ? 1 : 0.75)
            return Cell(x0: Double(x) + 0.1, x1: Double(x) + 0.9, y0: 0, y1: Double(v), color: color)
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(lane.name).font(.caption.weight(.semibold))
                Spacer()
                Text(done ? "done · \(lane.frames.count - 1) steps" : "\(i) steps")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(done ? Color.green : Color.secondary)
            }
            Chart {
                RectanglePlot(
                    cells,
                    xStart: .value("x0", \.x0), xEnd: .value("x1", \.x1),
                    yStart: .value("y0", \.y0), yEnd: .value("y1", \.y1)
                )
                .foregroundStyle(\.color)
            }
            .chartXScale(domain: 0...Double(SortRace.count))
            .chartYScale(domain: 0...n)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
        }
    }
}

// Bubble, insertion, merge and quick sort run on the same shuffle at
// one step (a compare or a write) per tick. Every frame of every
// algorithm is recorded up front; the charts only replay them.
private struct SortingRaceCard: View {
    @State private var clock = SimClock()
    @State private var race = SortRace()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { ctx in
            let t = clock.tick(ctx.date)
            card(step: race.step(at: t))
        }
    }

    private func card(step: Int) -> some View {
        SimCard(
            title: "Sorting Race",
            subtitle: "Four algorithms, one shuffle of \(SortRace.count), one compare or write per step at \(Int(SortRace.stepsPerSecond))/s",
            trailing: clock.fpsLabel
        ) {
            Grid(horizontalSpacing: 18, verticalSpacing: 12) {
                GridRow {
                    SortLaneView(lane: race.lanes[0], step: step)
                    SortLaneView(lane: race.lanes[1], step: step)
                }
                GridRow {
                    SortLaneView(lane: race.lanes[2], step: step)
                    SortLaneView(lane: race.lanes[3], step: step)
                }
            }
        }
    }
}

#Preview("Harmonograph") {
    HarmonographCard()
        .frame(width: 640, height: 420)
}

#Preview("Double Pendulum") {
    DoublePendulumCard()
        .frame(width: 640, height: 420)
}

#Preview("Live Spectrogram") {
    SpectrogramCard()
        .frame(width: 640, height: 420)
}

#Preview("Sorting Race") {
    SortingRaceCard()
        .frame(width: 640, height: 420)
}
