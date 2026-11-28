import Charts
import SwiftUI

// MARK: - Stock Scrubbing

private struct IntradayTick: Identifiable {
    let id: Int
    let minute: Double
    let price: Double
}

// intradayTicks returns a deterministic 5-minute series for one
// 9:30–4:00 trading session (79 ticks).
private func intradayTicks() -> [IntradayTick] {
    (0...78).map { i in
        let m = Double(i * 5)
        let trend = 0.0105 * m
        let wave = 0.85 * sin(m / 38) + 0.35 * sin(m / 11 + 1.3) + 0.12 * cos(m / 4.5)
        let price = 187.40 + trend + wave
        return IntradayTick(id: i, minute: m, price: (price * 100).rounded() / 100)
    }
}

private func clockLabel(minute: Double) -> String {
    let total = 9 * 60 + 30 + Int(minute)
    var hour = total / 60
    let min = total % 60
    let suffix = hour >= 12 ? "PM" : "AM"
    if hour > 12 { hour -= 12 }
    return String(format: "%d:%02d %@", hour, min, suffix)
}

private struct StockScrubbingChartCard: View {
    @Environment(\.colorScheme) private var colorScheme

    // selectedMinute is driven by .chartXSelection. It starts on a
    // mid-session tick so the static render shows the tooltip, and
    // falls back to that tick when hover or drag ends.
    @State private var selectedMinute: Double? = Self.defaultMinute

    private static let defaultMinute: Double = 215

    private let ticks = intradayTicks()
    private let prevClose: Double = 187.92

    private var activeTick: IntradayTick {
        let target = selectedMinute ?? Self.defaultMinute
        return ticks.min { abs($0.minute - target) < abs($1.minute - target) }!
    }

    private var lineColor: Color { Color(red: 0.19, green: 0.82, blue: 0.35) }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.09, green: 0.10, blue: 0.12)
            : Color(red: 0.98, green: 0.98, blue: 0.99)
    }

    private var tooltipBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.17, green: 0.18, blue: 0.21)
            : Color.white
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    private var axisLabels: [Double: String] {
        [0: "9:30", 90: "11:00", 180: "12:30", 270: "2:00", 360: "3:30"]
    }

    var body: some View {
        let tick = activeTick
        let change = tick.price - prevClose
        let changePct = change / prevClose * 100

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AAPL")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                    Text("Drag or hover to scrub · 1D")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(String(format: "$%.2f", tick.price))
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                    Text(String(format: "%@%.2f (%@%.2f%%)",
                                change >= 0 ? "+" : "−", abs(change),
                                change >= 0 ? "+" : "−", abs(changePct)))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(change >= 0 ? lineColor : .red)
                }
            }

            Chart {
                ForEach(ticks) { t in
                    AreaMark(
                        x: .value("Time", t.minute),
                        yStart: .value("Baseline", 185.5),
                        yEnd: .value("Price", t.price)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [lineColor.opacity(0.30), lineColor.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Time", t.minute),
                        y: .value("Price", t.price)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(lineColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                RuleMark(y: .value("Previous Close", prevClose))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))

                RuleMark(x: .value("Selected", tick.minute))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(
                        position: .top,
                        spacing: 4,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(clockLabel(minute: tick.minute))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(String(format: "$%.2f", tick.price))
                                .font(.callout.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(tooltipBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(borderColor, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                    }

                PointMark(
                    x: .value("Time", tick.minute),
                    y: .value("Price", tick.price)
                )
                .symbol {
                    ZStack {
                        Circle()
                            .fill(lineColor.opacity(0.28))
                            .frame(width: 16, height: 16)
                        Circle()
                            .fill(lineColor)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(cardBackground, lineWidth: 1.5))
                    }
                }
            }
            .chartXSelection(value: $selectedMinute)
            .chartXScale(domain: 0...390)
            .chartYScale(domain: 185.5...193.5)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [186.0, 188.0, 190.0, 192.0]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [2, 4]))
                        .foregroundStyle(Color.secondary.opacity(0.25))
                    AxisValueLabel {
                        if let price = value.as(Double.self) {
                            Text("$\(Int(price))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: [0.0, 90.0, 180.0, 270.0, 360.0]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6))
                        .foregroundStyle(Color.secondary.opacity(0.16))
                    AxisValueLabel {
                        if let m = value.as(Double.self) {
                            Text(axisLabels[m] ?? "")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
                .padding(8)
        )
    }
}

// MARK: - Timeframe Switcher

private enum Timeframe: String, CaseIterable, Identifiable {
    case day = "1D"
    case week = "1W"
    case month = "1M"
    case year = "1Y"

    var id: String { rawValue }

    var caption: String {
        switch self {
        case .day: return "Today"
        case .week: return "Past week"
        case .month: return "Past month"
        case .year: return "Past year"
        }
    }

    // series returns deterministic closing values for the timeframe
    // together with the x-axis tick positions and labels.
    var series: (points: [Double], ticks: [(Int, String)]) {
        switch self {
        case .day:
            let pts = (0...26).map { i -> Double in
                let x = Double(i)
                return 4362 + 0.9 * x + 7 * sin(x / 3.1) + 2.5 * cos(x * 1.7)
            }
            return (pts, [(0, "9:30"), (6, "11:00"), (12, "12:30"), (18, "2:00"), (24, "3:30")])
        case .week:
            let pts = (0...34).map { i -> Double in
                let x = Double(i)
                return 4120 + 4.6 * x + 48 * sin(x / 5.2) + 14 * sin(x / 1.7)
            }
            return (pts, [(0, "Mon"), (7, "Tue"), (14, "Wed"), (21, "Thu"), (28, "Fri")])
        case .month:
            let pts = (0...21).map { i -> Double in
                let x = Double(i)
                return 4380 - 8.5 * x + 55 * sin(x / 3.4) + 18 * cos(x / 1.3)
            }
            return (pts, [(0, "Oct 28"), (5, "Nov 4"), (10, "Nov 11"), (15, "Nov 18")])
        case .year:
            let pts = (0...51).map { i -> Double in
                let x = Double(i)
                return 3650 + 14.2 * x + 120 * sin(x / 7.5) + 30 * sin(x / 2.2)
            }
            return (pts, [(0, "Dec"), (13, "Mar"), (26, "Jun"), (39, "Sep")])
        }
    }
}

private struct ClosePoint: Identifiable {
    let id: Int
    let value: Double
}

// TimeframePicker is a hand-built segmented control. The AppKit-backed
// Picker with .pickerStyle(.segmented) draws only a placeholder when
// rendered offscreen, so the segments are plain SwiftUI buttons.
private struct TimeframePicker: View {
    @Binding var selection: Timeframe
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Timeframe.allCases) { tf in
                let selected = tf == selection
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { selection = tf }
                } label: {
                    Text(tf.rawValue)
                        .font(.caption.weight(selected ? .semibold : .medium).monospacedDigit())
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .frame(width: 40, height: 24)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.18) : Color.white)
                                    .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}

private struct TimeframeSwitcherChartCard: View {
    @Environment(\.colorScheme) private var colorScheme

    @State private var timeframe: Timeframe = .month

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.12, blue: 0.15)
            : Color(red: 0.97, green: 0.98, blue: 1.00)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    var body: some View {
        let s = timeframe.series
        let points = s.points.enumerated().map { ClosePoint(id: $0.offset, value: $0.element) }
        let first = s.points.first ?? 0
        let last = s.points.last ?? 0
        let lo = s.points.min() ?? 0
        let hi = s.points.max() ?? 0
        let pad = (hi - lo) * 0.12
        let change = last - first
        let pct = change / first * 100
        let tint: Color = change >= 0 ? .green : .red
        let tickLabels = Dictionary(uniqueKeysWithValues: s.ticks)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("S&P 500 · \(timeframe.caption)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(last.formatted(.number.precision(.fractionLength(2))))
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    HStack(spacing: 4) {
                        Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        Text(String(format: "%@%.2f (%@%.2f%%)",
                                    change >= 0 ? "+" : "−", abs(change),
                                    change >= 0 ? "+" : "−", abs(pct)))
                    }
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.14), in: Capsule())
                }
                Spacer()
                TimeframePicker(selection: $timeframe)
            }

            Chart(points) { p in
                AreaMark(
                    x: .value("Index", p.id),
                    yStart: .value("Baseline", lo - pad),
                    yEnd: .value("Close", p.value)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(
                    LinearGradient(
                        colors: [tint.opacity(0.28), tint.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Index", p.id),
                    y: .value("Close", p.value)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(tint)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .chartXScale(domain: 0...(points.count - 1))
            .chartYScale(domain: (lo - pad)...(hi + pad))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(Color.primary.opacity(0.10))
                    AxisValueLabel(format: FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
            }
            .chartXAxis {
                AxisMarks(values: s.ticks.map { $0.0 }) { value in
                    AxisValueLabel {
                        if let i = value.as(Int.self), let label = tickLabels[i] {
                            Text(label)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartPlotStyle { $0.padding(.trailing, 4) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
                .padding(8)
        )
    }
}

#Preview("Stock Scrubbing") {
    StockScrubbingChartCard()
}

#Preview("Timeframe Switcher") {
    TimeframeSwitcherChartCard()
}
