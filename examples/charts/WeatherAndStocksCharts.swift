import Charts
import SwiftUI

// MARK: - Apple Weather 7-Day Range

private struct WeatherDay: Identifiable {
    let id: Int
    let day: String
    let symbol: String
    let low: Int
    let high: Int
    let current: Int?
}

private struct WeatherSevenDayChartCard: View {
    @Environment(\.colorScheme) private var colorScheme

    private let forecast: [WeatherDay] = [
        WeatherDay(id: 0, day: "Today", symbol: "sun.max.fill", low: 52, high: 72, current: 64),
        WeatherDay(id: 1, day: "Tue", symbol: "cloud.sun.fill", low: 51, high: 69, current: nil),
        WeatherDay(id: 2, day: "Wed", symbol: "sun.max.fill", low: 54, high: 76, current: nil),
        WeatherDay(id: 3, day: "Thu", symbol: "sun.max.fill", low: 56, high: 79, current: nil),
        WeatherDay(id: 4, day: "Fri", symbol: "cloud.sun.fill", low: 53, high: 71, current: nil),
        WeatherDay(id: 5, day: "Sat", symbol: "cloud.fill", low: 49, high: 65, current: nil),
        WeatherDay(id: 6, day: "Sun", symbol: "sun.max.fill", low: 51, high: 70, current: nil),
    ]

    private var thermalGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.22, green: 0.56, blue: 0.98),
                Color(red: 0.25, green: 0.80, blue: 0.94),
                Color(red: 0.98, green: 0.84, blue: 0.24),
                Color(red: 1.00, green: 0.58, blue: 0.18),
                Color(red: 0.96, green: 0.28, blue: 0.24),
            ],
            startPoint: .bottom,
            endPoint: .top
        )
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.12, blue: 0.15)
            : Color(red: 0.97, green: 0.98, blue: 1.00)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("7-DAY FORECAST")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.8)
                    HStack(spacing: 8) {
                        Image(systemName: "sun.max.fill")
                            .font(.title2)
                            .symbolRenderingMode(.multicolor)
                        Text("San Francisco · 64°")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("Mostly Sunny")
                        .font(.subheadline.weight(.medium))
                    Text("H:72°  L:52°")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Chart(forecast) { item in
                BarMark(
                    x: .value("Day", item.day),
                    yStart: .value("Low", item.low),
                    yEnd: .value("High", item.high),
                    width: .fixed(22)
                )
                .foregroundStyle(thermalGradient)
                .cornerRadius(11)
                .annotation(position: .top, spacing: 6) {
                    Text("\(item.high)°")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .annotation(position: .bottom, spacing: 6) {
                    Text("\(item.low)°")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if let current = item.current {
                    PointMark(
                        x: .value("Day", item.day),
                        y: .value("Current", current)
                    )
                    .symbol {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 11, height: 11)
                            .overlay(
                                Circle()
                                    .stroke(Color.black.opacity(0.35), lineWidth: 1.5)
                            )
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    }
                }
            }
            .chartYScale(domain: 40...86)
            .chartYAxis {
                AxisMarks(position: .leading, values: [50, 60, 70, 80]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
                        .foregroundStyle(.secondary.opacity(0.28))
                    AxisValueLabel {
                        if let temp = value.as(Int.self) {
                            Text("\(temp)°")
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
                                .font(.caption.weight(day == "Today" ? .semibold : .regular))
                                .foregroundStyle(day == "Today" ? .primary : .secondary)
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

// MARK: - Apple Stocks Intraday

private struct StockPoint: Identifiable {
    let id: Int
    let minute: Double
    let price: Double
}

private struct StocksIntradayChartCard: View {
    @Environment(\.colorScheme) private var colorScheme

    private let prevClose: Double = 234.24

    private let points: [StockPoint] = [
        StockPoint(id: 0, minute: 0, price: 234.60),
        StockPoint(id: 1, minute: 15, price: 234.95),
        StockPoint(id: 2, minute: 30, price: 234.10),
        StockPoint(id: 3, minute: 45, price: 233.85),
        StockPoint(id: 4, minute: 60, price: 234.35),
        StockPoint(id: 5, minute: 75, price: 234.90),
        StockPoint(id: 6, minute: 90, price: 235.40),
        StockPoint(id: 7, minute: 105, price: 235.15),
        StockPoint(id: 8, minute: 120, price: 235.75),
        StockPoint(id: 9, minute: 135, price: 236.20),
        StockPoint(id: 10, minute: 150, price: 236.05),
        StockPoint(id: 11, minute: 165, price: 235.60),
        StockPoint(id: 12, minute: 180, price: 235.95),
        StockPoint(id: 13, minute: 195, price: 236.45),
        StockPoint(id: 14, minute: 210, price: 236.90),
        StockPoint(id: 15, minute: 225, price: 236.70),
        StockPoint(id: 16, minute: 240, price: 237.15),
        StockPoint(id: 17, minute: 255, price: 237.45),
        StockPoint(id: 18, minute: 270, price: 237.10),
        StockPoint(id: 19, minute: 285, price: 237.65),
        StockPoint(id: 20, minute: 300, price: 238.05),
        StockPoint(id: 21, minute: 315, price: 237.85),
        StockPoint(id: 22, minute: 330, price: 238.20),
        StockPoint(id: 23, minute: 345, price: 238.55),
        StockPoint(id: 24, minute: 360, price: 238.30),
        StockPoint(id: 25, minute: 375, price: 238.68),
        StockPoint(id: 26, minute: 390, price: 238.42),
    ]

    private var gainGreen: Color {
        Color(red: 0.19, green: 0.82, blue: 0.35)
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.09, green: 0.10, blue: 0.12)
            : Color(red: 0.98, green: 0.98, blue: 0.99)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    private func timeLabel(for minute: Double) -> String {
        switch Int(minute) {
        case 0: return "9:30"
        case 90: return "11:00"
        case 180: return "12:30"
        case 270: return "2:00"
        case 360: return "3:30"
        default: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("AAPL")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                        Text("NASDAQ")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                    }
                    Text("Apple Inc. · 1D Intraday")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 5) {
                    Text("$238.42")
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    Text("+$4.18 (+1.78%)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(colorScheme == .dark ? .black : .white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(gainGreen, in: Capsule())
                }
            }

            Chart {
                ForEach(points) { pt in
                    AreaMark(
                        x: .value("Time", pt.minute),
                        yStart: .value("Baseline", 232.5),
                        yEnd: .value("Price", pt.price)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [gainGreen.opacity(0.32), gainGreen.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    LineMark(
                        x: .value("Time", pt.minute),
                        y: .value("Price", pt.price)
                    )
                    .interpolationMethod(.monotone)
                    .foregroundStyle(gainGreen)
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                }

                RuleMark(y: .value("Previous Close", prevClose))
                    .foregroundStyle(.secondary.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1.1, dash: [4, 4]))
                    .annotation(position: .bottom, alignment: .trailing, spacing: 4) {
                        Text("Prev Close $234.24")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                if let last = points.last {
                    PointMark(
                        x: .value("Time", last.minute),
                        y: .value("Price", last.price)
                    )
                    .symbol {
                        ZStack {
                            Circle()
                                .fill(gainGreen.opacity(0.28))
                                .frame(width: 16, height: 16)
                            Circle()
                                .fill(gainGreen)
                                .frame(width: 8, height: 8)
                        }
                    }
                }
            }
            .chartXScale(domain: 0...390)
            .chartYScale(domain: 232.5...239.5)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [233.0, 235.0, 237.0, 239.0]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [2, 4]))
                        .foregroundStyle(.secondary.opacity(0.25))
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
                        .foregroundStyle(.secondary.opacity(0.16))
                    AxisValueLabel {
                        if let min = value.as(Double.self) {
                            Text(timeLabel(for: min))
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

#Preview("Apple Weather 7-Day Range") {
    WeatherSevenDayChartCard()
}

#Preview("Apple Stocks Intraday") {
    StocksIntradayChartCard()
}
