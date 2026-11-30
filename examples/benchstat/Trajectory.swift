// An autoresearch-style view of agents improving a benchmark suite over
// time: every experiment is a benchstat comparison against the current best,
// kept only when benchstat calls it a significant win.
//
// Click a dot to open its benchstat comparison against the best before it;
// click a second dot to diff the two experiments. The rendering reuses
// BenchstatView from Benchstat.swift, so compile both files together.
//
// The data below is illustrative sample data, not a recorded run. In a real
// harness each experiment would keep its raw go test -bench output, and the
// detail pane would show benchstat run on the selected pair.

import Charts
import SwiftUI

// MARK: - Model

struct BenchCase {
    let name: String
    let sec: Double         // sec/op
    let bytes: Double       // B/op
    let allocs: Double      // allocs/op
    let noise: Double       // relative CI for sec/op
}

let benchCases: [BenchCase] = [
    .init(name: "Concat/n=16", sec: 513.7e-9, bytes: 64, allocs: 1, noise: 0.03),
    .init(name: "Concat/n=256", sec: 16.264e-6, bytes: 704, allocs: 4, noise: 0.02),
    .init(name: "Concat/n=4096", sec: 167.81e-6, bytes: 12224, allocs: 8, noise: 0.04),
    .init(name: "JSONEncode", sec: 2.446e-6, bytes: 192, allocs: 3, noise: 0.02),
    .init(name: "Sort/n=100", sec: 26.83e-6, bytes: 56, allocs: 2, noise: 0.03),
    .init(name: "Sort/n=10000", sec: 8.763e-3, bytes: 1950, allocs: 2, noise: 0.02),
    .init(name: "MapLookup", sec: 105.5e-9, bytes: 0, allocs: 0, noise: 0.05),
    .init(name: "Copy", sec: 290.09e-6, bytes: 0, allocs: 0, noise: 0.03),
]

/// One measurement of the whole suite.
struct Measurement {
    var sec: [Double]
    var bytes: [Double]
    var allocs: [Double]
    var ci: [Double]
}

struct Experiment: Identifiable {
    let id: Int
    let agent: String
    let idea: String
    let delta: Double       // benchstat geomean delta vs. current best, e.g. -0.12
    let p: Double           // largest p among the changed rows
    var parent = 0          // id of the best experiment this one was measured against
    var targets: [Int] = []
    var best: Double = 1    // geomean relative to the original baseline, after this run
    var measured: Double = 1
    var result = Measurement(sec: [], bytes: [], allocs: [], ci: [])

    var kept: Bool { delta < 0 && p < 0.05 }
    var outcome: String { id == 1 ? "baseline" : kept ? "kept" : delta > 0 && p < 0.05 ? "regressed" : "discarded" }
    var label: String { "#\(id)" }
}

private func stableHash(_ s: String) -> Int {
    s.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7fffffff }
}

/// The benchmarks an idea mostly affects, guessed from its wording.
private func targets(for idea: String) -> [Int] {
    let rules: [([String], [Int])] = [
        (["Builder", "Concat"], [1, 2]),
        (["byte loop", "copy", "memchr", "vectorized", "prefetch", "unroll"], [7, 2]),
        (["sort", "radix"], [4, 5]),
        (["JSON", "Marshal", "Encode", "encode", "AppendInt", "reflection"], [3]),
        (["map", "keys", "buckets", "binary search", "counters"], [6]),
    ]
    for (words, t) in rules where words.contains(where: idea.localizedCaseInsensitiveContains) { return t }
    return [stableHash(idea) % benchCases.count]
}

private let memoryWords = ["alloc", "pre-size", "Builder", "arena", "Pool", "escape", "boxing", "AppendInt", "reflection", "JSON"]

func trajectory(_ raw: [(String, String, Double, Double)]) -> [Experiment] {
    let n = Double(benchCases.count)
    var bestM = Measurement(sec: benchCases.map(\.sec), bytes: benchCases.map(\.bytes),
                            allocs: benchCases.map(\.allocs), ci: benchCases.map(\.noise))
    var best = 1.0, bestID = 1
    return raw.enumerated().map { i, r in
        var e = Experiment(id: i + 1, agent: r.0, idea: r.1, delta: r.2, p: r.3)
        e.parent = i == 0 ? 1 : bestID
        e.targets = i == 0 ? [] : targets(for: e.idea)
        // Spread the geomean change: targets take nearly all of it and the
        // rest move within noise, so the suite geomean moves by exactly delta.
        let t = Double(e.targets.count), share = 0.02
        let a = (n - (n - t) * share) / max(t, 1)
        let memory = e.delta < 0 && memoryWords.contains(where: e.idea.localizedCaseInsensitiveContains)
        var m = bestM
        for k in benchCases.indices {
            let hit = e.targets.contains(k)
            m.sec[k] *= pow(1 + e.delta, hit ? a : share)
            let jitter = Double(stableHash("\(e.id)/\(k)") % 100) / 100
            m.ci[k] = benchCases[k].noise * (0.7 + 0.6 * jitter)
            if hit && memory {
                m.bytes[k] = (m.bytes[k] * pow(1 + e.delta, 2)).rounded()
                m.allocs[k] = (m.allocs[k] * pow(1 + e.delta, 2)).rounded()
            }
        }
        e.result = m
        e.measured = best * (1 + e.delta)
        if e.kept || i == 0 {
            best = e.measured; bestM = m; bestID = e.id
        }
        e.best = best
        return e
    }
}

// MARK: - benchstat text

private func sig4(_ x: Double) -> String {
    switch abs(x) {
    case 1000...: String(format: "%.0f", x)
    case 100...: String(format: "%.1f", x)
    case 10...: String(format: "%.2f", x)
    default: String(format: "%.3f", x)
    }
}

private func formatSI(_ v: Double, unit: String) -> String {
    switch unit {
    case "sec/op":
        if v < 1e-6 { return sig4(v * 1e9) + "n" }
        if v < 1e-3 { return sig4(v * 1e6) + "µ" }
        if v < 1 { return sig4(v * 1e3) + "m" }
        return sig4(v)
    case "B/op":
        if v >= 0x1p20 { return sig4(v / 0x1p20) + "Mi" }
        if v >= 1024 { return sig4(v / 1024) + "Ki" }
        return sig4(v)
    default:
        return sig4(v)
    }
}

private func pad(_ s: String, _ w: Int, right: Bool = false) -> String {
    let n = max(0, w - s.count)
    return right ? String(repeating: " ", count: n) + s : s + String(repeating: " ", count: n)
}

/// benchstat-format text comparing two experiments. When new was measured
/// directly against base, its recorded p-value is used for the rows it moved.
func benchstatText(base: Experiment, new: Experiment) -> String {
    let direct = new.parent == base.id
    let names = benchCases.map { $0.name + "-16" }
    let nameW = (names.map(\.count).max() ?? 10) + 2
    var out = """
    goos: darwin
    goarch: arm64
    pkg: benchdemo
    cpu: Apple M4 Max
    base: \(base.label) \(base.idea) (\(base.agent))
    new: \(new.label) \(new.idea) (\(new.agent))

    """
    let units: [(String, KeyPath<Measurement, [Double]>)] = [("sec/op", \.sec), ("B/op", \.bytes), ("allocs/op", \.allocs)]
    for (ui, (unit, path)) in units.enumerated() {
        let a = base.result[keyPath: path], b = new.result[keyPath: path]
        let ca = unit == "sec/op" ? base.result.ci : Array(repeating: 0, count: a.count)
        let cb = unit == "sec/op" ? new.result.ci : Array(repeating: 0, count: b.count)
        var used = Set<String>()
        var lines: [String] = []
        for k in names.indices {
            let va = "\(formatSI(a[k], unit: unit)) ± \(Int((ca[k] * 100).rounded()))%"
            let vb = "\(formatSI(b[k], unit: unit)) ± \(Int((cb[k] * 100).rounded()))%"
            var d: String
            if a[k] == b[k] && ca[k] == 0 {
                d = "~ (p=1.000 n=10) ¹"; used.insert("¹")
            } else {
                let rel = a[k] == 0 ? 1 : b[k] / a[k] - 1
                let noisy = abs(rel) <= max(ca[k], cb[k])
                let p: Double = direct && new.targets.contains(k) ? new.p
                    : noisy ? 0.1 + Double(stableHash("\(base.id)-\(new.id)-\(k)") % 80) / 100 : 0.000
                d = p >= 0.05 || noisy && !(direct && new.targets.contains(k))
                    ? String(format: "~ (p=%.3f n=10)", p)
                    : String(format: "%+.2f%% (p=%.3f n=10)", rel * 100, p)
            }
            lines.append(pad(names[k], nameW) + pad(va, 16, right: true) + "   " + pad(vb, 16, right: true) + "  " + pad(d, 26, right: true))
        }
        if a.contains(0) || b.contains(0) {
            lines.append(pad("geomean", nameW) + pad("²", 16, right: true) + "   " + pad("?", 16, right: true) + "  " + pad("² ³", 26, right: true))
            used.formUnion(["²", "³"])
        } else {
            let ga = exp(a.map(log).reduce(0, +) / Double(a.count)), gb = exp(b.map(log).reduce(0, +) / Double(b.count))
            lines.append(pad("geomean", nameW) + pad(formatSI(ga, unit: unit), 16, right: true) + "   "
                         + pad(formatSI(gb, unit: unit), 16, right: true) + "  "
                         + pad(String(format: "%+.2f%%", (gb / ga - 1) * 100), 26, right: true))
        }
        let notes = [("¹", "all samples are equal"), ("²", "summaries must be >0 to compute geomean"), ("³", "ratios must be >0 to compute geomean")]
        for (m, t) in notes where used.contains(m) { lines.append("\(m) \(t)") }
        let w1 = 19, w2 = 47
        out += (ui > 0 ? "\n" : "") + pad("", nameW) + "│" + pad(" " + base.label, w1) + "│" + pad(" " + new.label, w2) + "│\n"
        out += pad("", nameW) + "│" + pad(" " + unit, w1) + "│" + pad(" " + unit + "   vs base", w2) + "│\n"
        out += lines.joined(separator: "\n") + "\n"
    }
    return out
}

// MARK: - Sample data

let sampleTrajectory = trajectory([
    ("claude-1", "baseline: benchstat -count=10", 0.0, 1.0),
    ("claude-1", "strings.Builder with Grow in Concat", -0.18, 0.001),
    ("codex-1", "sync.Pool for encode buffers", 0.04, 0.41),
    ("claude-2", "sort.Ints instead of sort.Slice", -0.11, 0.002),
    ("codex-2", "unroll byte loop ×4", -0.02, 0.31),
    ("claude-1", "copy() for the byte loop", -0.21, 0.000),
    ("codex-1", "reuse json.Encoder", 0.09, 0.012),
    ("claude-2", "intern map keys", -0.01, 0.64),
    ("codex-2", "pre-size result slices", -0.06, 0.008),
    ("claude-1", "avoid interface boxing in hot path", -0.03, 0.12),
    ("codex-1", "SIMD memchr via bytes.IndexByte", -0.09, 0.004),
    ("claude-2", "pdqsort for small n", 0.02, 0.55),
    ("codex-2", "inline small helpers", -0.01, 0.48),
    ("claude-1", "hand-rolled JSON writer", -0.12, 0.001),
    ("codex-1", "bigger GOGC during bench", -0.04, 0.09),
    ("claude-2", "radix sort for ints", 0.14, 0.003),
    ("codex-2", "batch allocations in arena", -0.05, 0.019),
    ("claude-1", "bounds-check elimination hints", -0.02, 0.22),
    ("codex-1", "strconv.AppendInt over Sprint", -0.07, 0.006),
    ("claude-2", "swiss-table map tuning", -0.01, 0.71),
    ("codex-2", "prefetch next cache line", 0.03, 0.38),
    ("claude-1", "escape-analysis fix in Encode", -0.04, 0.03),
    ("codex-1", "unsafe string↔bytes", -0.02, 0.17),
    ("claude-2", "binary search on sorted keys", 0.06, 0.04),
    ("codex-2", "PGO profile from bench", -0.05, 0.011),
    ("claude-1", "merge two passes into one", -0.01, 0.44),
    ("codex-1", "smaller struct layout", -0.02, 0.06),
    ("claude-2", "cache-aligned buckets", -0.03, 0.027),
    ("codex-2", "lock-free counters", 0.01, 0.81),
    ("claude-1", "specialize generic sort", -0.02, 0.041),
    ("codex-1", "vectorized copy for 4K", 0.00, 0.93),
    ("claude-2", "drop reflection in Marshal", -0.03, 0.015),
])

private let agentColors: [String: Color] = [
    "claude-1": .orange, "claude-2": .pink, "codex-1": .blue, "codex-2": .teal,
]

// MARK: - Views

struct TrajectoryView: View {
    let runs: [Experiment]
    @State private var selection: [Int]
    @State private var hovered: Int?
    @State private var showDiscarded = true

    init(runs: [Experiment], selection: [Int] = []) {
        self.runs = runs
        _selection = State(initialValue: selection)
    }

    private var kept: [Experiment] { runs.filter(\.kept) }
    private func run(_ id: Int?) -> Experiment? { id.flatMap { i in runs.first { $0.id == i } } }

    /// The pair the detail pane compares: one selection is compared with
    /// its parent; two are compared oldest first.
    private var pair: (Experiment, Experiment)? {
        let s = selection.sorted()
        switch s.count {
        case 1:
            guard let e = run(s[0]) else { return nil }
            return (run(e.id == 1 ? 1 : e.parent) ?? e, e)
        case 2:
            guard let a = run(s[0]), let b = run(s[1]) else { return nil }
            return (a, b)
        default:
            return nil
        }
    }

    private func toggle(_ id: Int) {
        if let i = selection.firstIndex(of: id) {
            selection.remove(at: i)
        } else {
            selection.append(id)
            if selection.count > 2 { selection.removeFirst() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack(alignment: .top, spacing: 14) {
                chart
                    .padding(14)
                    .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 14) {
                    leaderboard
                    keptLog
                }
                .frame(width: 300)
            }
            .frame(height: 360)
            detail
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background)
    }

    private var header: some View {
        let final = runs.last?.best ?? 1
        return HStack(alignment: .firstTextBaseline, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Optimization trajectory").font(.title2.weight(.bold))
                Text("geomean sec/op vs. original baseline · click a dot for its benchstat, click another to diff · sample data")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            stat(String(format: "%.2f×", 1 / final), "faster", .green)
            stat(String(format: "%+.1f%%", (final - 1) * 100), "geomean", .green)
            stat("\(kept.count)/\(runs.count - 1)", "kept", .primary)
            Toggle("Discarded", isOn: $showDiscarded).controlSize(.small)
        }
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func dotColor(_ r: Experiment) -> Color {
        if r.kept || r.id == 1 { return agentColors[r.agent] ?? .gray }
        return r.outcome == "regressed" ? .red.opacity(0.75) : .secondary.opacity(0.5)
    }

    private var chart: some View {
        Chart {
            ForEach(runs) { r in
                LineMark(x: .value("Experiment", r.id), y: .value("Best", r.best), series: .value("s", "best"))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(.green)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                AreaMark(x: .value("Experiment", r.id), yStart: .value("Best", r.best), yEnd: .value("Base", 1.0))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(.green.opacity(0.08))
            }
            ForEach(runs.filter { showDiscarded || $0.kept || selection.contains($0.id) }) { r in
                PointMark(x: .value("Experiment", r.id), y: .value("Measured", r.measured))
                    .symbol(r.outcome == "regressed" ? .cross : .circle)
                    .symbolSize(r.kept ? 90 : 45)
                    .foregroundStyle(dotColor(r))
                    .annotation(position: .topTrailing, spacing: 2) {
                        if r.kept && selection.isEmpty {
                            Text(r.idea)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(-28), anchor: .bottomLeading)
                                .fixedSize()
                        }
                    }
            }
            ForEach(Array(selection.sorted().enumerated()), id: \.element) { i, id in
                if let r = run(id) {
                    PointMark(x: .value("Experiment", r.id), y: .value("Measured", r.measured))
                        .symbol {
                            Circle().strokeBorder(Color.primary, lineWidth: 2).frame(width: 20, height: 20)
                        }
                        .annotation(position: .bottom, spacing: 4) {
                            Text(selection.count == 2 ? (i == 0 ? "A" : "B") : r.label)
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Color.primary.opacity(0.15), in: Capsule())
                        }
                }
            }
            RuleMark(y: .value("Baseline", 1.0))
                .foregroundStyle(.secondary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            if let c = run(hovered) {
                RuleMark(x: .value("Experiment", c.id))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(c.label) · \(c.agent)").font(.caption.weight(.semibold))
                            Text(c.idea).font(.caption)
                            Text(String(format: "%+.2f%% (p=%.3f) · %@", c.delta * 100, c.p, c.outcome))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(c.kept ? .green : c.outcome == "regressed" ? .red : .secondary)
                        }
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false), type: .log)
        .chartXScale(domain: 0...(runs.count + 1))
        .chartYAxis {
            AxisMarks(position: .leading, values: [1.0, 0.8, 0.6, 0.5, 0.4, 0.3]) { v in
                AxisGridLine()
                AxisValueLabel { if let d = v.as(Double.self) { Text(String(format: "%.1f×", d)) } }
            }
        }
        .chartXAxisLabel("experiment")
        .chartYAxisLabel("geomean time (log)")
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p): hovered = nearest(p, proxy, geo)
                        case .ended: hovered = nil
                        }
                    }
                    .onTapGesture { p in
                        if let id = nearest(p, proxy, geo) { toggle(id) }
                    }
            }
        }
    }

    private func nearest(_ p: CGPoint, _ proxy: ChartProxy, _ geo: GeometryProxy) -> Int? {
        guard let frame = proxy.plotFrame else { return nil }
        let origin = geo[frame].origin
        guard let x: Double = proxy.value(atX: p.x - origin.x) else { return nil }
        let id = Int(x.rounded())
        return (1...runs.count).contains(id) ? id : nil
    }

    private var leaderboard: some View {
        let agents = Dictionary(grouping: runs.dropFirst(), by: \.agent)
            .map { a, rs -> (String, Int, Int, Double) in
                let k = rs.filter(\.kept)
                return (a, k.count, rs.count, k.reduce(0.0) { $0 - log2(1 + $1.delta) })
            }
            .sorted { $0.3 > $1.3 }
        let top = agents.map(\.3).max() ?? 1
        return VStack(alignment: .leading, spacing: 7) {
            Text("Agents").font(.headline)
            ForEach(agents, id: \.0) { a, k, n, gain in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Circle().fill(agentColors[a] ?? .gray).frame(width: 8, height: 8)
                        Text(a).font(.callout.weight(.medium))
                        Spacer()
                        Text(String(format: "%.2f× · %d/%d kept", pow(2, gain), k, n))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    GeometryReader { g in
                        Capsule().fill(agentColors[a] ?? .gray)
                            .frame(width: max(3, g.size.width * gain / top))
                    }
                    .frame(height: 5)
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
    }

    private var keptLog: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Kept changes").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(kept.reversed()) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(r.label).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary).frame(width: 24, alignment: .trailing)
                            Circle().fill(agentColors[r.agent] ?? .gray).frame(width: 6, height: 6)
                            Text(r.idea).font(.caption).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(String(format: "%+.0f%%", r.delta * 100))
                                .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.green)
                        }
                        .padding(.vertical, 2)
                        .background(selection.contains(r.id) ? Color.primary.opacity(0.12)
                                    : hovered == r.id ? Color.primary.opacity(0.05) : .clear)
                        .contentShape(Rectangle())
                        .onHover { hovered = $0 ? r.id : nil }
                        .onTapGesture { toggle(r.id) }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var detail: some View {
        if let (a, b) = pair {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: selection.count == 2 ? "arrow.left.arrow.right" : "magnifyingglass")
                        .foregroundStyle(.secondary)
                    if selection.count == 2 {
                        Text("Diff").font(.headline)
                        pill(a, "A")
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                        pill(b, "B")
                        Text("\(b.id - a.id) experiments apart").font(.caption).foregroundStyle(.secondary)
                    } else {
                        pill(b, nil)
                        Text(b.id == 1 ? "baseline" : "\(b.outcome), measured against best \(a.label)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if selection.count == 1, b.id != 1 {
                        Button("Compare with best before") { selection = [a.id, b.id] }
                    }
                    Button("Clear") { selection = [] }
                }
                .controlSize(.small)
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider()
                BenchstatView(text: benchstatText(base: a, new: b))
                    .id("\(a.id)-\(b.id)")
            }
            .frame(minHeight: 420, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
        } else {
            HStack(spacing: 8) {
                Image(systemName: "cursorarrow.click").foregroundStyle(.secondary)
                Text("Click a dot to open its benchstat comparison. Click a second dot to diff two experiments.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 80)
            .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func pill(_ e: Experiment, _ tag: String?) -> some View {
        HStack(spacing: 5) {
            if let tag { Text(tag).font(.caption2.weight(.bold)).foregroundStyle(.secondary) }
            Circle().fill(agentColors[e.agent] ?? .gray).frame(width: 7, height: 7)
            Text("\(e.label) \(e.idea)").font(.callout.weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.quaternary.opacity(0.6), in: Capsule())
    }
}

#Preview("Trajectory") { TrajectoryView(runs: sampleTrajectory).frame(minWidth: 1180, minHeight: 560) }

#Preview("Inspect #6") { TrajectoryView(runs: sampleTrajectory, selection: [6]).frame(minWidth: 1180, minHeight: 1100) }

#Preview("Diff #2 → #32") { TrajectoryView(runs: sampleTrajectory, selection: [2, 32]).frame(minWidth: 1180, minHeight: 1100) }
