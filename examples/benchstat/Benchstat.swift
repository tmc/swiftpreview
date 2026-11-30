// A SwiftUI rendering of golang.org/x/perf/cmd/benchstat text output.
//
// BenchstatView parses benchstat's text table format and shows each unit
// as a card: per-row values with confidence intervals, an interval overlap
// plot, and a delta bar on a shared log-ratio axis. Every number shown is
// the one benchstat printed; nothing is recomputed. Rows benchstat marks
// "~" get no delta bar.

import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

// MARK: - Model

struct BenchReport {
    var config: [(key: String, value: String)] = []
    var tables: [BenchTable] = []
    var raw = ""
}

struct BenchTable: Identifiable {
    let id = UUID()
    var columns: [String] = []      // first column is the baseline
    var unit = ""
    var rows: [BenchRow] = []
    var geomean: BenchRow?
    var footnotes: [(mark: String, text: String)] = []
    var procs: String?              // common -N GOMAXPROCS suffix, stripped from names

    var higherIsBetter: Bool { unit.hasSuffix("/s") }
}

struct BenchRow: Identifiable {
    let id = UUID()
    var name: String
    var cells: [BenchCell]
    var raw: String
}

struct BenchCell {
    var value: String?        // as printed, e.g. "16.264µ"
    var ci: String?           // e.g. "41%"
    var delta: String?        // "~", "-74.55%", "?"
    var p: String?
    var n: String?
    var notes: String = ""    // footnote marks, e.g. "¹"

    var number: Double? { value.flatMap(parseSI) }
    var ciFraction: Double? {
        ci.flatMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "%"))) }.map { $0 / 100 }
    }
    var deltaFraction: Double? {
        guard let d = delta, d.hasSuffix("%") else { return nil }
        return Double(d.dropLast()).map { $0 / 100 }
    }
}

// MARK: - Parsing

private let superscripts = Set("¹²³⁴⁵⁶⁷⁸⁹⁰")

private func isFootnote(_ s: String) -> Bool { !s.isEmpty && s.allSatisfy(superscripts.contains) }

private func isDelta(_ s: String) -> Bool {
    s == "~" || s == "?" || ((s.hasPrefix("+") || s.hasPrefix("-")) && s.hasSuffix("%"))
}

func parseSI(_ s: String) -> Double? {
    let suffixes: [(String, Double)] = [
        ("Ki", 1024), ("Mi", 0x1p20), ("Gi", 0x1p30), ("Ti", 0x1p40),
        ("n", 1e-9), ("µ", 1e-6), ("m", 1e-3), ("k", 1e3), ("M", 1e6), ("G", 1e9), ("T", 1e12),
    ]
    for (suf, mul) in suffixes where s.hasSuffix(suf) {
        return Double(s.dropLast(suf.count)).map { $0 * mul }
    }
    return Double(s)
}

func parseBenchstat(_ text: String) -> BenchReport {
    var report = BenchReport(raw: text)
    var seen = Set<String>()
    let lines = text.components(separatedBy: "\n")
    var i = 0
    while i < lines.count {
        let line = lines[i]
        if line.contains("│"), i + 1 < lines.count, lines[i + 1].contains("│") {
            var t = BenchTable()
            t.columns = line.split(separator: "│").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            t.unit = lines[i + 1].split(separator: "│").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }?.split(separator: " ").first.map(String.init) ?? ""
            i += 2
            while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                let l = lines[i]
                if let first = l.first, superscripts.contains(first) {
                    let parts = l.split(separator: " ", maxSplits: 1)
                    t.footnotes.append((String(parts[0]), parts.count > 1 ? String(parts[1]) : ""))
                } else {
                    let row = parseRow(l, columns: t.columns.count)
                    if row.name == "geomean" { t.geomean = row } else { t.rows.append(row) }
                }
                i += 1
            }
            stripProcs(&t)
            report.tables.append(t)
            continue
        }
        if let r = line.range(of: ": "), !line.hasPrefix(" ") {
            let k = String(line[..<r.lowerBound]), v = String(line[r.upperBound...])
            if !seen.contains(k) { seen.insert(k); report.config.append((k, v)) }
        }
        i += 1
    }
    return report
}

private func parseRow(_ line: String, columns: Int) -> BenchRow {
    let toks = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
    var cells: [BenchCell] = []
    var i = 1
    for c in 0..<columns {
        var cell = BenchCell()
        while i < toks.count, isFootnote(toks[i]) { cell.notes += toks[i]; i += 1 }
        // A cell that opens with a footnote mark has no value (geomean "²").
        if cell.notes.isEmpty, i < toks.count, !isDelta(toks[i]) || toks[i] == "?" { cell.value = toks[i]; i += 1 }
        if i + 1 < toks.count, toks[i] == "±" { cell.ci = toks[i + 1]; i += 2 }
        if c > 0 {
            if i < toks.count, isDelta(toks[i]) { cell.delta = toks[i]; i += 1 }
            if i < toks.count, toks[i].hasPrefix("(p=") {
                cell.p = String(toks[i].dropFirst(3)); i += 1
                if i < toks.count, toks[i].hasPrefix("n=") {
                    cell.n = String(toks[i].dropFirst(2).filter { $0 != ")" }); i += 1
                }
            }
        }
        while i < toks.count, isFootnote(toks[i]) { cell.notes += toks[i]; i += 1 }
        cells.append(cell)
    }
    return BenchRow(name: toks.first ?? "", cells: cells, raw: line)
}

private func stripProcs(_ t: inout BenchTable) {
    func suffix(_ name: String) -> String? {
        guard let dash = name.lastIndex(of: "-") else { return nil }
        let s = name[name.index(after: dash)...]
        return !s.isEmpty && s.allSatisfy(\.isNumber) ? String(s) : nil
    }
    let all = t.rows.map { suffix($0.name) }
    guard let first = all.first ?? nil, all.allSatisfy({ $0 == first }) else { return }
    t.procs = first
    for k in t.rows.indices { t.rows[k].name.removeLast(first.count + 1) }
}

// MARK: - Presentation helpers

private func displayValue(_ v: String, unit: String) -> String {
    if v == "?" { return v }
    let (num, prefix) = splitPrefix(v)
    switch unit {
    case "sec/op": return "\(num) \(prefix)s"
    case "B/op": return "\(num) \(prefix)B"
    case "B/s": return "\(num) \(prefix)B/s"
    case "allocs/op": return num + prefix
    default: return "\(num)\(prefix) \(unit)"
    }
}

private func splitPrefix(_ v: String) -> (String, String) {
    for p in ["Ki", "Mi", "Gi", "Ti", "n", "µ", "m", "k", "M", "G", "T"] where v.hasSuffix(p) {
        return (String(v.dropLast(p.count)), p)
    }
    return (v, "")
}

private func metricTitle(_ unit: String) -> String {
    switch unit {
    case "sec/op": "Time per op"
    case "B/op": "Memory per op"
    case "allocs/op": "Allocations per op"
    case "B/s": "Throughput"
    default: unit
    }
}

private func metricIcon(_ unit: String) -> String {
    switch unit {
    case "sec/op": "stopwatch"
    case "B/op": "memorychip"
    case "allocs/op": "square.stack.3d.up"
    case "B/s": "gauge.with.dots.needle.67percent"
    default: "ruler"
    }
}

enum Verdict { case better, worse, same, unknown }

private func verdict(_ cell: BenchCell, higherIsBetter: Bool) -> Verdict {
    guard let d = cell.delta else { return .unknown }
    if d == "~" { return .same }
    guard let f = cell.deltaFraction else { return .unknown }
    if f == 0 { return .same }
    return (f > 0) == higherIsBetter ? .better : .worse
}

private extension Verdict {
    var color: Color {
        switch self {
        case .better: .green
        case .worse: .red
        case .same, .unknown: .secondary
        }
    }
}

/// log2 of the new/old ratio implied by a benchstat delta; nil for -100%.
private func log2Ratio(_ f: Double) -> Double? { f <= -1 ? nil : log2(1 + f) }

private let seriesColors: [Color] = [.gray, .blue, .orange, .purple, .teal, .pink]

// MARK: - Views

struct BenchstatView: View {
    let report: BenchReport
    var units: Set<String>? = nil
    @State var showRaw = false
    @State private var significantOnly = false
    @State private var sortByDelta = false

    init(text: String, units: Set<String>? = nil, showRaw: Bool = false) {
        report = parseBenchstat(text)
        self.units = units
        _showRaw = State(initialValue: showRaw)
    }

    private var tables: [BenchTable] {
        report.tables.filter { units?.contains($0.unit) ?? true }
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                toolbar
                Divider()
                if showRaw {
                    RawView(text: report.raw)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            ReportHeader(report: report, tables: tables)
                            ForEach(tables) { t in
                                TableCard(table: shaped(t), compact: geo.size.width < 860,
                                          hiddenRows: t.rows.count - shaped(t).rows.count)
                            }
                        }
                        .padding(20)
                    }
                }
            }
        }
        .background(.background)
    }

    private func shaped(_ t: BenchTable) -> BenchTable {
        var t = t
        if significantOnly {
            t.rows = t.rows.filter { r in r.cells.dropFirst().contains { $0.delta != nil && $0.delta != "~" } }
        }
        if sortByDelta {
            t.rows.sort { a, b in
                let da = a.cells.dropFirst().compactMap(\.deltaFraction).map(abs).max() ?? -1
                let db = b.cells.dropFirst().compactMap(\.deltaFraction).map(abs).max() ?? -1
                return da > db
            }
        }
        return t
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Picker("", selection: $showRaw) {
                Label("Visual", systemImage: "chart.bar.xaxis").tag(false)
                Label("Text", systemImage: "text.alignleft").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
            if !showRaw {
                Toggle("Significant only", isOn: $significantOnly)
                Picker("Order", selection: $sortByDelta) {
                    Text("As printed").tag(false)
                    Text("Largest change").tag(true)
                }
                .fixedSize()
            }
            Spacer()
            Button {
                #if canImport(AppKit)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report.raw, forType: .string)
                #endif
            } label: {
                Label("Copy text", systemImage: "doc.on.doc")
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}

private struct ReportHeader: View {
    let report: BenchReport
    let tables: [BenchTable]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("benchstat").font(.title2.weight(.bold))
                if let cols = report.tables.first?.columns {
                    HStack(spacing: 6) {
                        ForEach(Array(cols.enumerated()), id: \.offset) { i, c in
                            if i > 0 { Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary) }
                            Text(c)
                                .font(.callout.monospaced())
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(seriesColors[i % seriesColors.count].opacity(0.16), in: Capsule())
                                .help(i == 0 ? "baseline" : "compared against \(cols[0])")
                        }
                    }
                }
                Spacer()
            }
            HStack(spacing: 8) {
                ForEach(report.config, id: \.key) { kv in
                    HStack(spacing: 4) {
                        Text(kv.key).foregroundStyle(.secondary)
                        Text(kv.value).fontWeight(.medium)
                    }
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary.opacity(0.6), in: Capsule())
                }
                if let procs = report.tables.compactMap(\.procs).first {
                    HStack(spacing: 4) {
                        Text("GOMAXPROCS").foregroundStyle(.secondary)
                        Text(procs).fontWeight(.medium)
                    }
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary.opacity(0.6), in: Capsule())
                }
            }
            if (report.tables.first?.columns.count ?? 0) > 1 {
                HStack(spacing: 12) {
                    ForEach(tables) { SummaryTile(table: $0) }
                }
            }
        }
    }
}

private struct SummaryTile: View {
    let table: BenchTable

    var body: some View {
        let cmp = table.rows.compactMap { $0.cells.count > 1 ? verdict($0.cells[1], higherIsBetter: table.higherIsBetter) : nil }
        let better = cmp.filter { $0 == .better }.count
        let worse = cmp.filter { $0 == .worse }.count
        let same = cmp.filter { $0 == .same }.count
        let g = table.geomean?.cells.dropFirst().first
        VStack(alignment: .leading, spacing: 6) {
            Label(metricTitle(table.unit), systemImage: metricIcon(table.unit))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let g, let d = g.delta, d != "?" {
                    Text(d)
                        .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(verdict(g, higherIsBetter: table.higherIsBetter).color)
                    Text("geomean").font(.caption2).foregroundStyle(.secondary)
                } else if table.rows.count == 1, let c = table.rows.first?.cells.dropFirst().first, let d = c.delta {
                    Text(d)
                        .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(verdict(c, higherIsBetter: table.higherIsBetter).color)
                    Text(table.rows[0].name).font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("n/a")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .foregroundStyle(.tertiary)
                    Text("geomean" + String(Set((g?.notes ?? "") + (table.geomean?.cells.first?.notes ?? "")).sorted()))
                        .font(.caption2).foregroundStyle(.secondary)
                        .help(table.footnotes.map { "\($0.mark) \($0.text)" }.joined(separator: "\n"))
                }
            }
            CountBar(better: better, worse: worse, same: same)
            Text("\(better) better · \(worse) worse · \(same) ~")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct CountBar: View {
    let better, worse, same: Int
    var body: some View {
        GeometryReader { geo in
            let total = max(1, better + worse + same)
            HStack(spacing: 2) {
                ForEach([(better, Color.green), (same, Color.secondary.opacity(0.5)), (worse, Color.red)], id: \.0.self.description) { n, c in
                    if n > 0 {
                        c.frame(width: max(4, (geo.size.width - 4) * CGFloat(n) / CGFloat(total)))
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
    }
}

private struct TableCard: View {
    let table: BenchTable
    let compact: Bool
    let hiddenRows: Int

    private var comparing: Bool { table.columns.count > 1 }

    /// Half-width of the shared delta axis, in log2 units (1 = 2×).
    private var axisLog2: Double {
        let m = table.rows.flatMap { $0.cells.dropFirst() }
            .filter { $0.delta != "~" }
            .compactMap { $0.deltaFraction.flatMap(log2Ratio).map(abs) }
            .max() ?? 1
        return min(4, max(1, m.rounded(.up)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(metricTitle(table.unit), systemImage: metricIcon(table.unit))
                    .font(.headline)
                Text(table.unit).font(.callout.monospaced()).foregroundStyle(.secondary)
                Text(table.higherIsBetter ? "higher is better" : "lower is better")
                    .font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                if hiddenRows > 0 {
                    Text("\(hiddenRows) unchanged hidden").font(.caption).foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                GridRow {
                    Text("Benchmark")
                    ForEach(Array(table.columns.enumerated()), id: \.offset) { i, c in
                        HStack(spacing: 4) {
                            Circle().fill(seriesColors[i % seriesColors.count]).frame(width: 7, height: 7)
                            Text(c).lineLimit(1)
                        }
                        .gridColumnAlignment(.trailing)
                    }
                    if !compact { Text("Median ± CI").gridColumnAlignment(.center) }
                    if comparing {
                        DeltaAxis(log2Max: axisLog2).frame(width: 190, height: 14)
                        Text("vs base").gridColumnAlignment(.trailing)
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.bottom, 6)
                Divider()
                ForEach(Array(table.rows.enumerated()), id: \.element.id) { k, row in
                    let prevBase = k > 0 ? baseName(table.rows[k - 1].name) : nil
                    BenchRowView(row: row, table: table, compact: compact, axisLog2: axisLog2,
                                 repeatBase: prevBase == baseName(row.name))
                    if k < table.rows.count - 1 { Divider().opacity(0.5) }
                }
                if let g = table.geomean {
                    Divider()
                    GeomeanRow(row: g, table: table, compact: compact)
                }
            }
            if !table.footnotes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(table.footnotes, id: \.mark) { f in
                        Text("\(f.mark) \(f.text)")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary, lineWidth: 1))
    }
}

private func baseName(_ name: String) -> String {
    name.split(separator: "/", maxSplits: 1).first.map(String.init) ?? name
}

private struct BenchName: View {
    let name: String
    let repeatBase: Bool
    var body: some View {
        let parts = name.split(separator: "/").map(String.init)
        HStack(spacing: 5) {
            Text(parts.first ?? name)
                .fontWeight(.semibold)
                .foregroundStyle(repeatBase ? .tertiary : .primary)
            ForEach(parts.dropFirst(), id: \.self) { p in
                Text(p)
                    .font(.caption.monospaced())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary.opacity(0.7), in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .lineLimit(1)
    }
}

private struct ValueText: View {
    let cell: BenchCell
    let unit: String
    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            HStack(spacing: 1) {
                Text(cell.value.map { displayValue($0, unit: unit) } ?? "—")
                    .font(.callout.monospacedDigit())
                if !cell.notes.isEmpty && cell.delta == nil { Text(cell.notes).font(.caption2).foregroundStyle(.secondary) }
            }
            if let ci = cell.ci {
                Text("± \(ci)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(ciColor(cell.ciFraction ?? 0))
            }
        }
    }
    private func ciColor(_ f: Double) -> Color {
        f >= 0.25 ? .orange : .secondary
    }
}

private struct BenchRowView: View {
    let row: BenchRow
    let table: BenchTable
    let compact: Bool
    let axisLog2: Double
    let repeatBase: Bool
    @State private var hover = false

    var body: some View {
        GridRow {
            BenchName(name: row.name, repeatBase: repeatBase)
            ForEach(Array(row.cells.enumerated()), id: \.offset) { _, c in
                ValueText(cell: c, unit: table.unit)
            }
            if !compact {
                IntervalPlot(cells: row.cells).frame(width: 170, height: CGFloat(10 * row.cells.count + 6))
            }
            if table.columns.count > 1 {
                VStack(spacing: 4) {
                    ForEach(Array(row.cells.dropFirst().enumerated()), id: \.offset) { i, c in
                        DeltaBar(cell: c, verdict: verdict(c, higherIsBetter: table.higherIsBetter),
                                 log2Max: axisLog2, color: seriesColors[(i + 1) % seriesColors.count])
                    }
                }
                .frame(width: 190)
                VStack(alignment: .trailing, spacing: 4) {
                    ForEach(Array(row.cells.dropFirst().enumerated()), id: \.offset) { _, c in
                        DeltaText(cell: c, verdict: verdict(c, higherIsBetter: table.higherIsBetter))
                    }
                }
            }
        }
        .padding(.vertical, 7)
        .background(hover ? Color.primary.opacity(0.05) : .clear)
        .onHover { hover = $0 }
        .help(row.raw.trimmingCharacters(in: .whitespaces))
    }
}

private struct GeomeanRow: View {
    let row: BenchRow
    let table: BenchTable
    let compact: Bool
    var body: some View {
        GridRow {
            Text("geomean").font(.callout.weight(.semibold).italic()).foregroundStyle(.secondary)
            ForEach(Array(row.cells.enumerated()), id: \.offset) { _, c in
                HStack(spacing: 1) {
                    Text(c.value.map { displayValue($0, unit: table.unit) } ?? "—").font(.callout.monospacedDigit())
                    if !c.notes.isEmpty { Text(c.notes).font(.caption2).foregroundStyle(.secondary) }
                }
                .foregroundStyle(c.value == nil ? .tertiary : .primary)
            }
            if !compact { Color.clear.frame(width: 1, height: 1) }
            if table.columns.count > 1 {
                Color.clear.frame(width: 1, height: 1)
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(Array(row.cells.dropFirst().enumerated()), id: \.offset) { _, c in
                        if let d = c.delta {
                            Text(d)
                                .font(.callout.weight(.bold).monospacedDigit())
                                .foregroundStyle(verdict(c, higherIsBetter: table.higherIsBetter).color)
                        } else {
                            Text("—").foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 7)
        .help(row.raw.trimmingCharacters(in: .whitespaces))
    }
}

private struct DeltaText: View {
    let cell: BenchCell
    let verdict: Verdict
    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            HStack(spacing: 2) {
                Text(cell.delta == "~" ? "~ no change" : cell.delta ?? "—")
                    .font(.callout.weight(cell.delta == "~" ? .regular : .bold).monospacedDigit())
                    .foregroundStyle(verdict.color)
                if !cell.notes.isEmpty { Text(cell.notes).font(.caption2).foregroundStyle(.secondary) }
            }
            if let p = cell.p {
                Text("p=\(p) n=\(cell.n ?? "?")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 96, alignment: .trailing)
    }
}

/// The shared delta axis: ratio ticks from ÷2^k to ×2^k around the baseline.
private struct DeltaAxis: View {
    let log2Max: Double
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let k = Int(log2Max)
            ForEach(-k...k, id: \.self) { e in
                let x = w / 2 + CGFloat(Double(e) / log2Max) * (w / 2 - 6)
                Text(e == 0 ? "1×" : e < 0 ? "÷\(1 << -e)" : "×\(1 << e)")
                    .font(.system(size: 9).monospacedDigit())
                    .fixedSize()
                    .position(x: x, y: geo.size.height / 2)
            }
        }
    }
}

private struct DeltaBar: View {
    let cell: BenchCell
    let verdict: Verdict
    let log2Max: Double
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let mid = size.width / 2, half = size.width / 2 - 6
            let k = Int(log2Max)
            for e in -k...k {
                let x = mid + CGFloat(Double(e) / log2Max) * half
                var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(p, with: .color(.secondary.opacity(e == 0 ? 0.6 : 0.15)),
                           style: StrokeStyle(lineWidth: 1, dash: e == 0 ? [] : [2, 3]))
            }
            guard cell.delta != "~", let f = cell.deltaFraction else {
                if cell.delta == "~" {
                    let r = CGRect(x: mid - 3, y: size.height / 2 - 3, width: 6, height: 6)
                    ctx.stroke(Path(ellipseIn: r), with: .color(.secondary), lineWidth: 1)
                }
                return
            }
            let l = log2Ratio(f)
            let clipped = l == nil || abs(l!) > log2Max
            let t = l.map { max(-1, min(1, $0 / log2Max)) } ?? -1
            let x = mid + CGFloat(t) * half
            let rect = CGRect(x: min(mid, x), y: size.height / 2 - 5, width: max(2, abs(x - mid)), height: 10)
            ctx.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(verdict.color.opacity(0.85)))
            if clipped {
                // Off-axis (or a drop to zero): mark the bar end with a chevron.
                var p = Path()
                let dir: CGFloat = t < 0 ? -1 : 1
                p.move(to: CGPoint(x: x - dir * 4, y: size.height / 2 - 7))
                p.addLine(to: CGPoint(x: x + dir * 2, y: size.height / 2))
                p.addLine(to: CGPoint(x: x - dir * 4, y: size.height / 2 + 7))
                ctx.stroke(p, with: .color(verdict.color), lineWidth: 2)
            }
        }
        .frame(height: 20)
        .accessibilityLabel("change \(cell.delta ?? "none")")
    }
}

/// Per-row overlap plot: each input's median as a dot and its confidence
/// interval as a bar, on a linear scale fitted to the row.
private struct IntervalPlot: View {
    let cells: [BenchCell]
    var body: some View {
        Canvas { ctx, size in
            let iv: [(lo: Double, mid: Double, hi: Double)?] = cells.map { c in
                guard let v = c.number else { return nil }
                let ci = c.ciFraction ?? 0
                return (v * (1 - ci), v, v * (1 + ci))
            }
            let vals = iv.compactMap { $0 }
            guard let lo0 = vals.map(\.lo).min(), let hi0 = vals.map(\.hi).max() else { return }
            var lo = max(0, lo0), hi = hi0
            if hi - lo < 1e-12 { lo -= 1; hi += 1 }
            let pad = (hi - lo) * 0.06
            lo -= pad; hi += pad
            func x(_ v: Double) -> CGFloat { CGFloat((v - lo) / (hi - lo)) * size.width }
            for (i, v) in iv.enumerated() {
                guard let v else { continue }
                let y = 5 + CGFloat(i) * 10
                let c = seriesColors[i % seriesColors.count]
                let bar = CGRect(x: x(v.lo), y: y - 1.5, width: max(1, x(v.hi) - x(v.lo)), height: 3)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: .color(c.opacity(0.45)))
                ctx.fill(Path(ellipseIn: CGRect(x: x(v.mid) - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(c))
            }
        }
    }
}

private struct RawView: View {
    let text: String
    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize()
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Sample

// Real output: go test -bench=. -count=8 on an Apple M4 Max, then
// benchstat old.txt new.txt (golang.org/x/perf/cmd/benchstat).
let sampleBenchstat = #"""
goos: darwin
goarch: arm64
pkg: benchdemo
cpu: Apple M4 Max
                 │    old.txt    │               new.txt                │
                 │    sec/op     │    sec/op     vs base                │
Concat/n=16-16      513.7n ± 62%   415.8n ± 57%         ~ (p=0.195 n=8)
Concat/n=256-16    16.264µ ± 41%   4.139µ ± 28%   -74.55% (p=0.000 n=8)
Concat/n=4096-16   167.81µ ± 56%   83.12µ ± 46%   -50.47% (p=0.015 n=8)
JSONEncode-16       2.446µ ± 37%   5.592µ ± 63%  +128.64% (p=0.005 n=8)
Sort/n=100-16       26.83µ ± 52%   10.49µ ± 42%   -60.92% (p=0.000 n=8)
Sort/n=10000-16     8.763m ± 26%   4.586m ± 45%   -47.67% (p=0.000 n=8)
MapLookup-16        105.5n ± 75%   155.7n ± 50%         ~ (p=0.279 n=8)
Copy-16            290.09µ ± 39%   16.19µ ± 42%   -94.42% (p=0.000 n=8)
geomean             19.91µ         9.961µ         -49.96%

                 │     old.txt      │                 new.txt                  │
                 │       B/op       │     B/op      vs base                    │
Concat/n=16-16        64.00 ±  0%       16.00 ± 0%   -75.00% (p=0.000 n=8)
Concat/n=256-16       704.0 ±  0%       256.0 ± 0%   -63.64% (p=0.000 n=8)
Concat/n=4096-16   11.938Ki ±  0%     4.000Ki ± 0%   -66.49% (p=0.000 n=8)
JSONEncode-16         192.0 ±  0%       128.0 ± 0%   -33.33% (p=0.000 n=8)
Sort/n=100-16         56.00 ±  0%        0.00 ± 0%  -100.00% (p=0.000 n=8)
Sort/n=10000-16     1.904Ki ± 15%     1.600Ki ± 0%   -16.00% (p=0.002 n=8)
MapLookup-16          0.000 ±  0%       0.000 ± 0%         ~ (p=1.000 n=8) ¹
geomean                           ²                 ?                      ² ³
¹ all samples are equal
² summaries must be >0 to compute geomean
³ ratios must be >0 to compute geomean

                 │   old.txt    │                new.txt                 │
                 │  allocs/op   │ allocs/op   vs base                    │
Concat/n=16-16     1.000 ± 0%     1.000 ± 0%         ~ (p=1.000 n=8) ¹
Concat/n=256-16    4.000 ± 0%     1.000 ± 0%   -75.00% (p=0.000 n=8)
Concat/n=4096-16   8.000 ± 0%     1.000 ± 0%   -87.50% (p=0.000 n=8)
JSONEncode-16      3.000 ± 0%     2.000 ± 0%   -33.33% (p=0.000 n=8)
Sort/n=100-16      2.000 ± 0%     0.000 ± 0%  -100.00% (p=0.000 n=8)
Sort/n=10000-16    2.000 ± 0%     0.000 ± 0%  -100.00% (p=0.000 n=8)
MapLookup-16       0.000 ± 0%     0.000 ± 0%         ~ (p=1.000 n=8) ¹
geomean                       ²               ?                      ² ³
¹ all samples are equal
² summaries must be >0 to compute geomean
³ ratios must be >0 to compute geomean

        │    old.txt    │                 new.txt                 │
        │      B/s      │      B/s        vs base                 │
Copy-16   217.3Mi ± 39%   3934.8Mi ± 53%  +1711.07% (p=0.000 n=8)
"""#

#Preview("Benchstat") { BenchstatView(text: sampleBenchstat).frame(minWidth: 1000, minHeight: 760) }

#Preview("Time") { BenchstatView(text: sampleBenchstat, units: ["sec/op"]) }

#Preview("Memory") { BenchstatView(text: sampleBenchstat, units: ["B/op", "allocs/op"]) }

#Preview("Throughput") { BenchstatView(text: sampleBenchstat, units: ["B/s"]) }

#Preview("Text") { BenchstatView(text: sampleBenchstat, showRaw: true) }
