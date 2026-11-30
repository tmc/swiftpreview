import Charts
import SwiftUI

// MARK: - Apple Health Heart Rate

private struct HeartRateSample: Identifiable {
    let id: Int
    let hour: Int
    let minBPM: Int
    let maxBPM: Int
}

private struct HealthHeartRateChartCard: View {
    @Environment(\.colorScheme) private var colorScheme

    private let restingBPM: Int = 58

    private let samples: [HeartRateSample] = [
        HeartRateSample(id: 0, hour: 6, minBPM: 54, maxBPM: 62),
        HeartRateSample(id: 1, hour: 7, minBPM: 57, maxBPM: 74),
        HeartRateSample(id: 2, hour: 8, minBPM: 64, maxBPM: 88),
        HeartRateSample(id: 3, hour: 9, minBPM: 62, maxBPM: 78),
        HeartRateSample(id: 4, hour: 10, minBPM: 60, maxBPM: 75),
        HeartRateSample(id: 5, hour: 11, minBPM: 65, maxBPM: 86),
        HeartRateSample(id: 6, hour: 12, minBPM: 82, maxBPM: 142),
        HeartRateSample(id: 7, hour: 13, minBPM: 76, maxBPM: 128),
        HeartRateSample(id: 8, hour: 14, minBPM: 64, maxBPM: 84),
        HeartRateSample(id: 9, hour: 15, minBPM: 61, maxBPM: 76),
        HeartRateSample(id: 10, hour: 16, minBPM: 63, maxBPM: 82),
        HeartRateSample(id: 11, hour: 17, minBPM: 68, maxBPM: 96),
        HeartRateSample(id: 12, hour: 18, minBPM: 66, maxBPM: 92),
        HeartRateSample(id: 13, hour: 19, minBPM: 60, maxBPM: 78),
        HeartRateSample(id: 14, hour: 20, minBPM: 58, maxBPM: 70),
        HeartRateSample(id: 15, hour: 21, minBPM: 56, maxBPM: 66),
        HeartRateSample(id: 16, hour: 22, minBPM: 55, maxBPM: 63),
    ]

    private var heartRed: Color {
        Color(red: 1.00, green: 0.22, blue: 0.37)
    }

    private var capsuleGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.96, green: 0.17, blue: 0.34),
                Color(red: 1.00, green: 0.40, blue: 0.44),
            ],
            startPoint: .bottom,
            endPoint: .top
        )
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.11, green: 0.10, blue: 0.12)
            : Color(red: 0.99, green: 0.97, blue: 0.98)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    private func hourLabel(_ hour: Int) -> String {
        switch hour {
        case 6: return "6 AM"
        case 10: return "10 AM"
        case 14: return "2 PM"
        case 18: return "6 PM"
        case 22: return "10 PM"
        default: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill")
                            .font(.subheadline)
                            .foregroundStyle(heartRed)
                        Text("HEART RATE")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(heartRed)
                            .tracking(0.8)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("54–142")
                            .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                        Text("BPM")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text("Today · Resting 58 BPM")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("Peak Workout")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(heartRed)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(heartRed.opacity(0.16), in: Capsule())
                    Text("12:00 PM · 142 BPM")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Chart {
                RuleMark(y: .value("Resting HR", restingBPM))
                    .foregroundStyle(.secondary.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .annotation(position: .bottom, alignment: .center, spacing: 6) {
                        Text("Resting 58 BPM")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(cardBackground.opacity(0.92), in: Capsule())
                    }

                ForEach(samples) { sample in
                    RuleMark(
                        x: .value("Hour", sample.hour),
                        yStart: .value("Min", sample.minBPM),
                        yEnd: .value("Max", sample.maxBPM)
                    )
                    .foregroundStyle(capsuleGradient)
                    .lineStyle(StrokeStyle(lineWidth: 8, lineCap: .round))

                    PointMark(
                        x: .value("Hour", sample.hour),
                        y: .value("Max", sample.maxBPM)
                    )
                    .foregroundStyle(heartRed)
                    .symbolSize(34)

                    PointMark(
                        x: .value("Hour", sample.hour),
                        y: .value("Min", sample.minBPM)
                    )
                    .foregroundStyle(heartRed.opacity(0.9))
                    .symbolSize(34)
                }
            }
            .chartXScale(domain: 5...24)
            .chartYScale(domain: 40...160)
            .chartYAxis {
                AxisMarks(position: .trailing, values: [40, 80, 120, 160]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
                        .foregroundStyle(.secondary.opacity(0.25))
                    AxisValueLabel {
                        if let bpm = value.as(Int.self) {
                            Text("\(bpm)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: [6, 10, 14, 18, 22]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6))
                        .foregroundStyle(.secondary.opacity(0.16))
                    AxisValueLabel {
                        if let h = value.as(Int.self) {
                            Text(hourLabel(h))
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

// MARK: - macOS Storage Donut

private struct StorageCategory: Identifiable {
    let id: String
    let name: String
    let gb: Double
    let color: Color
}

private struct MacOSStorageDonutCard: View {
    @Environment(\.colorScheme) private var colorScheme

    private var categories: [StorageCategory] {
        [
            StorageCategory(id: "apps", name: "Apps", gb: 214, color: Color(red: 0.20, green: 0.56, blue: 1.00)),
            StorageCategory(id: "developer", name: "Developer", gb: 182, color: Color(red: 0.68, green: 0.36, blue: 0.98)),
            StorageCategory(id: "photos", name: "Photos", gb: 168, color: Color(red: 1.00, green: 0.32, blue: 0.52)),
            StorageCategory(id: "system", name: "System", gb: 120, color: Color(red: 1.00, green: 0.62, blue: 0.16)),
            StorageCategory(
                id: "free",
                name: "Free",
                gb: 316,
                color: colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12)
            ),
        ]
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.10, green: 0.11, blue: 0.14)
            : Color(red: 0.97, green: 0.98, blue: 0.99)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                HStack(spacing: 10) {
                    Image(systemName: "internaldrive.fill")
                        .font(.title2)
                        .foregroundStyle(Color(red: 0.20, green: 0.56, blue: 1.00))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Macintosh HD")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                        Text("APFS Volume · 1 TB SSD")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("68.4% Used")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 28) {
                Chart(categories) { item in
                    SectorMark(
                        angle: .value("Size", item.gb),
                        innerRadius: .ratio(0.62),
                        angularInset: 2.0
                    )
                    .cornerRadius(6)
                    .foregroundStyle(item.color)
                }
                .chartLegend(.hidden)
                .chartBackground { proxy in
                    GeometryReader { geo in
                        if let frame = proxy.plotFrame {
                            let plotRect = geo[frame]
                            VStack(spacing: 2) {
                                Text("684 GB")
                                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                                Text("of 1 TB used")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .position(x: plotRect.midX, y: plotRect.midY)
                        }
                    }
                }
                .frame(width: 245, height: 245)

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(categories) { item in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(item.color)
                                .frame(width: 11, height: 11)
                            Text(item.name)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text("\(Int(item.gb)) GB")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(item.id == "free" ? .secondary : .primary)
                        }
                        if item.id != categories.last?.id {
                            Divider()
                                .opacity(0.45)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
                .padding(8)
        )
    }
}

#Preview("Apple Health Heart Rate") {
    HealthHeartRateChartCard()
}

#Preview("macOS Storage Donut") {
    MacOSStorageDonutCard()
}
