import Charts
import SwiftUI

// MARK: - API Latency Percentiles

private struct LatencyPoint: Identifiable {
    let id: Int
    let hour: Int
    let series: String
    let ms: Double
}

private struct APILatencyChartCard: View {
    @Environment(\.colorScheme) private var colorScheme

    private let p50Values: [Double] = [21, 20, 19, 22, 26, 28, 27, 25, 29, 27, 25, 24, 24]
    private let p95Values: [Double] = [56, 54, 52, 58, 66, 74, 72, 65, 76, 73, 70, 69, 68]
    private let p99Values: [Double] = [94, 91, 88, 97, 108, 117, 114, 105, 118, 115, 111, 113, 112]

    private var allPoints: [LatencyPoint] {
        var out: [LatencyPoint] = []
        var idx = 0
        for i in 0..<p50Values.count {
            let hour = i * 2
            out.append(LatencyPoint(id: idx, hour: hour, series: "p50", ms: p50Values[i]))
            idx += 1
            out.append(LatencyPoint(id: idx, hour: hour, series: "p95", ms: p95Values[i]))
            idx += 1
            out.append(LatencyPoint(id: idx, hour: hour, series: "p99", ms: p99Values[i]))
            idx += 1
        }
        return out
    }

    private var p99Points: [LatencyPoint] {
        p99Values.enumerated().map { idx, val in
            LatencyPoint(id: idx, hour: idx * 2, series: "p99", ms: val)
        }
    }

    private var p50Color: Color { Color(red: 0.16, green: 0.80, blue: 0.72) }
    private var p95Color: Color { Color(red: 0.28, green: 0.56, blue: 1.00) }
    private var p99Color: Color { Color(red: 1.00, green: 0.60, blue: 0.18) }
    private var slaColor: Color { Color(red: 0.96, green: 0.28, blue: 0.34) }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.09, green: 0.11, blue: 0.14)
            : Color(red: 0.97, green: 0.98, blue: 1.00)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    private func kpiPill(label: String, value: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(colorScheme == .dark ? 0.16 : 0.12), in: Capsule())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("API Latency Percentiles")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    Text("api.gateway · us-east-1 · 24h")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 8) {
                    kpiPill(label: "p50", value: "24ms", color: p50Color)
                    kpiPill(label: "p95", value: "68ms", color: p95Color)
                    kpiPill(label: "p99", value: "112ms", color: p99Color)
                }
            }

            Chart {
                ForEach(p99Points) { pt in
                    AreaMark(
                        x: .value("Hour", pt.hour),
                        yStart: .value("Zero", 0),
                        yEnd: .value("Latency", pt.ms)
                    )
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [p99Color.opacity(0.18), p99Color.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }

                ForEach(allPoints) { pt in
                    LineMark(
                        x: .value("Hour", pt.hour),
                        y: .value("Latency", pt.ms)
                    )
                    .foregroundStyle(by: .value("Percentile", pt.series))
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                }

                RuleMark(y: .value("SLA", 120))
                    .foregroundStyle(slaColor.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1.3, dash: [5, 4]))
                    .annotation(position: .top, alignment: .trailing, spacing: 4) {
                        Text("SLA 120ms")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(slaColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(slaColor.opacity(0.14), in: Capsule())
                    }
            }
            .chartForegroundStyleScale([
                "p50": p50Color,
                "p95": p95Color,
                "p99": p99Color,
            ])
            .chartLegend(.hidden)
            .chartXScale(domain: 0...24)
            .chartYScale(domain: 0...148)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 40, 80, 120]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
                        .foregroundStyle(.secondary.opacity(0.25))
                    AxisValueLabel {
                        if let ms = value.as(Int.self) {
                            Text("\(ms)ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 22]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6))
                        .foregroundStyle(.secondary.opacity(0.15))
                    AxisValueLabel {
                        if let hour = value.as(Int.self) {
                            Text(String(format: "%02d:00", hour))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .fixedSize()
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

// MARK: - Weekly Revenue Breakdown

private struct RevenueEntry: Identifiable {
    let id: Int
    let day: String
    let tier: String
    let amountK: Double
}

private struct WeeklyRevenueChartCard: View {
    @Environment(\.colorScheme) private var colorScheme

    private let entries: [RevenueEntry] = [
        RevenueEntry(id: 0, day: "Mon", tier: "Pro", amountK: 14.2),
        RevenueEntry(id: 1, day: "Mon", tier: "Team", amountK: 24.8),
        RevenueEntry(id: 2, day: "Mon", tier: "Enterprise", amountK: 26.0),

        RevenueEntry(id: 3, day: "Tue", tier: "Pro", amountK: 15.4),
        RevenueEntry(id: 4, day: "Tue", tier: "Team", amountK: 26.2),
        RevenueEntry(id: 5, day: "Tue", tier: "Enterprise", amountK: 28.4),

        RevenueEntry(id: 6, day: "Wed", tier: "Pro", amountK: 16.0),
        RevenueEntry(id: 7, day: "Wed", tier: "Team", amountK: 28.0),
        RevenueEntry(id: 8, day: "Wed", tier: "Enterprise", amountK: 31.2),

        RevenueEntry(id: 9, day: "Thu", tier: "Pro", amountK: 15.8),
        RevenueEntry(id: 10, day: "Thu", tier: "Team", amountK: 27.4),
        RevenueEntry(id: 11, day: "Thu", tier: "Enterprise", amountK: 30.6),

        RevenueEntry(id: 12, day: "Fri", tier: "Pro", amountK: 14.6),
        RevenueEntry(id: 13, day: "Fri", tier: "Team", amountK: 25.0),
        RevenueEntry(id: 14, day: "Fri", tier: "Enterprise", amountK: 27.0),

        RevenueEntry(id: 15, day: "Sat", tier: "Pro", amountK: 9.4),
        RevenueEntry(id: 16, day: "Sat", tier: "Team", amountK: 13.8),
        RevenueEntry(id: 17, day: "Sat", tier: "Enterprise", amountK: 11.4),

        RevenueEntry(id: 18, day: "Sun", tier: "Pro", amountK: 9.0),
        RevenueEntry(id: 19, day: "Sun", tier: "Team", amountK: 13.2),
        RevenueEntry(id: 20, day: "Sun", tier: "Enterprise", amountK: 11.2),
    ]

    private var proColor: Color { Color(red: 0.22, green: 0.76, blue: 0.94) }
    private var teamColor: Color { Color(red: 0.36, green: 0.46, blue: 0.98) }
    private var enterpriseColor: Color { Color(red: 0.68, green: 0.34, blue: 0.96) }
    private var growthGreen: Color { Color(red: 0.19, green: 0.82, blue: 0.35) }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.10, green: 0.10, blue: 0.14)
            : Color(red: 0.98, green: 0.98, blue: 1.00)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    private func legendItem(_ label: String, color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color)
                .frame(width: 10, height: 10)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Weekly Revenue Breakdown")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    HStack(spacing: 14) {
                        legendItem("Pro", color: proColor)
                        legendItem("Team", color: teamColor)
                        legendItem("Enterprise", color: enterpriseColor)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("$418.6K")
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    Text("+14.2% vs last wk")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(growthGreen)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(growthGreen.opacity(0.16), in: Capsule())
                }
            }

            Chart(entries) { item in
                BarMark(
                    x: .value("Day", item.day),
                    y: .value("Revenue", item.amountK),
                    width: .ratio(0.54)
                )
                .foregroundStyle(by: .value("Tier", item.tier))
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: item.tier == "Enterprise" ? 6 : 0,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: item.tier == "Enterprise" ? 6 : 0
                    )
                )
            }
            .chartForegroundStyleScale([
                "Pro": proColor,
                "Team": teamColor,
                "Enterprise": enterpriseColor,
            ])
            .chartLegend(.hidden)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
                        .foregroundStyle(.secondary.opacity(0.25))
                    AxisValueLabel {
                        if let k = value.as(Int.self) {
                            Text("$\(k)K")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { value in
                    AxisValueLabel {
                        if let day = value.as(String.self) {
                            Text(day)
                                .font(.caption.weight(.medium))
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

#Preview("API Latency Percentiles") {
    APILatencyChartCard()
}

#Preview("Weekly Revenue Breakdown") {
    WeeklyRevenueChartCard()
}
