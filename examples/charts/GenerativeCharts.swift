import Charts
import SwiftUI

// The previews in this file use Swift Charts for things it was not
// designed to draw: Fourier epicycles, a cellular automaton, a fractal
// zoom, strange attractors in 2D and 3D, and an op-art illusion. Each
// is animated, and each reports its frame rate where that is the limit.

// MARK: - Card shell

private struct BendCard<Content: View>: View {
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

// BendClock reports seconds since the view appeared and the frame rate
// a TimelineView actually achieves. It is a reference type so ticking it
// from body does not invalidate the view.
@MainActor
private final class BendClock {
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

// MARK: - Fourier Epicycles

private struct Complex {
    var re: Double
    var im: Double
}

private struct Epicycle {
    let freq: Int
    let amp: Double
    let phase: Double
}

private struct PathPoint {
    let x: Double
    let y: Double
    let series: Int
}

// starOutline returns n points spaced evenly along a five-pointed star.
private func starOutline(_ n: Int) -> [Complex] {
    let vertices: [Complex] = (0..<10).map { i in
        let a = Double.pi / 2 + Double(i) * Double.pi / 5
        let r = i % 2 == 0 ? 10.0 : 4.0
        return Complex(re: r * cos(a), im: r * sin(a))
    }
    let perEdge = n / 10
    var pts = [Complex]()
    for i in 0..<10 {
        let a = vertices[i], b = vertices[(i + 1) % 10]
        for j in 0..<perEdge {
            let f = Double(j) / Double(perEdge)
            pts.append(Complex(re: a.re + f * (b.re - a.re), im: a.im + f * (b.im - a.im)))
        }
    }
    return pts
}

// fourier returns the discrete Fourier transform of z as epicycles,
// largest first.
private func fourier(_ z: [Complex]) -> [Epicycle] {
    let n = z.count
    var out = [Epicycle]()
    for k in 0..<n {
        let f = k <= n / 2 ? k : k - n
        var re = 0.0, im = 0.0
        for (j, p) in z.enumerated() {
            let a = -2 * Double.pi * Double(f) * Double(j) / Double(n)
            re += p.re * cos(a) - p.im * sin(a)
            im += p.re * sin(a) + p.im * cos(a)
        }
        re /= Double(n)
        im /= Double(n)
        out.append(Epicycle(freq: f, amp: (re * re + im * im).squareRoot(), phase: atan2(im, re)))
    }
    return out.sorted { $0.amp > $1.amp }
}

private let starPoints = starOutline(200)
private let starCycles = fourier(starPoints)

// joints returns the arm joints at time t: the running sums of the
// first terms epicycles, starting at the origin.
private func joints(_ cycles: ArraySlice<Epicycle>, t: Double) -> [Complex] {
    var p = Complex(re: 0, im: 0)
    var out = [p]
    for c in cycles {
        let a = Double(c.freq) * t + c.phase
        p.re += c.amp * cos(a)
        p.im += c.amp * sin(a)
        out.append(p)
    }
    return out
}

// Series ids for the non-circle paths; circles use 0, 1, 2, ...
private let targetSeries = -1
private let armSeries = -2
private let traceSeries = -3

// TraceCache holds the full tip path for one term count, so a frame
// only takes a prefix of it.
@MainActor
private final class TraceCache {
    static let samples = 400
    private var terms = -1
    private var path = [PathPoint]()

    func path(terms n: Int) -> [PathPoint] {
        if n != terms {
            terms = n
            let cycles = starCycles.prefix(n)
            path = (0...Self.samples).map { s in
                let t = 2 * Double.pi * Double(s) / Double(Self.samples)
                let tip = joints(cycles, t: t).last!
                return PathPoint(x: tip.re, y: tip.im, series: traceSeries)
            }
        }
        return path
    }
}

// Vectorized LinePlot connects points in data order, so a parametric
// curve, a polyline of rotating arms, and one closed circle per term
// can all be drawn as line series. Every LinePlot needs its own series:
// without one, all of them join into a single line styled like the
// first. Few terms ring at the star's corners (the Gibbs phenomenon);
// 200 terms trace it exactly.
private struct FourierEpicyclesCard: View {
    private static let termChoices = [3, 8, 20, 200]

    @State private var clock = BendClock()
    @State private var cache = TraceCache()
    @State private var terms = 8

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = 0.5 * clock.tick(ctx.date)
            card(t: t)
        }
    }

    private func card(t: Double) -> some View {
        let lap = t.truncatingRemainder(dividingBy: 2 * Double.pi)
        let cycles = starCycles.prefix(terms)
        let arm = joints(cycles, t: lap)

        var circles = [PathPoint]()
        for (i, c) in cycles.enumerated() where c.amp > 0.05 {
            let center = arm[i]
            for k in 0...36 {
                let a = 2 * Double.pi * Double(k) / 36
                circles.append(PathPoint(x: center.re + c.amp * cos(a), y: center.im + c.amp * sin(a), series: i))
            }
        }

        let shown = Int(lap / (2 * Double.pi) * Double(TraceCache.samples))
        let trace = Array(cache.path(terms: terms).prefix(shown + 1))
        let armPoints = arm.map { PathPoint(x: $0.re, y: $0.im, series: armSeries) }
        let target = (starPoints + [starPoints[0]]).map { PathPoint(x: $0.re, y: $0.im, series: targetSeries) }

        return BendCard(
            title: "Fourier Epicycles",
            subtitle: "\(terms) rotating circles, each a LinePlot series, redraw a star · few terms ring at the corners",
            trailing: "\(terms) terms · \(clock.fpsLabel)"
        ) {
            ZStack(alignment: .bottomTrailing) {
                Chart {
                    LinePlot(target, x: .value("x", \.x), y: .value("y", \.y), series: .value("path", \.series))
                        .foregroundStyle(Color.secondary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    LinePlot(circles, x: .value("x", \.x), y: .value("y", \.y), series: .value("circle", \.series))
                        .foregroundStyle(Color.teal.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 0.75))
                    LinePlot(armPoints, x: .value("x", \.x), y: .value("y", \.y), series: .value("path", \.series))
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1.25))
                    LinePlot(trace, x: .value("x", \.x), y: .value("y", \.y), series: .value("path", \.series))
                        .foregroundStyle(Color.pink)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                .chartXScale(domain: -15...15)
                .chartYScale(domain: -15...15)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)

                Picker("Terms", selection: $terms) {
                    ForEach(Self.termChoices, id: \.self) { n in
                        Text("\(n)").tag(n)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 180)
            }
        }
    }
}

// MARK: - Game of Life

private struct LifeCell {
    let x0: Double
    let x1: Double
    let y0: Double
    let y1: Double
    let color: Color
}

private let gosperGun: [(Int, Int)] = [
    (24, 0), (22, 1), (24, 1), (12, 2), (13, 2), (20, 2), (21, 2), (34, 2), (35, 2),
    (11, 3), (15, 3), (20, 3), (21, 3), (34, 3), (35, 3), (0, 4), (1, 4), (10, 4),
    (16, 4), (20, 4), (21, 4), (0, 5), (1, 5), (10, 5), (14, 5), (16, 5), (17, 5),
    (22, 5), (24, 5), (10, 6), (16, 6), (24, 6), (11, 7), (15, 7), (12, 8), (13, 8),
]

private let acorn: [(Int, Int)] = [(1, 0), (3, 1), (0, 2), (1, 2), (4, 2), (5, 2), (6, 2)]

// LifeBoard is a toroidal Conway's Life board. Each cell stores its age
// in generations (0 is dead) so the chart can color by age.
@MainActor
private final class LifeBoard {
    let width = 80
    let height = 48
    private(set) var generation = 0
    private var ages: [UInt8]
    private var lastStep: Date?

    init() {
        ages = []
        reset()
    }

    func reset() {
        ages = Array(repeating: 0, count: width * height)
        generation = 0
        place(gosperGun, at: (2, 3))
        place(acorn, at: (52, 30))
    }

    private func place(_ cells: [(Int, Int)], at origin: (Int, Int)) {
        for (x, y) in cells {
            ages[(origin.1 + y) * width + origin.0 + x] = 1
        }
    }

    // advance steps once per distinct timeline date, so repeated body
    // evaluations within a frame do not skip generations.
    func advance(_ date: Date) {
        if lastStep == date { return }
        lastStep = date
        step()
    }

    private func step() {
        var next = ages
        for y in 0..<height {
            for x in 0..<width {
                var n = 0
                for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let nx = (x + dx + width) % width
                        let ny = (y + dy + height) % height
                        if ages[ny * width + nx] > 0 { n += 1 }
                    }
                }
                let i = y * width + x
                let age = ages[i]
                if age > 0 {
                    next[i] = (n == 2 || n == 3) ? min(age, 254) + 1 : 0
                } else {
                    next[i] = n == 3 ? 1 : 0
                }
            }
        }
        ages = next
        generation += 1
    }

    var population: Int { ages.reduce(0) { $0 + ($1 > 0 ? 1 : 0) } }

    var cells: [LifeCell] {
        var out = [LifeCell]()
        for y in 0..<height {
            for x in 0..<width {
                let age = ages[y * width + x]
                guard age > 0 else { continue }
                let t = min(1, Double(age) / 40)
                let fy = Double(height - 1 - y)
                out.append(LifeCell(
                    x0: Double(x) + 0.08, x1: Double(x) + 0.92,
                    y0: fy + 0.08, y1: fy + 0.92,
                    color: Color(hue: 0.15 + 0.55 * t, saturation: 0.75, brightness: 1 - 0.35 * t)
                ))
            }
        }
        return out
    }
}

// A Gosper glider gun and an acorn on an 80 × 48 torus, drawn as one
// vectorized RectanglePlot. Gliders wrap around and eventually wreck the
// gun. Cells are colored by age. Tap to reset.
private struct GameOfLifeCard: View {
    @State private var board = LifeBoard()
    @State private var clock = BendClock()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { ctx in
            let _ = board.advance(ctx.date)
            let _ = clock.tick(ctx.date)
            card
        }
    }

    private var card: some View {
        BendCard(
            title: "Game of Life",
            subtitle: "Conway's Life on a torus, one RectanglePlot of live cells colored by age · tap to reset",
            trailing: "gen \(board.generation) · pop \(board.population) · \(clock.fpsLabel)"
        ) {
            Chart {
                RectanglePlot(
                    board.cells,
                    xStart: .value("x0", \.x0), xEnd: .value("x1", \.x1),
                    yStart: .value("y0", \.y0), yEnd: .value("y1", \.y1)
                )
                .foregroundStyle(\.color)
            }
            .chartXScale(domain: 0...board.width)
            .chartYScale(domain: 0...board.height)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartPlotStyle { $0.background(Color.black.opacity(0.35)) }
            .aspectRatio(Double(board.width) / Double(board.height), contentMode: .fit)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { board.reset() }
        }
    }
}

// MARK: - Mandelbrot Zoom

private struct FractalCell {
    let x0: Double
    let x1: Double
    let y0: Double
    let y1: Double
    let color: Color
}

// mandelbrot returns the escaping cells of a cols × rows grid centered
// on (cx, cy) with half-width r. Points inside the set are omitted and
// show the plot background.
private func mandelbrot(cx: Double, cy: Double, r: Double, cols: Int, rows: Int, maxIter: Int) -> [FractalCell] {
    var out = [FractalCell]()
    out.reserveCapacity(cols * rows)
    let rh = r * Double(rows) / Double(cols)
    for row in 0..<rows {
        let ci = cy + rh * (1 - 2 * (Double(row) + 0.5) / Double(rows))
        for col in 0..<cols {
            let cr = cx + r * (2 * (Double(col) + 0.5) / Double(cols) - 1)
            var zr = 0.0, zi = 0.0, n = 0
            var m = 0.0
            while n < maxIter {
                let t = zr * zr - zi * zi + cr
                zi = 2 * zr * zi + ci
                zr = t
                m = zr * zr + zi * zi
                if m > 256 { break }
                n += 1
            }
            guard n < maxIter else { continue }
            let mu = Double(n) + 1 - log2(log(m) / 2)
            let hue = (0.62 + 0.018 * mu).truncatingRemainder(dividingBy: 1)
            let fy = Double(rows - 1 - row)
            out.append(FractalCell(
                x0: Double(col), x1: Double(col + 1),
                y0: fy, y1: fy + 1,
                color: Color(hue: hue, saturation: 0.8, brightness: min(1, 0.25 + mu / 40))
            ))
        }
    }
    return out
}

// A continuous zoom into Seahorse Valley, recomputed every frame as a
// 120 × 80 vectorized RectanglePlot. The zoom resets at 10⁻⁶; Double
// precision would hold to about 10⁻¹³, but iteration counts and frame
// time grow with depth.
private struct MandelbrotZoomCard: View {
    private static let cols = 120
    private static let rows = 80
    private static let center = (x: -0.743643887037151, y: 0.131825904205330)

    @State private var clock = BendClock()

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = clock.tick(ctx.date).truncatingRemainder(dividingBy: 24)
            let r = 1.6 * pow(10, -0.25 * t)
            card(r: r)
        }
    }

    private func card(r: Double) -> some View {
        let depth = log10(1.6 / r)
        let maxIter = 64 + Int(36 * depth)
        let cells = mandelbrot(
            cx: Self.center.x, cy: Self.center.y, r: r,
            cols: Self.cols, rows: Self.rows, maxIter: maxIter
        )
        return BendCard(
            title: "Mandelbrot Zoom",
            subtitle: "\(Self.cols * Self.rows) RectanglePlot cells recomputed per frame, \(maxIter) iterations deep",
            trailing: "×\(Int(1.6 / r).formatted(.number.notation(.compactName))) · \(clock.fpsLabel)"
        ) {
            Chart {
                RectanglePlot(
                    cells,
                    xStart: .value("x0", \.x0), xEnd: .value("x1", \.x1),
                    yStart: .value("y0", \.y0), yEnd: .value("y1", \.y1)
                )
                .foregroundStyle(\.color)
            }
            .chartXScale(domain: 0...Self.cols)
            .chartYScale(domain: 0...Self.rows)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartPlotStyle { $0.background(Color.black) }
            .aspectRatio(Double(Self.cols) / Double(Self.rows), contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Lorenz Attractor 3D

private struct LorenzPoint: Identifiable {
    let id: Int
    let x: Double
    let y: Double
    let z: Double
    let color: Color
}

// lorenzPath integrates the Lorenz system (σ = 10, ρ = 28, β = 8/3) with
// RK4 and returns every third point. The first 2,000 steps are dropped:
// from near the origin the orbit spirals slowly around one fixed point
// for about 1,500 steps before it reaches the two-lobed attractor.
private func lorenzPath(steps: Int) -> [LorenzPoint] {
    func f(_ p: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(10 * (p.y - p.x), p.x * (28 - p.z) - p.y, p.x * p.y - 8.0 / 3.0 * p.z)
    }
    let dt = 0.008
    var p = SIMD3<Double>(0.1, 0, 0)
    var out = [LorenzPoint]()
    let transient = 2000
    for i in 0..<(steps + transient) {
        let k1 = f(p)
        let k2 = f(p + dt / 2 * k1)
        let k3 = f(p + dt / 2 * k2)
        let k4 = f(p + dt * k3)
        p += dt / 6 * (k1 + 2 * k2 + 2 * k3 + k4)
        guard i >= transient, i % 3 == 0 else { continue }
        let t = Double(out.count) / Double(steps / 3)
        out.append(LorenzPoint(
            id: out.count, x: p.x, y: p.y, z: p.z,
            color: Color(hue: 0.55 + 0.4 * t, saturation: 0.7, brightness: 1)
        ))
    }
    return out
}

private let lorenz = lorenzPath(steps: 3000)

// The Lorenz butterfly drawn point by point in Chart3D while the camera
// orbits. Chart3D has no line mark, so the trajectory is PointMarks,
// and they are expensive: at 1,000 marks the window took seconds per
// frame and stopped answering accessibility queries. So the chart shows
// a 250-point comet moving along the precomputed path.
private struct LorenzAttractorCard: View {
    @State private var clock = BendClock()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = clock.tick(ctx.date)
            card(t: t)
        }
    }

    private func card(t: Double) -> some View {
        let head = 1 + Int(t * 60) % lorenz.count
        let tail = lorenz[max(0, head - 250)..<head]
        let pose = Chart3DPose(azimuth: .degrees(20 + 15 * t), inclination: .degrees(15))
        return BendCard(
            title: "Lorenz Attractor 3D",
            subtitle: "Chart3D PointMarks trace a chaotic trajectory · there is no 3D line mark",
            trailing: "\(tail.count) pts · \(clock.fpsLabel)"
        ) {
            Chart3D(tail) { p in
                PointMark(
                    x: .value("x", p.x),
                    y: .value("z", p.z - 25),
                    z: .value("y", p.y)
                )
                .foregroundStyle(p.color)
            }
            .chartXScale(domain: -25...25)
            .chartYScale(domain: -25...25)
            .chartZScale(domain: -30...30)
            .chart3DPose(pose)
            .chart3DCameraProjection(.perspective)
        }
    }
}

// MARK: - Clifford Attractor

private struct Dot {
    let x: Double
    let y: Double
}

// clifford iterates the Clifford map
//
//	x' = sin(a·y) + c·cos(a·x)
//	y' = sin(b·x) + d·cos(b·y)
//
// n times from (0.1, 0.1).
private func clifford(a: Double, b: Double, c: Double, d: Double, n: Int) -> [Dot] {
    var x = 0.1, y = 0.1
    var out = [Dot]()
    out.reserveCapacity(n)
    for _ in 0..<n {
        let nx = sin(a * y) + c * cos(a * x)
        let ny = sin(b * x) + d * cos(b * y)
        x = nx
        y = ny
        out.append(Dot(x: x, y: y))
    }
    return out
}

// A strange attractor whose four parameters drift on incommensurate
// periods around the classic (−1.4, 1.6, 1.0, 0.7), so the shape never
// repeats. Drift too far and the map falls into a periodic window: the
// 20k points collapse onto a handful of dots. All 20k are iterated and
// re-plotted every frame as one PointPlot.
private struct CliffordAttractorCard: View {
    private static let count = 20_000
    @State private var clock = BendClock()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = clock.tick(ctx.date)
            card(t: t)
        }
    }

    private func card(t: Double) -> some View {
        let a = -1.4 + 0.12 * sin(0.13 * t)
        let b = 1.6 + 0.12 * cos(0.17 * t)
        let c = 1.0 + 0.15 * sin(0.07 * t)
        let d = 0.7 + 0.15 * cos(0.11 * t)
        let dots = clifford(a: a, b: b, c: c, d: d, n: Self.count)
        let fmt = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(2))
        return BendCard(
            title: "Clifford Attractor",
            subtitle: "a \(a.formatted(fmt))  b \(b.formatted(fmt))  c \(c.formatted(fmt))  d \(d.formatted(fmt)) · 20k points re-iterated per frame",
            trailing: clock.fpsLabel
        ) {
            Chart {
                PointPlot(dots, x: .value("x", \.x), y: .value("y", \.y))
                    .symbolSize(1.5)
                    .foregroundStyle(Color(hue: 0.88 + 0.08 * sin(0.2 * t), saturation: 0.6, brightness: 1))
                    .opacity(0.3)
            }
            .chartXScale(domain: -2.3...2.3)
            .chartYScale(domain: -2...2)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .aspectRatio(2.3 / 2, contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Op-Art Sectors

// opRing draws one annulus of alternating stripes rotated by s stripes.
// SectorMark has no rotation, so the stripe straddling 12 o'clock is
// split into a leading and a trailing piece; the total stays constant
// and every stripe keeps its width as the ring turns.
private struct OpRing: View {
    let inner: Double
    let outer: Double
    let stripes: Int
    let s: Double

    var body: some View {
        let o = s - floor(s)
        let flip = Int(floor(s)).isMultiple(of: 2)
        let pieces = [o] + Array(repeating: 1.0, count: stripes - 1) + [1 - o]
        Chart(Array(pieces.enumerated()), id: \.offset) { i, w in
            let k = i == 0 ? stripes - 1 : (i == pieces.count - 1 ? stripes - 1 : i - 1)
            let light = k.isMultiple(of: 2) == flip
            SectorMark(
                angle: .value("w", w),
                innerRadius: .ratio(inner),
                outerRadius: .ratio(outer)
            )
            .foregroundStyle(light ? Color.white : Color.black)
        }
        .chartLegend(.hidden)
    }
}

// Ten rings of SectorMarks counter-rotating at different speeds. The
// stripes are static wedges; the motion and the apparent spiral come
// from the split-stripe trick above and from your visual system.
private struct OpArtSectorsCard: View {
    private static let rings = 10
    @State private var clock = BendClock()

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = clock.tick(ctx.date)
            card(t: t)
        }
    }

    private func card(t: Double) -> some View {
        BendCard(
            title: "Op-Art Sectors",
            subtitle: "10 counter-rotating donut charts, 37 SectorMarks each · SectorMark has no rotation offset",
            trailing: clock.fpsLabel
        ) {
            ZStack {
                ForEach(0..<Self.rings, id: \.self) { i in
                    let inner = 0.1 + 0.9 * Double(i) / Double(Self.rings)
                    let outer = 0.1 + 0.9 * Double(i + 1) / Double(Self.rings)
                    let dir = i.isMultiple(of: 2) ? 1.0 : -1.0
                    OpRing(inner: inner, outer: outer, stripes: 36, s: 0.5 * Double(i) + dir * t * (0.8 + 0.25 * Double(i)))
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Previews

#Preview("Fourier Epicycles") {
    FourierEpicyclesCard()
        .frame(width: 640, height: 420)
}

#Preview("Game of Life") {
    GameOfLifeCard()
        .frame(width: 640, height: 420)
}

#Preview("Mandelbrot Zoom") {
    MandelbrotZoomCard()
        .frame(width: 640, height: 420)
}

#Preview("Lorenz Attractor 3D") {
    LorenzAttractorCard()
        .frame(width: 640, height: 420)
}

#Preview("Clifford Attractor") {
    CliffordAttractorCard()
        .frame(width: 640, height: 420)
}

#Preview("Op-Art Sectors") {
    OpArtSectorsCard()
        .frame(width: 640, height: 420)
}
