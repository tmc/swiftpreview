// SwarmTimeline is a native SwiftUI port of the remaining Antigravity
// swarm_board plugin views: the o2-reel progress comparison card, the
// dark o2-tv full-screen timeline lightbox viewer, the Narrator Overview
// chrome (status badges, system alerts, stall banner, label and footer),
// the tiny-mode multi-ring Large Hive honeycomb map, and the empty and
// loading skeleton states.
//
// Compiles standalone against Primitives.swift:
//
//	swiftpreview render -dep Primitives.swift SwarmTimeline.swift

import SwiftUI

// MARK: - Palette

private extension Theme {
    var tlInfo: Color { isDark ? Color(hex: 0x38BDF8) : Color(hex: 0x007ACC) }
    var tlSuccess: Color { isDark ? Color(hex: 0x7AAE66) : Color(hex: 0x4E853B) }
    var tlWarning: Color { isDark ? Color(hex: 0xCAB43E) : Color(hex: 0x9A7310) }
    var tlError: Color { isDark ? Color(hex: 0xF87171) : Color(hex: 0xCB3D3D) }
    var tlFill: Color { foreground.opacity(isDark ? 0.08 : 0.06) }
    var tlHover: Color { foreground.opacity(isDark ? 0.06 : 0.05) }
    var tlLine: Color { foreground.opacity(0.08) }
    var tlFaint: Color { isDark ? Color(hex: 0x71717A) : Color(hex: 0x9DA5AB) }
    var tlSecondaryText: Color { isDark ? Color(hex: 0xD4D4D8) : Color(hex: 0x3D4348) }
}

// MARK: - Pixel Bee Sprite (22x18, matching swarm_board/hive.js)

private struct TimelineBeeSprite: View {
    var name: String
    var working: Bool = false
    var cellSize: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: !working || reduceMotion)) { tl in
            let frame = working && !reduceMotion
                ? Int(tl.date.timeIntervalSinceReferenceDate / 0.22) % 2
                : 0
            Canvas { ctx, _ in
                drawBee(in: ctx, frame: frame)
            }
            .frame(width: 22 * cellSize, height: 18 * cellSize)
        }
    }

    private func drawBee(in ctx: GraphicsContext, frame: Int) {
        let queen = name == "coordinator"
        let ramp = BeeRamp(name: name)
        let s = cellSize

        func px(_ x: Int, _ y: Int, _ color: Color) {
            guard x >= 0, y >= 0, x < 22, y < 18 else { return }
            ctx.fill(Path(CGRect(x: CGFloat(x) * s, y: CGFloat(y) * s, width: s, height: s)), with: .color(color))
        }

        let cx = 11.0, cy = 10.5, rx = 7.3, ry = 4.8
        func inside(_ x: Int, _ y: Int) -> Bool {
            let nx = (Double(x) + 0.5 - cx) / rx
            let ny = (Double(y) + 0.5 - cy) / ry
            return nx * nx + ny * ny <= 1.0
        }

        let lLen = sqrt(0.42 * 0.42 + 0.62 * 0.62 + 0.66 * 0.66)
        let lx = -0.42 / lLen, ly = -0.62 / lLen, lz = 0.66 / lLen
        let n4 = [(1, 0), (-1, 0), (0, 1), (0, -1)]

        func rows(_ spec: [(Int, Int, Int)]) -> [(Int, Int)] {
            var pts: [(Int, Int)] = []
            for (y, x0, x1) in spec {
                for x in x0...x1 { pts.append((x, y)) }
            }
            return pts
        }

        func drawWing(_ pts: [(Int, Int)], glint: Bool) {
            let set = Set(pts.map { $0.0 * 32 + $0.1 })
            for (x, y) in pts {
                let edge = n4.contains { !set.contains((x + $0.0) * 32 + (y + $0.1)) }
                px(x, y, edge
                    ? Color(red: 140 / 255, green: 160 / 255, blue: 192 / 255, opacity: 0.9)
                    : Color.white.opacity(0.75))
            }
            if glint {
                let inner = pts.filter { p in !n4.contains { !set.contains((p.0 + $0.0) * 32 + (p.1 + $0.1)) } }
                    .sorted { ($0.1, $0.0) < ($1.1, $1.0) }
                if let first = inner.first { px(first.0, first.1, .white) }
            }
        }

        let back: [(Int, Int)]?
        let front: [(Int, Int)]
        if !working {
            back = nil
            front = rows([(5, 14, 17), (6, 13, 18)])
        } else if frame == 0 {
            back = rows([(1, 16, 17), (2, 16, 18), (3, 15, 18), (4, 15, 17), (5, 15, 16)])
            front = rows([(0, 13, 14), (1, 12, 15), (2, 11, 15), (3, 11, 14), (4, 11, 13), (5, 11, 12)])
        } else {
            back = rows([(3, 16, 18), (4, 15, 19), (5, 16, 18)])
            front = rows([(3, 13, 16), (4, 12, 17), (5, 12, 17), (6, 13, 15)])
        }
        if let back { drawWing(back, glint: false) }

        func stripe(_ x: Int, _ y: Int) -> Bool {
            let ny = (Double(y) + 0.5 - cy) / ry
            let u = Double(x) + 0.5 + 1.15 * ny * ny
            return (u > 10.6 && u < 12.5) || (u > 14.3 && u < 16.1) || u > 17.9
        }

        for y in 0..<18 {
            for x in 0..<22 where inside(x, y) {
                let nx = (Double(x) + 0.5 - cx) / rx
                let ny = (Double(y) + 0.5 - cy) / ry
                let rr = min(1.0, nx * nx + ny * ny)
                let nz = sqrt(1.0 - rr)
                let i = nx * lx + ny * ly + nz * lz
                if stripe(x, y) {
                    px(x, y, i > 0.80 ? ramp.skh : (i > 0.30 ? ramp.sk : ramp.skd))
                } else {
                    px(x, y, i > 0.965 ? ramp.spec : (i > 0.78 ? ramp.hi : (i > 0.26 ? ramp.mid : ramp.sh)))
                }
            }
        }
        for y in 0..<18 {
            for x in 0..<22 where !inside(x, y) {
                let nbs = n4.filter { inside(x + $0.0, y + $0.1) }
                if nbs.isEmpty { continue }
                let nx = (Double(x) + 0.5 - cx) / rx
                let ny = (Double(y) + 0.5 - cy) / ry
                let n = hypot(nx, ny)
                let d = (nx / n) * lx + (ny / n) * ly
                let nextToStripe = nbs.contains { stripe(x + $0.0, y + $0.1) }
                px(x, y, (d > 0.5 && !nextToStripe) ? ramp.sh : ramp.ol)
            }
        }

        // Stinger, eye, blush.
        px(19, 10, ramp.ol); px(20, 10, ramp.ol)
        px(6, 9, .white); px(7, 9, ramp.skd); px(6, 10, ramp.skd); px(7, 10, ramp.skd)
        px(5, 11, Color(red: 1, green: 0.5, blue: 0.59, opacity: 0.55))
        px(4, 11, Color(red: 1, green: 0.5, blue: 0.59, opacity: 0.35))

        // Crown for coordinator, antennae for workers.
        if queen {
            let g1 = Color(hex: 0xF7CE5B), g2 = Color(hex: 0xFFE9A6), g3 = Color(hex: 0xC98A2B)
            for x in 5...9 { px(x, 5, g1) }
            px(5, 4, g2); px(7, 4, g2); px(9, 4, g2); px(7, 3, g2)
            px(5, 5, g3); px(9, 5, g3); px(7, 5, Color(hex: 0xE4566A))
        } else {
            px(7, 5, ramp.ol); px(6, 4, ramp.ol); px(5, 3, ramp.ol); px(4, 3, ramp.sk)
            px(9, 5, ramp.ol); px(9, 4, ramp.ol); px(9, 3, ramp.ol); px(8, 2, ramp.sk)
        }
        drawWing(front, glint: true)
    }

    private struct BeeRamp {
        let spec, hi, mid, sh, ol, skh, sk, skd: Color

        init(name: String) {
            let h = Self.hue(for: name)
            spec = Self.hsl(Self.shift(h, 55, 0.28), 96, 90)
            hi   = Self.hsl(Self.shift(h, 55, 0.18), 90, 74)
            mid  = Self.hsl(h, 78, 60)
            sh   = Self.hsl(Self.shift(h, 265, 0.22), 58, 44)
            ol   = Self.hsl(Self.shift(h, 265, 0.35), 42, 19)
            skh  = Self.hsl(Self.shift(h, 265, 0.15), 20, 30)
            sk   = Self.hsl(Self.shift(h, 265, 0.30), 24, 18)
            skd  = Self.hsl(Self.shift(h, 265, 0.45), 32, 10)
        }

        private static func hue(for name: String) -> Double {
            if name == "coordinator" { return 46 }
            let palette: [Double] = [12, 150, 262, 330, 196, 228, 96, 28, 290, 175, 350, 60]
            var h: UInt32 = 7
            for u in name.unicodeScalars { h = h &* 31 &+ u.value }
            return palette[Int(h % 12)]
        }

        private static func shift(_ h: Double, _ target: Double, _ amt: Double) -> Double {
            let d = (target - h + 540).truncatingRemainder(dividingBy: 360) - 180
            return h + d * amt
        }

        private static func hsl(_ hIn: Double, _ sPct: Double, _ lPct: Double) -> Color {
            let h = ((hIn.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
            let s = sPct / 100, l = lPct / 100
            let a = s * min(l, 1 - l)
            func f(_ n: Double) -> Double {
                let k = (n + h / 30).truncatingRemainder(dividingBy: 12)
                return l - a * max(-1, min(k - 3, min(9 - k, 1)))
            }
            return Color(.sRGB, red: f(0), green: f(8), blue: f(4))
        }
    }
}

// MARK: - Progress Reel & Timeline Viewer Model

/// SwarmReelFrame is one milestone screenshot captured during UI work.
struct SwarmReelFrame: Identifiable, Hashable {
    var id: Int
    var stage: Int
    var when: String
    var caption: String
    var doneTasks: Int
    var totalTasks: Int
    var seq: Int
}

private let sampleReelFrames: [SwarmReelFrame] = [
    SwarmReelFrame(
        id: 0, stage: 0, when: "Mon, 1:42 PM",
        caption: "Scaffolded sidebar shell and empty telemetry canvas",
        doneTasks: 1, totalTasks: 6, seq: 6
    ),
    SwarmReelFrame(
        id: 1, stage: 1, when: "Mon, 1:58 PM",
        caption: "Added KPI stat cards and dark surface tokens",
        doneTasks: 2, totalTasks: 6, seq: 11
    ),
    SwarmReelFrame(
        id: 2, stage: 2, when: "Mon, 2:18 PM",
        caption: "Wired live latency chart and filter pills",
        doneTasks: 4, totalTasks: 6, seq: 17
    ),
    SwarmReelFrame(
        id: 3, stage: 3, when: "Mon, 2:31 PM",
        caption: "Refined chart gradient, callout tooltip, and alert strip",
        doneTasks: 5, totalTasks: 6, seq: 22
    ),
    SwarmReelFrame(
        id: 4, stage: 4, when: "Mon, 2:44 PM",
        caption: "Final polish: live status pill, sparklines, and deploy table",
        doneTasks: 6, totalTasks: 6, seq: 28
    ),
]

/// SwarmMockAppFrame renders a crisp procedural 16:10 dashboard mockup
/// evolving across stages 0...4 so before/after comparisons show a real
/// visual UI diff rather than static placeholders.
private struct SwarmMockAppFrame: View {
    var stage: Int
    var compact: Bool = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let scale = w / 416.0

            ZStack(alignment: .topLeading) {
                Color(hex: stage == 0 ? 0x131418 : 0x0D0E12)

                HStack(spacing: 0) {
                    // Left navigation rail.
                    VStack(alignment: .leading, spacing: 6 * scale) {
                        HStack(spacing: 5 * scale) {
                            RoundedRectangle(cornerRadius: 3 * scale)
                                .fill(stage >= 2 ? Color(hex: 0x38BDF8) : Color(hex: 0x52525B))
                                .frame(width: 11 * scale, height: 11 * scale)
                            if !compact {
                                RoundedRectangle(cornerRadius: 2 * scale)
                                    .fill(Color.white.opacity(0.85))
                                    .frame(width: 34 * scale, height: 5 * scale)
                            }
                        }
                        .padding(.bottom, 6 * scale)

                        ForEach(0..<4, id: \.self) { idx in
                            let active = idx == 0 && stage >= 2
                            HStack(spacing: 5 * scale) {
                                Circle()
                                    .fill(active ? Color(hex: 0x38BDF8) : Color.white.opacity(0.28))
                                    .frame(width: 5 * scale, height: 5 * scale)
                                RoundedRectangle(cornerRadius: 2 * scale)
                                    .fill(Color.white.opacity(active ? 0.9 : 0.25))
                                    .frame(width: CGFloat([34, 28, 38, 24][idx]) * scale, height: 4.5 * scale)
                            }
                            .padding(.horizontal, 5 * scale)
                            .padding(.vertical, 4 * scale)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 4 * scale)
                                    .fill(active ? Color(hex: 0x38BDF8).opacity(0.16) : .clear)
                            )
                        }
                        Spacer(minLength: 0)
                        if stage >= 4 {
                            HStack(spacing: 4 * scale) {
                                Circle().fill(Color(hex: 0x4ADE80)).frame(width: 5 * scale, height: 5 * scale)
                                RoundedRectangle(cornerRadius: 2 * scale)
                                    .fill(Color(hex: 0x4ADE80).opacity(0.75))
                                    .frame(width: 28 * scale, height: 4 * scale)
                            }
                            .padding(.horizontal, 5 * scale)
                        }
                    }
                    .padding(10 * scale)
                    .frame(width: 82 * scale, height: h, alignment: .topLeading)
                    .background(Color(hex: stage == 0 ? 0x18191F : 0x121319))
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(Color.white.opacity(0.08)).frame(width: max(0.5, 1 * scale))
                    }

                    // Main dashboard body.
                    VStack(alignment: .leading, spacing: 9 * scale) {
                        // Top bar.
                        HStack(spacing: 6 * scale) {
                            if !compact {
                                Text(stage >= 4 ? "Inference Cluster · Live" : (stage >= 2 ? "Inference Cluster" : "Dashboard"))
                                    .font(.system(size: max(6, 10.5 * scale), weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .lineLimit(1)
                            } else {
                                RoundedRectangle(cornerRadius: 2 * scale)
                                    .fill(Color.white.opacity(0.8))
                                    .frame(width: 64 * scale, height: 6 * scale)
                            }
                            Spacer(minLength: 4 * scale)
                            if stage >= 2 {
                                HStack(spacing: 4 * scale) {
                                    pillBar("1h", active: true, scale: scale, accent: Color(hex: 0x38BDF8))
                                    pillBar("24h", active: false, scale: scale, accent: .white)
                                    if stage >= 4 {
                                        pillBar("Live", active: true, scale: scale, accent: Color(hex: 0x4ADE80))
                                    }
                                }
                            }
                        }

                        // KPI row.
                        if stage == 0 {
                            RoundedRectangle(cornerRadius: 6 * scale)
                                .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4 * scale, 3 * scale]))
                                .frame(height: 52 * scale)
                                .overlay {
                                    if !compact {
                                        Text("Metrics grid pending…")
                                            .font(.system(size: 9 * scale))
                                            .foregroundStyle(Color.white.opacity(0.35))
                                    }
                                }
                        } else {
                            HStack(spacing: 7 * scale) {
                                kpiCard(
                                    label: "p95 Latency",
                                    value: stage >= 4 ? "38 ms" : "44 ms",
                                    delta: stage >= 3 ? "−14%" : nil,
                                    accent: Color(hex: 0x38BDF8),
                                    sparkline: stage >= 4,
                                    scale: scale
                                )
                                kpiCard(
                                    label: "Throughput",
                                    value: stage >= 4 ? "4.8k/s" : "3.9k/s",
                                    delta: stage >= 3 ? "+22%" : nil,
                                    accent: Color(hex: 0x4ADE80),
                                    sparkline: stage >= 4,
                                    scale: scale
                                )
                                kpiCard(
                                    label: "Error Rate",
                                    value: stage >= 4 ? "0.02%" : "0.18%",
                                    delta: stage >= 3 ? (stage >= 4 ? "OK" : "Warn") : nil,
                                    accent: stage >= 4 ? Color(hex: 0x4ADE80) : Color(hex: 0xFBBF24),
                                    sparkline: stage >= 4,
                                    scale: scale
                                )
                            }
                        }

                        // Chart area.
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 6 * scale)
                                .fill(Color(hex: 0x161820))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6 * scale)
                                        .strokeBorder(Color.white.opacity(stage >= 3 ? 0.10 : 0.06), lineWidth: max(0.5, 1 * scale))
                                )

                            if stage >= 2 {
                                chartCanvas(scale: scale)
                                    .padding(8 * scale)
                            } else {
                                VStack(spacing: 5 * scale) {
                                    ForEach(0..<3, id: \.self) { _ in
                                        Rectangle()
                                            .fill(Color.white.opacity(0.06))
                                            .frame(height: max(0.5, 1 * scale))
                                    }
                                }
                                .padding(12 * scale)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }

                            if stage >= 3 && !compact {
                                HStack(spacing: 4 * scale) {
                                    Circle().fill(stage >= 4 ? Color(hex: 0x4ADE80) : Color(hex: 0x38BDF8))
                                        .frame(width: 5 * scale, height: 5 * scale)
                                    Text(stage >= 4 ? "p95 38.2ms · 0 drops" : "p95 44.1ms")
                                        .font(.system(size: max(6, 8 * scale), weight: .medium, design: .monospaced))
                                        .foregroundStyle(Color.white.opacity(0.88))
                                }
                                .padding(.horizontal, 6 * scale)
                                .padding(.vertical, 3 * scale)
                                .background(
                                    RoundedRectangle(cornerRadius: 4 * scale)
                                        .fill(Color(hex: 0x0B0C0E).opacity(0.88))
                                        .overlay(RoundedRectangle(cornerRadius: 4 * scale).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                                )
                                .padding(8 * scale)
                            }
                        }
                        .frame(maxHeight: .infinity)

                        // Bottom deployment / alert strip.
                        if stage >= 4 {
                            HStack(spacing: 8 * scale) {
                                Circle().fill(Color(hex: 0x4ADE80)).frame(width: 6 * scale, height: 6 * scale)
                                if !compact {
                                    Text("us-west-2 · 12/12 replicas healthy")
                                        .font(.system(size: max(6, 8.5 * scale), weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.82))
                                    Spacer()
                                    Text("v2.14.0")
                                        .font(.system(size: max(6, 8 * scale), design: .monospaced))
                                        .foregroundStyle(Color(hex: 0x4ADE80))
                                } else {
                                    RoundedRectangle(cornerRadius: 2 * scale).fill(Color.white.opacity(0.35)).frame(height: 4 * scale)
                                }
                            }
                            .padding(.horizontal, 8 * scale)
                            .padding(.vertical, 5 * scale)
                            .background(RoundedRectangle(cornerRadius: 5 * scale).fill(Color(hex: 0x4ADE80).opacity(0.11)))
                        } else if stage == 3 {
                            HStack(spacing: 6 * scale) {
                                Circle().fill(Color(hex: 0xFBBF24)).frame(width: 5 * scale, height: 5 * scale)
                                if !compact {
                                    Text("Canary rollout 75% · verifying p95 tail")
                                        .font(.system(size: max(6, 8.5 * scale)))
                                        .foregroundStyle(Color(hex: 0xFBBF24))
                                } else {
                                    RoundedRectangle(cornerRadius: 2 * scale).fill(Color(hex: 0xFBBF24).opacity(0.5)).frame(height: 4 * scale)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8 * scale)
                            .padding(.vertical, 5 * scale)
                            .background(RoundedRectangle(cornerRadius: 5 * scale).fill(Color(hex: 0xFBBF24).opacity(0.12)))
                        }
                    }
                    .padding(11 * scale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .clipped()
    }

    private func pillBar(_ label: String, active: Bool, scale: CGFloat, accent: Color) -> some View {
        Group {
            if compact {
                RoundedRectangle(cornerRadius: 3 * scale)
                    .fill(active ? accent.opacity(0.35) : Color.white.opacity(0.12))
                    .frame(width: 14 * scale, height: 6 * scale)
            } else {
                Text(label)
                    .font(.system(size: max(6, 8 * scale), weight: .medium))
                    .foregroundStyle(active ? accent : Color.white.opacity(0.5))
                    .padding(.horizontal, 6 * scale)
                    .padding(.vertical, 2 * scale)
                    .background(Capsule().fill(active ? accent.opacity(0.16) : Color.white.opacity(0.06)))
            }
        }
    }

    private func kpiCard(label: String, value: String, delta: String?, accent: Color, sparkline: Bool, scale: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3 * scale) {
            if !compact {
                HStack(spacing: 4 * scale) {
                    Text(label)
                        .font(.system(size: max(6, 7.5 * scale), weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let delta {
                        Text(delta)
                            .font(.system(size: max(5.5, 7 * scale), weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
                Text(value)
                    .font(.system(size: max(7, 11.5 * scale), weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.95))
            } else {
                RoundedRectangle(cornerRadius: 1.5 * scale).fill(Color.white.opacity(0.25)).frame(width: 22 * scale, height: 3 * scale)
                RoundedRectangle(cornerRadius: 1.5 * scale).fill(accent.opacity(0.85)).frame(width: 30 * scale, height: 5 * scale)
            }
            if sparkline {
                Canvas { ctx, sz in
                    let pts: [CGFloat] = [0.7, 0.55, 0.62, 0.40, 0.45, 0.25, 0.18]
                    var p = Path()
                    for (i, v) in pts.enumerated() {
                        let x = sz.width * CGFloat(i) / CGFloat(pts.count - 1)
                        let y = sz.height * v
                        if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                        else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(p, with: .color(accent), lineWidth: max(0.8, 1.3 * scale))
                }
                .frame(height: 9 * scale)
            }
        }
        .padding(.horizontal, 7 * scale)
        .padding(.vertical, 6 * scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 5 * scale)
                .fill(Color(hex: 0x161820))
                .overlay(RoundedRectangle(cornerRadius: 5 * scale).strokeBorder(Color.white.opacity(0.08), lineWidth: max(0.5, 0.8 * scale)))
        )
    }

    private func chartCanvas(scale: CGFloat) -> some View {
        Canvas { ctx, sz in
            // Subtle horizontal gridlines.
            for g in 1...3 {
                let y = sz.height * CGFloat(g) / 4
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: sz.width, y: y))
                ctx.stroke(line, with: .color(Color.white.opacity(0.06)), lineWidth: max(0.5, 0.8 * scale))
            }

            let primary: [CGFloat] = stage >= 4
                ? [0.76, 0.68, 0.62, 0.52, 0.48, 0.36, 0.30, 0.24, 0.20]
                : [0.80, 0.72, 0.78, 0.60, 0.64, 0.52, 0.48, 0.44, 0.42]

            var strokePath = Path()
            var fillPath = Path()
            for (i, v) in primary.enumerated() {
                let x = sz.width * CGFloat(i) / CGFloat(primary.count - 1)
                let y = sz.height * v
                let pt = CGPoint(x: x, y: y)
                if i == 0 {
                    strokePath.move(to: pt)
                    fillPath.move(to: CGPoint(x: x, y: sz.height))
                    fillPath.addLine(to: pt)
                } else {
                    strokePath.addLine(to: pt)
                    fillPath.addLine(to: pt)
                }
            }
            fillPath.addLine(to: CGPoint(x: sz.width, y: sz.height))
            fillPath.closeSubpath()

            let mainColor = stage >= 4 ? Color(hex: 0x4ADE80) : Color(hex: 0x38BDF8)
            ctx.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [mainColor.opacity(stage >= 3 ? 0.28 : 0.14), mainColor.opacity(0.0)]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: sz.height)
                )
            )
            ctx.stroke(strokePath, with: .color(mainColor), style: StrokeStyle(lineWidth: max(1, 1.8 * scale), lineCap: .round, lineJoin: .round))

            if stage >= 4 {
                let secondary: [CGFloat] = [0.88, 0.84, 0.78, 0.70, 0.66, 0.58, 0.54, 0.48, 0.44]
                var p2 = Path()
                for (i, v) in secondary.enumerated() {
                    let x = sz.width * CGFloat(i) / CGFloat(secondary.count - 1)
                    let y = sz.height * v
                    if i == 0 { p2.move(to: CGPoint(x: x, y: y)) }
                    else { p2.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(p2, with: .color(Color(hex: 0x38BDF8).opacity(0.75)), style: StrokeStyle(lineWidth: max(0.8, 1.3 * scale), dash: [3 * scale, 2.5 * scale]))
            }
        }
    }
}

// MARK: - 1. Progress Reel (o2-reel)

/// SwarmProgressReelCard renders the o2-reel progress comparison card with
/// interactive before/after wipe slider and tick-marked frame scrubber.
struct SwarmProgressReelCard: View {
    var frames: [SwarmReelFrame]
    @Binding var selectedIndex: Int
    @State private var comparing: Bool
    @State private var splitFraction: CGFloat
    var onExpand: (() -> Void)? = nil
    @Environment(\.theme) private var theme

    init(
        frames: [SwarmReelFrame],
        selectedIndex: Binding<Int>,
        comparing: Bool = true,
        splitFraction: CGFloat = 0.52,
        onExpand: (() -> Void)? = nil
    ) {
        self.frames = frames
        _selectedIndex = selectedIndex
        _comparing = State(initialValue: comparing)
        _splitFraction = State(initialValue: splitFraction)
        self.onExpand = onExpand
    }

    private var clampedIndex: Int {
        min(max(0, selectedIndex), max(0, frames.count - 1))
    }

    private var current: SwarmReelFrame {
        frames[clampedIndex]
    }

    private var latest: SwarmReelFrame {
        frames[frames.count - 1]
    }

    private var isLatest: Bool {
        clampedIndex == frames.count - 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header: PROGRESS · timestamp · Compare toggle (o2-rh).
            HStack(spacing: 8) {
                Text("PROGRESS")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(theme.mutedForeground)
                Text(current.when)
                    .font(.ui(.xs))
                    .monospacedDigit()
                    .foregroundStyle(theme.mutedForeground)
                Spacer(minLength: 8)
                Button {
                    withMotion(Motion.snappy) { comparing.toggle() }
                } label: {
                    Text(comparing ? "Hide compare" : "Compare with now")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.tlSecondaryText)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(theme.secondary))
                }
                .buttonStyle(.pressable)
            }
            .padding(.bottom, 10)

            // 16:10 split-comparison stage (o2-rstage).
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let splitX = max(16, min(w - 16, w * splitFraction))

                ZStack(alignment: .topLeading) {
                    // Right / underlying layer: latest ("Now") frame.
                    SwarmMockAppFrame(stage: latest.stage)
                        .frame(width: w, height: h)

                    // Left / top layer: selected historical frame, clipped when comparing.
                    SwarmMockAppFrame(stage: current.stage)
                        .frame(width: w, height: h)
                        .mask(alignment: .leading) {
                            Rectangle()
                                .frame(width: comparing ? splitX : w, height: h)
                        }

                    // Vertical wipe bar (o2-rline).
                    if comparing {
                        Rectangle()
                            .fill(Color.white.opacity(0.92))
                            .frame(width: 2, height: h)
                            .shadow(color: .black.opacity(0.45), radius: 2)
                            .position(x: splitX, y: h / 2)

                        // Subtle drag handle on the wipe line.
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left")
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Color(hex: 0x09090B))
                        .frame(width: 24, height: 18)
                        .background(Capsule().fill(Color.white.opacity(0.94)))
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                        .position(x: splitX, y: h / 2)
                    }

                    // Top-left tag badge (o2-rtag): "3 / 5" or "Now".
                    Text(isLatest ? "Now" : "\(clampedIndex + 1) / \(frames.count)")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.72)))
                        .padding(8)

                    // Top-right expand button (o2-rexp).
                    Button { onExpand?() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.76)))
                    }
                    .buttonStyle(.pressable)
                    .help("Open full timeline")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(8)

                    // Bottom-right "Now" compare label so it never covers top-bar pills.
                    if comparing && !isLatest {
                        Text("Now")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.94))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.76)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(8)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            guard comparing, w > 0 else { return }
                            splitFraction = min(0.92, max(0.08, val.location.x / w))
                        }
                )
            }
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .hairline(radius: 8)

            // Caption + task completion meta (o2-rcap, o2-rmeta).
            Text(current.caption)
                .font(.ui(.sm, .medium))
                .foregroundStyle(theme.foreground)
                .lineLimit(1)
                .padding(.top, 10)

            Text("\(current.doneTasks) of \(current.totalTasks) tasks done")
                .font(.ui(.xs))
                .monospacedDigit()
                .foregroundStyle(theme.mutedForeground)
                .padding(.top, 2)

            // Tick-marked scrub slider (o2-rtrack, o2-rscrub).
            SwarmReelScrubber(count: frames.count, index: $selectedIndex)
                .padding(.top, 8)
        }
        .padding(.top, 12)
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
    }
}

/// SwarmReelScrubber is the tick-marked horizontal frame scrubber (o2-rtrack).
private struct SwarmReelScrubber: View {
    var count: Int
    @Binding var index: Int
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 6
            let usable = max(1, geo.size.width - pad * 2)
            let steps = max(1, count - 1)
            let thumbX = pad + usable * CGFloat(min(max(0, index), steps)) / CGFloat(steps)

            ZStack(alignment: .leading) {
                // Track line.
                Capsule()
                    .fill(theme.secondary)
                    .frame(height: 2)
                    .padding(.horizontal, pad)

                // Tick dots.
                ForEach(0..<count, id: \.self) { k in
                    let x = pad + usable * CGFloat(k) / CGFloat(steps)
                    Circle()
                        .fill(theme.tlFaint.opacity(k == index ? 0.0 : 0.72))
                        .frame(width: 6, height: 6)
                        .position(x: x, y: 12)
                }

                // Vertical pill thumb (12x20, radius 5, card ring).
                RoundedRectangle(cornerRadius: 5)
                    .fill(theme.foreground)
                    .frame(width: 12, height: 20)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(theme.card, lineWidth: 3)
                            .padding(-1.5)
                    )
                    .position(x: thumbX, y: 12)
                    .animation(Motion.snappy, value: index)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let frac = min(1, max(0, (val.location.x - pad) / usable))
                        let next = Int((frac * CGFloat(steps)).rounded())
                        if next != index { index = next }
                    }
            )
        }
        .frame(height: 24)
    }
}

/// SwarmCompactTimelineRail displays a compact vertical strip of all
/// captured 16:10 milestone thumbnails synced with the progress reel.
private struct SwarmCompactTimelineRail: View {
    var frames: [SwarmReelFrame]
    @Binding var selectedIndex: Int
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("TIMELINE")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(theme.mutedForeground)
                Spacer()
                Text("\(frames.count) frames")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(theme.tlFaint)
            }

            VStack(spacing: 6) {
                ForEach(Array(frames.enumerated()), id: \.element.id) { idx, frame in
                    let selected = idx == selectedIndex
                    Button {
                        withMotion(Motion.snappy) { selectedIndex = idx }
                    } label: {
                        HStack(spacing: 8) {
                            ZStack(alignment: .bottomLeading) {
                                SwarmMockAppFrame(stage: frame.stage, compact: true)
                                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                                    .frame(width: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .opacity(selected ? 1.0 : 0.65)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .strokeBorder(selected ? theme.foreground : theme.border, lineWidth: selected ? 1.75 : 1)
                                    )
                                Text(idx == frames.count - 1 ? "Now" : "\(idx + 1)")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.75)))
                                    .padding(2.5)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text("#\(frame.seq) · \(frame.doneTasks)/\(frame.totalTasks)")
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular, design: .monospaced))
                                    .foregroundStyle(selected ? theme.foreground : theme.mutedForeground)
                                    .lineLimit(1)
                                Text(frame.when.replacingOccurrences(of: "Mon, ", with: ""))
                                    .font(.system(size: 10.5))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.tlFaint)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(5)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(selected ? theme.tlFill : .clear)
                        )
                    }
                    .buttonStyle(.pressable)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
    }
}

private struct SwarmProgressReelPreview: View {
    @State private var selected = 2

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SwarmProgressReelCard(frames: sampleReelFrames, selectedIndex: $selected, comparing: true, splitFraction: 0.52)
                .frame(width: 416)
            SwarmCompactTimelineRail(frames: sampleReelFrames, selectedIndex: $selected)
                .frame(maxWidth: .infinity, maxHeight: 374)
        }
    }
}

// MARK: - 2. Timeline Viewer Lightbox (o2-tv)

/// SwarmTimelineViewer is the dark full-screen o2-tv timeline lightbox
/// viewer with position counter, arrow navigation, caption, and bottom
/// 16:10 filmstrip thumbnails. Always dark, matching swarm_board/hive.css.
struct SwarmTimelineViewer: View {
    var frames: [SwarmReelFrame]
    @State private var index: Int
    @State private var zoomed = false
    var onClose: (() -> Void)? = nil

    init(frames: [SwarmReelFrame], initialIndex: Int = 2, onClose: (() -> Void)? = nil) {
        self.frames = frames
        _index = State(initialValue: min(max(0, initialIndex), max(0, frames.count - 1)))
        self.onClose = onClose
    }

    private var current: SwarmReelFrame { frames[index] }
    private var isLast: Bool { index == frames.count - 1 }
    private var fg: Color { Color(hex: 0xF1F3F4) }
    private var mutedFg: Color { Color(hex: 0xF1F3F4).opacity(0.66) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header bar (o2-tvh).
            HStack(spacing: 10) {
                Text("Progress")
                    .font(.ui(.sm, .semibold))
                    .foregroundStyle(fg)
                Text(isLast ? "Now · \(index + 1) / \(frames.count)" : "\(index + 1) / \(frames.count)")
                    .font(.ui(.xs))
                    .monospacedDigit()
                    .foregroundStyle(mutedFg)
                Text(current.when)
                    .font(.ui(.xs))
                    .monospacedDigit()
                    .foregroundStyle(mutedFg)
                Spacer()
                Button { onClose?() } label: {
                    Text("✕")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(fg.opacity(0.8))
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("Close")
            }
            .frame(height: 28)

            // Framed stage with < > nav arrows (o2-tvstage).
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hex: 0x07080A))

                SwarmMockAppFrame(stage: current.stage)
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .scaleEffect(zoomed ? 1.18 : 1.0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
                    .padding(.horizontal, 44)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withMotion(Motion.smooth) { zoomed.toggle() }
                    }

                // Prev / Next nav arrows (o2-tvnav).
                HStack {
                    Button {
                        withMotion(Motion.snappy) {
                            index = max(0, index - 1)
                            zoomed = false
                        }
                    } label: {
                        Text("‹")
                            .font(.system(size: 26, weight: .regular))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 48)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.6)))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    }
                    .buttonStyle(.pressable)
                    .opacity(index > 0 ? 1 : 0)
                    .disabled(index == 0)

                    Spacer()

                    Button {
                        withMotion(Motion.snappy) {
                            index = min(frames.count - 1, index + 1)
                            zoomed = false
                        }
                    } label: {
                        Text("›")
                            .font(.system(size: 26, weight: .regular))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 48)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.6)))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    }
                    .buttonStyle(.pressable)
                    .opacity(index < frames.count - 1 ? 1 : 0)
                    .disabled(index == frames.count - 1)
                }
                .padding(.horizontal, 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Caption and task count (o2-tvtext).
            VStack(alignment: .leading, spacing: 2) {
                Text(current.caption)
                    .font(.ui(.sm, .medium))
                    .foregroundStyle(fg)
                    .lineLimit(1)
                Text("\(current.doneTasks) of \(current.totalTasks) tasks done")
                    .font(.ui(.xs))
                    .monospacedDigit()
                    .foregroundStyle(mutedFg)
            }

            // Bottom 16:10 filmstrip thumbnails with active white ring (o2-tvstrip).
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ForEach(Array(frames.enumerated()), id: \.element.id) { k, frame in
                    let on = k == index
                    Button {
                        withMotion(Motion.snappy) {
                            index = k
                            zoomed = false
                        }
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            SwarmMockAppFrame(stage: frame.stage, compact: true)
                                .aspectRatio(16.0 / 10.0, contentMode: .fit)
                                .frame(width: 104, height: 65)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .opacity(on ? 1.0 : 0.55)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .strokeBorder(on ? Color.white : Color.white.opacity(0.14), lineWidth: on ? 2 : 1)
                                )
                            Text("\(k + 1)")
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.75)))
                                .padding(4)
                        }
                    }
                    .buttonStyle(.pressable)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 640, height: 480, alignment: .topLeading)
        .background(Color(hex: 0x0B0C0E))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - 3. Narrator Overview Chrome: Stall & Alerts

/// SwarmNarratorState represents the narrator status badge states in ov-status.
enum SwarmNarratorState: String, CaseIterable, Hashable {
    case updating = "updating"
    case pausedQuota = "paused: quota"
    case stale = "stale"
}

/// SwarmSystemAlert represents a red error or amber quota/stuck strip in ov-system.
struct SwarmSystemAlert: Identifiable, Hashable {
    enum Kind { case error, quota, stuck }
    var id: String
    var kind: Kind
    var text: String
    var canOpen: Bool = true
}

/// SwarmStallAlertsView renders the Narrator Overview chrome: ov-status
/// narrator badges, ov-system error/quota/stuck strips, o2-stall yellow
/// stall banner with clickable @monitor #18 tag, ov-label + plain view
/// toggle, and ov-footer with coordinator link and feedback ack.
struct SwarmStallAlertsView: View {
    @State private var narratorState: SwarmNarratorState = .pausedQuota
    @State private var plainMode = true
    @State private var jumpedTarget: String? = nil
    @Environment(\.theme) private var theme

    private let alerts: [SwarmSystemAlert] = [
        SwarmSystemAlert(id: "err", kind: .error, text: "@worker-2 hit an error — swiftc exited with status 1"),
        SwarmSystemAlert(id: "quota", kind: .quota, text: "@narrator ran out of quota (resets in 14m)"),
        SwarmSystemAlert(id: "stuck", kind: .stuck, text: "@verifier looks stuck for 6m 12s"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // 1. ov-status: narrator identity + badge states + freshness.
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Text("◉")
                        .font(.system(size: 11))
                        .foregroundStyle(narratorState == .updating ? theme.tlSuccess : theme.tlWarning)
                    Text("narrator")
                        .font(.ui(.xs, .medium))
                        .foregroundStyle(theme.foreground)
                }

                // All three narrator badge states shown inline as interactive pills.
                ForEach(SwarmNarratorState.allCases, id: \.self) { st in
                    let active = st == narratorState || (narratorState == .pausedQuota && st == .stale)
                    Button {
                        withMotion(Motion.snappy) { narratorState = st }
                    } label: {
                        narratorBadge(st, emphasized: active)
                    }
                    .buttonStyle(.pressable)
                }

                Spacer(minLength: 4)

                Text("read #28 · updated 2m ago")
                    .font(.ui(.xs))
                    .monospacedDigit()
                    .foregroundStyle(theme.mutedForeground)
            }
            .frame(minHeight: 24)

            // 2. ov-system: red error + amber quota/stuck strips with Open action.
            VStack(spacing: 4) {
                ForEach(alerts) { alert in
                    let isError = alert.kind == .error
                    let accent = isError ? theme.tlError : theme.tlWarning
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(accent)
                        Text(systemPrefix(alert.text))
                            .font(.ui(.sm))
                            .foregroundStyle(theme.foreground)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 6)
                        if alert.canOpen {
                            Button {
                                withMotion(Motion.snappy) { jumpedTarget = alert.id }
                            } label: {
                                Text("Open")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.mutedForeground)
                                    .padding(.horizontal, 7)
                                    .frame(height: 22)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(theme.tlHover))
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.leading, 10)
                    .padding(.trailing, 8)
                    .background(RoundedRectangle(cornerRadius: 6).fill(accent.opacity(theme.isDark ? 0.14 : 0.12)))
                }
            }

            // 3. o2-stall: yellow stall banner with clickable @monitor #18 tag.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(theme.tlWarning)
                        .frame(width: 8, height: 8)
                    Text("Swarm stalled — no agents working")
                        .font(.ui(.sm, .semibold))
                        .foregroundStyle(theme.foreground)
                    Button {
                        withMotion(Motion.snappy) { jumpedTarget = "#18" }
                    } label: {
                        Text("@monitor #18")
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(theme.tlWarning)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(theme.tlWarning.opacity(0.18)))
                    }
                    .buttonStyle(.pressable)
                    Spacer(minLength: 0)
                }

                Text("@coordinator: all 3 workers are parked waiting on review of #15 and #17; unblock or assign the next slice.")
                    .font(.ui(.xs))
                    .foregroundStyle(theme.tlSecondaryText)
                    .lineSpacing(2)
                    .padding(.leading, 15)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.card)
                    .overlay(RoundedRectangle(cornerRadius: 10).fill(theme.tlWarning.opacity(0.10)))
            )
            .hairline(radius: 10, color: theme.tlWarning.opacity(0.45))

            // 4. ov-label + connected ov-plain frame container.
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(plainMode ? "overview · from the narrator’s notes" : "narrator’s page · AI-generated")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.mutedForeground)
                    Spacer()
                    Button {
                        withMotion(Motion.snappy) { plainMode.toggle() }
                    } label: {
                        Text(plainMode ? "Plain view" : "Narrator’s page")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.tlSecondaryText)
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                            .background(RoundedRectangle(cornerRadius: 5).fill(theme.tlFill))
                    }
                    .buttonStyle(.pressable)
                }
                .padding(.vertical, 3)
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .background(theme.card.opacity(0.6))

                Separator()

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("AgentUI Swarm views · 2 of 3 slices blocked on quota & build fix")
                            .font(.ui(.sm, .semibold))
                            .foregroundStyle(theme.foreground)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("Phase 2 / 3")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(theme.mutedForeground)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(theme.tlFill))
                    }
                    HStack(spacing: 6) {
                        Text("WORKSTREAMS")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.4)
                            .foregroundStyle(theme.mutedForeground)
                        Text("·")
                            .foregroundStyle(theme.tlFaint)
                        Text("BLOCKED")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.tlError)
                        Text("Swarm.swift compile fix")
                            .font(.ui(.xs))
                            .foregroundStyle(theme.tlSecondaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        seqPill("#15")
                        seqPill("#18")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.background)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .hairline(radius: Theme.radius, color: theme.foreground.opacity(0.12))

            // 5. ov-footer: hint + Open coordinator chat + feedback ack.
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.tlWarning)
                    Text("Want this view different? Tell the coordinator.")
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                    Button {
                        withMotion(Motion.snappy) { jumpedTarget = "coordinator" }
                    } label: {
                        Text("Open coordinator chat")
                            .font(.ui(.xs, .medium))
                            .foregroundStyle(theme.tlInfo)
                    }
                    .buttonStyle(.pressable)
                    Spacer(minLength: 0)
                }

                HStack(spacing: 6) {
                    Text("Last change: “Pinned build error and grouped stalled workers under Alerts”")
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    seqPill("#26")
                }
            }
            .padding(.top, 2)
        }
    }

    private func narratorBadge(_ st: SwarmNarratorState, emphasized: Bool) -> some View {
        let isWarn = st != .updating
        let fg: Color = isWarn ? theme.tlWarning : theme.tlSuccess
        let bg: Color = isWarn ? theme.tlWarning.opacity(emphasized ? 0.16 : 0.08) : theme.tlFill
        return Text(st.rawValue)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(fg.opacity(emphasized ? 1.0 : 0.65))
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(Capsule().fill(bg))
            .overlay(
                Capsule().strokeBorder(emphasized ? fg.opacity(0.35) : .clear, lineWidth: 1)
            )
    }

    private func seqPill(_ seq: String) -> some View {
        Text(seq)
            .font(.code(.xs, .medium))
            .foregroundStyle(theme.tlSecondaryText)
            .padding(.horizontal, 5)
            .frame(height: 18)
            .background(RoundedRectangle(cornerRadius: 4).fill(theme.tlFill))
    }

    private func systemPrefix(_ text: String) -> AttributedString {
        var prefix = AttributedString("system: ")
        prefix.font = .ui(.sm, .semibold)
        var body = AttributedString(text)
        body.font = .ui(.sm)
        return prefix + body
    }
}

// MARK: - 4. Large Hive (19-Thread Multi-Ring Honeycomb, tiny mode)

enum SwarmLargeHiveCellState: Hashable {
    case working, waiting, stuck, done

    var label: String {
        switch self {
        case .working: "Working"
        case .waiting: "Waiting"
        case .stuck: "Stuck"
        case .done: "Done"
        }
    }
}

struct SwarmLargeHiveThread: Identifiable, Hashable {
    var id: Int
    var title: String
    var state: SwarmLargeHiveCellState
    var done: Int
    var total: Int
    var bee: String
    var detail: String
}

/// 19 threads: 5 working, 2 waiting, 1 stuck, 11 done (matching hive.js tiny mode).
private let sampleLargeHiveThreads: [SwarmLargeHiveThread] = [
    // Ring 1 (6 threads around central coordinator hub)
    SwarmLargeHiveThread(id: 0, title: "Auth token refresh", state: .stuck, done: 1, total: 3, bee: "auth-fix", detail: "TestRefreshRace fails on nil mutex"),
    SwarmLargeHiveThread(id: 1, title: "Streaming parser", state: .working, done: 2, total: 3, bee: "parser", detail: "Benchmarking zero-copy chunk scan"),
    SwarmLargeHiveThread(id: 2, title: "Graph GIF export", state: .waiting, done: 2, total: 3, bee: "gif-enc", detail: "Waiting on @coordinator palette decision"),
    SwarmLargeHiveThread(id: 3, title: "SwiftUI previews", state: .working, done: 3, total: 4, bee: "ui-kit", detail: "Rendering dark & light snapshots"),
    SwarmLargeHiveThread(id: 4, title: "Hive layout math", state: .done, done: 4, total: 4, bee: "geo-1", detail: "Ring spiral & zoom clamped cleanly"),
    SwarmLargeHiveThread(id: 5, title: "Board feed index", state: .working, done: 2, total: 3, bee: "indexer", detail: "Wiring incremental seq append"),
    // Ring 2 (12 threads)
    SwarmLargeHiveThread(id: 6, title: "Schema validator", state: .done, done: 3, total: 3, bee: "schema", detail: "All view.json bounds verified"),
    SwarmLargeHiveThread(id: 7, title: "Channel routing", state: .working, done: 1, total: 2, bee: "router", detail: "Testing @#channel archived filter"),
    SwarmLargeHiveThread(id: 8, title: "Stall monitor", state: .done, done: 2, total: 2, bee: "watch", detail: "Timer backoff verified"),
    SwarmLargeHiveThread(id: 9, title: "Theme sync bridge", state: .done, done: 3, total: 3, bee: "tokens", detail: "Light/dark luminance switch passing"),
    SwarmLargeHiveThread(id: 10, title: "Quota fallback", state: .waiting, done: 1, total: 2, bee: "quota-1", detail: "Waiting on @coordinator model pick"),
    SwarmLargeHiveThread(id: 11, title: "Replay scrubber", state: .done, done: 3, total: 3, bee: "replay", detail: "Even & real-time pacing verified"),
    SwarmLargeHiveThread(id: 12, title: "Keyboard nav", state: .done, done: 2, total: 2, bee: "a11y", detail: "Arrow keys & Esc dismiss passing"),
    SwarmLargeHiveThread(id: 13, title: "History paging", state: .working, done: 2, total: 3, bee: "pager", detail: "Coalescing concurrent tail fetches"),
    SwarmLargeHiveThread(id: 14, title: "Bee sprite cache", state: .done, done: 2, total: 2, bee: "sprites", detail: "Offscreen blit cache landed"),
    SwarmLargeHiveThread(id: 15, title: "Narrator sandbox", state: .done, done: 4, total: 4, bee: "csp-1", detail: "Strict srcdoc CSP locked down"),
    SwarmLargeHiveThread(id: 16, title: "Raw file viewer", state: .done, done: 2, total: 2, bee: "raw-ui", detail: "RTL path truncation & copy wired"),
    SwarmLargeHiveThread(id: 17, title: "Member search", state: .done, done: 2, total: 2, bee: "search", detail: "Instant haystack filter verified"),
    // 19th thread (crown slot of Ring 3 so count = 19 and geometry stays symmetric)
    SwarmLargeHiveThread(id: 18, title: "Release checklist", state: .done, done: 3, total: 3, bee: "release", detail: "All CI gates green"),
]

/// SwarmLargeHiveView renders the hive.js tiny-mode 19-thread multi-ring
/// honeycomb map with state tints, summary bar, zoom controls, legend,
/// and an interactive selected-thread card.
struct SwarmLargeHiveView: View {
    var threads: [SwarmLargeHiveThread] = sampleLargeHiveThreads
    @State private var selectedID: Int = 0
    @State private var zoomLevel: CGFloat = 1.0
    @Environment(\.theme) private var theme

    private let kSqrt3Over2: CGFloat = sqrt(3.0) / 2.0

    /// Axial coordinates matching hive.js `hiveSlots(n)` ring-by-ring spiral.
    private var slots: [(Int, Int)] {
        let dirs = [(1, 0), (0, 1), (-1, 1), (-1, 0), (0, -1), (1, -1)]
        var out: [(Int, Int)] = []
        var k = 1
        while out.count < threads.count {
            var q = 0, r = -k
            for (dq, dr) in dirs {
                for _ in 0..<k {
                    out.append((q, r))
                    q += dq
                    r += dr
                }
            }
            k += 1
        }
        return Array(out.prefix(threads.count))
    }

    private var workingCount: Int { threads.filter { $0.state == .working }.count }
    private var waitingCount: Int { threads.filter { $0.state == .waiting }.count }
    private var stuckCount: Int { threads.filter { $0.state == .stuck }.count }
    private var doneCount: Int { threads.filter { $0.state == .done }.count }

    private var selectedThread: SwarmLargeHiveThread {
        threads.first { $0.id == selectedID } ?? threads[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top bar: summary totals (hv-sum) + zoom controls (hv-zoom).
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 11) {
                    HStack(spacing: 3) {
                        Text("\(threads.count)")
                            .font(.ui(.sm, .semibold))
                            .foregroundStyle(theme.foreground)
                        Text("threads")
                            .font(.ui(.sm))
                            .foregroundStyle(theme.foreground)
                    }

                    summaryDot(count: workingCount, label: "working", color: theme.tlInfo)
                    summaryDot(count: waitingCount, label: "waiting", color: theme.tlWarning)
                    summaryDot(count: stuckCount, label: "stuck", color: theme.tlError)
                    summaryDot(count: doneCount, label: "done", color: theme.tlSuccess)
                }
                .monospacedDigit()
                .lineLimit(1)

                Spacer(minLength: 4)

                // Zoom controls: - + fit.
                HStack(spacing: 2) {
                    zoomButton(systemImage: "minus", disabled: zoomLevel <= 1.01) {
                        withMotion(Motion.snappy) { zoomLevel = max(1.0, zoomLevel / 1.25) }
                    }
                    zoomButton(systemImage: "plus", disabled: zoomLevel >= 1.5) {
                        withMotion(Motion.snappy) { zoomLevel = min(1.5, zoomLevel * 1.25) }
                    }
                    zoomButton(systemImage: "viewfinder", disabled: zoomLevel <= 1.01) {
                        withMotion(Motion.snappy) { zoomLevel = 1.0 }
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.tlFill))
            }

            // Middle: honeycomb canvas on the left + selected thread hv-card on the right.
            HStack(alignment: .top, spacing: 12) {
                honeycombStage
                    .frame(width: 356, height: 354)
                    .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card.opacity(theme.isDark ? 0.55 : 0.7)))
                    .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.08))

                selectedThreadCard
                    .frame(maxWidth: .infinity, minHeight: 354, maxHeight: 354, alignment: .topLeading)
            }

            // Bottom legend (hv-key, including tiny-mode state swatches).
            HStack(spacing: 14) {
                legendLine(color: theme.tlSuccess, dashed: false, arrow: false, label: "Tasks done")
                legendLine(color: theme.tlInfo.opacity(0.8), dashed: false, arrow: false, label: "Message sent")
                legendLine(color: theme.tlWarning, dashed: true, arrow: true, label: "Waiting on")
                Spacer(minLength: 4)
                legendSwatch(color: cellFill(.working), stroke: theme.tlInfo.opacity(0.45), label: "Working")
                legendSwatch(color: cellFill(.waiting), stroke: theme.tlWarning.opacity(0.5), label: "Waiting")
                legendSwatch(color: cellFill(.stuck), stroke: theme.tlError.opacity(0.5), label: "Stuck")
                legendSwatch(color: cellFill(.done), stroke: theme.tlSuccess.opacity(0.45), label: "Done")
            }
            .font(.system(size: 11))
            .foregroundStyle(theme.mutedForeground)
        }
    }

    private var honeycombStage: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let allSlots = slots
            let ux: (Int) -> CGFloat = { 1.5 * CGFloat($0) }
            let uy: (Int, Int) -> CGFloat = { 2 * kSqrt3Over2 * (CGFloat($1) + CGFloat($0) / 2.0) }

            let xs: [CGFloat] = [0] + allSlots.map { ux($0.0) }
            let ys: [CGFloat] = [0] + allSlots.map { uy($0.0, $0.1) }
            let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
            let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
            let spanX = maxX - minX + 2.2
            let spanY = maxY - minY + 2.2 * kSqrt3Over2

            let baseG = min((w - 18) / spanX, (h - 18) / spanY)
            let g = baseG * zoomLevel
            let gap: CGFloat = 3.5
            let hexR = max(14, g - gap / 2)

            let ox = w / 2 - (minX + maxX) / 2 * g
            let oy = h / 2 - (minY + maxY) / 2 * g
            let hubCenter = CGPoint(x: ox, y: oy)

            let centers: [CGPoint] = allSlots.map { q, r in
                CGPoint(x: ox + ux(q) * g, y: oy + uy(q, r) * g)
            }

            ZStack {
                // Hexagons, progress borders, selection ring, and live beam / wait lines.
                Canvas { ctx, _ in
                    // Central coordinator hub cell.
                    let hubPath = hexPath(center: hubCenter, radius: hexR, startDeg: 0)
                    ctx.fill(hubPath, with: .color(theme.card))
                    ctx.stroke(hubPath, with: .color(theme.mutedForeground.opacity(0.85)), lineWidth: 1.5)
                    let totalDone = threads.reduce(0) { $0 + $1.done }
                    let totalTasks = max(1, threads.reduce(0) { $0 + $1.total })
                    let hubProg = hexPath(center: hubCenter, radius: hexR - 2.2, startDeg: -120)
                    ctx.stroke(
                        hubProg.trimmedPath(from: 0, to: CGFloat(totalDone) / CGFloat(totalTasks)),
                        with: .color(theme.tlSuccess),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )

                    // 19 thread cells.
                    for (idx, t) in threads.enumerated() {
                        let c = centers[idx]
                        let path = hexPath(center: c, radius: hexR, startDeg: 0)
                        ctx.fill(path, with: .color(cellFill(t.state)))
                        ctx.stroke(path, with: .color(theme.border), lineWidth: 1)

                        let frac = t.total > 0 ? CGFloat(t.done) / CGFloat(t.total) : 0
                        if frac > 0 && frac < 1 {
                            let prog = hexPath(center: c, radius: hexR - 2.0, startDeg: -120)
                            ctx.stroke(
                                prog.trimmedPath(from: 0, to: frac),
                                with: .color(theme.tlSuccess),
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                            )
                        }
                    }

                    // Active message beam from hub -> working thread #3 ("SwiftUI previews").
                    if centers.count > 3 {
                        drawCurvedBeam(ctx: ctx, from: hubCenter, to: centers[3], color: theme.tlInfo)
                    }
                    // Dashed amber waiting arrow from waiting thread #2 -> hub.
                    if centers.count > 2 {
                        drawWaitingArrow(ctx: ctx, from: centers[2], to: hubCenter, color: theme.tlWarning)
                    }

                    // Selected cell outer ring (hv-selring).
                    if selectedID >= 0 && selectedID < centers.count {
                        let selPath = hexPath(center: centers[selectedID], radius: hexR + 1.6, startDeg: 0)
                        ctx.stroke(selPath, with: .color(theme.tlInfo), style: StrokeStyle(lineWidth: 2.3, lineJoin: .round))
                    }
                }

                // Coordinator queen bee in the center hub.
                TimelineBeeSprite(name: "coordinator", working: true, cellSize: 1.15)
                    .position(hubCenter)
                    .allowsHitTesting(false)

                // Tiny 1x bees centered on stuck, waiting, and working cells (matching hive.js tiny mode).
                ForEach(Array(threads.enumerated()), id: \.element.id) { idx, t in
                    let c = centers[idx]
                    ZStack {
                        Color.clear
                            .frame(width: hexR * 1.65, height: hexR * 1.55)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withMotion(Motion.snappy) { selectedID = t.id }
                            }

                        if t.state != .done {
                            ZStack(alignment: .topTrailing) {
                                TimelineBeeSprite(name: t.bee, working: t.state == .working, cellSize: 0.95)
                                if t.state == .stuck || t.state == .waiting {
                                    Circle()
                                        .fill(t.state == .stuck ? theme.tlError : theme.tlWarning)
                                        .frame(width: 6, height: 6)
                                        .overlay(Circle().stroke(theme.card, lineWidth: 1))
                                        .offset(x: 2, y: -2)
                                }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .position(c)
                }
            }
            .clipped()
        }
    }

    private var selectedThreadCard: some View {
        let t = selectedThread
        let stateColor: Color = {
            switch t.state {
            case .working: theme.tlInfo
            case .waiting: theme.tlWarning
            case .stuck: theme.tlError
            case .done: theme.tlSuccess
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title)
                        .font(.ui(.base, .semibold))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(2)
                    Text("\(t.done) of \(t.total) tasks done")
                        .font(.ui(.xs))
                        .monospacedDigit()
                        .foregroundStyle(theme.mutedForeground)
                }
                Spacer(minLength: 4)
                Text(t.state.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(stateColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(stateColor.opacity(0.15)))
            }

            Separator()

            // Assigned worker row (hv-row).
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(theme.tlFill)
                        .frame(width: 44, height: 36)
                        .hairline(radius: 8)
                    TimelineBeeSprite(name: t.bee, working: t.state == .working, cellSize: 1.5)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("@\(t.bee)")
                        .font(.ui(.sm, .semibold))
                        .foregroundStyle(theme.foreground)
                    Text(t.detail)
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Separator()

            // Quick ring breakdown for all 19 threads.
            VStack(alignment: .leading, spacing: 7) {
                Text("RING OVERVIEW")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(theme.mutedForeground)

                ringRow("Hub", "Coordinator · 41/51 done", theme.mutedForeground)
                ringRow("Ring 1", "6 cells · 1 stuck, 3 active", theme.tlError)
                ringRow("Ring 2", "12 cells · 1 waiting, 9 done", theme.tlWarning)
                ringRow("Ring 3", "1 cell · Release checklist", theme.tlSuccess)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Image(systemName: "hand.tap")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.tlFaint)
                Text("Click any cell to inspect")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.tlFaint)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
    }

    private func ringRow(_ ring: String, _ desc: String, _ dot: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(ring)
                .font(.ui(.xs, .medium))
                .foregroundStyle(theme.foreground)
                .frame(width: 40, alignment: .leading)
            Text(desc)
                .font(.system(size: 11))
                .foregroundStyle(theme.mutedForeground)
                .lineLimit(1)
        }
    }

    private func cellFill(_ state: SwarmLargeHiveCellState) -> Color {
        switch state {
        case .working: theme.card.mix(with: theme.tlInfo, by: theme.isDark ? 0.24 : 0.22)
        case .waiting: theme.card.mix(with: theme.tlWarning, by: theme.isDark ? 0.34 : 0.32)
        case .stuck:   theme.card.mix(with: theme.tlError, by: theme.isDark ? 0.30 : 0.28)
        case .done:    theme.card.mix(with: theme.tlSuccess, by: theme.isDark ? 0.26 : 0.24)
        }
    }

    private func hexPath(center: CGPoint, radius: CGFloat, startDeg: Double) -> Path {
        var p = Path()
        for k in 0..<6 {
            let a = (startDeg + Double(k) * 60.0) * .pi / 180.0
            let pt = CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a))
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    private func drawCurvedBeam(ctx: GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(1, hypot(dx, dy))
        let vx = dx / len, vy = dy / len
        let p1 = CGPoint(x: a.x + vx * 14, y: a.y + vy * 14)
        let p2 = CGPoint(x: b.x - vx * 14, y: b.y - vy * 14)
        let ctrl = CGPoint(x: (p1.x + p2.x) / 2 - vy * 10, y: (p1.y + p2.y) / 2 + vx * 10)
        var path = Path()
        path.move(to: p1)
        path.addQuadCurve(to: p2, control: ctrl)
        ctx.stroke(path, with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        ctx.fill(Path(ellipseIn: CGRect(x: p2.x - 2.6, y: p2.y - 2.6, width: 5.2, height: 5.2)), with: .color(color))
    }

    private func drawWaitingArrow(ctx: GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(1, hypot(dx, dy))
        let vx = dx / len, vy = dy / len
        let p1 = CGPoint(x: a.x + vx * 14, y: a.y + vy * 14)
        let p2 = CGPoint(x: b.x - vx * 15, y: b.y - vy * 15)
        let ctrl = CGPoint(x: (p1.x + p2.x) / 2 - vy * 10, y: (p1.y + p2.y) / 2 + vx * 10)
        var path = Path()
        path.move(to: p1)
        path.addQuadCurve(to: p2, control: ctrl)
        ctx.stroke(path, with: .color(color.opacity(0.75)), style: StrokeStyle(lineWidth: 1.6, dash: [4, 3]))
        // Small arrowhead at p2.
        let tdx = p2.x - ctrl.x, tdy = p2.y - ctrl.y
        let tlen = max(1, hypot(tdx, tdy))
        let tx = tdx / tlen, ty = tdy / tlen
        let bx = p2.x - tx * 7, by = p2.y - ty * 7
        var head = Path()
        head.move(to: p2)
        head.addLine(to: CGPoint(x: bx - ty * 3.2, y: by + tx * 3.2))
        head.addLine(to: CGPoint(x: bx + ty * 3.2, y: by - tx * 3.2))
        head.closeSubpath()
        ctx.fill(head, with: .color(color.opacity(0.85)))
    }

    private func summaryDot(count: Int, label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text("\(count) \(label)")
                .font(.ui(.xs))
                .foregroundStyle(theme.foreground)
        }
    }

    private func zoomButton(systemImage: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(disabled ? theme.tlFaint : theme.foreground)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.pressable)
        .disabled(disabled)
    }

    private func legendLine(color: Color, dashed: Bool, arrow: Bool, label: String) -> some View {
        HStack(spacing: 5) {
            Canvas { ctx, sz in
                var p = Path()
                p.move(to: CGPoint(x: 0, y: sz.height / 2))
                p.addLine(to: CGPoint(x: arrow ? sz.width - 5 : sz.width, y: sz.height / 2))
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.8, dash: dashed ? [3, 2.5] : []))
                if arrow {
                    var h = Path()
                    h.move(to: CGPoint(x: sz.width, y: sz.height / 2))
                    h.addLine(to: CGPoint(x: sz.width - 5, y: 1.5))
                    h.addLine(to: CGPoint(x: sz.width - 5, y: sz.height - 1.5))
                    h.closeSubpath()
                    ctx.fill(h, with: .color(color))
                }
            }
            .frame(width: 16, height: 8)
            Text(label)
        }
    }

    private func legendSwatch(color: Color, stroke: Color, label: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(stroke, lineWidth: 0.8))
                .frame(width: 10, height: 10)
            Text(label)
        }
    }
}

// MARK: - 5. Empty & Loading States

/// SwarmEmptyStateCard is the swarm-empty-state view: 3-node dashed
/// triangle icon, title, /swarm inline code hint, and pulsing live dot.
struct SwarmEmptyStateCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)

            // 3-node dashed triangle icon (56x56, matching index.html SVG).
            Canvas { ctx, sz in
                let sx = sz.width / 96.0
                let sy = sz.height / 96.0
                let top = CGPoint(x: 48 * sx, y: 26 * sy)
                let left = CGPoint(x: 25 * sx, y: 66 * sy)
                let right = CGPoint(x: 71 * sx, y: 66 * sy)

                var links = Path()
                links.move(to: top); links.addLine(to: left)
                links.move(to: top); links.addLine(to: right)
                links.move(to: left); links.addLine(to: right)
                ctx.stroke(
                    links,
                    with: .color(theme.tlFaint),
                    style: StrokeStyle(lineWidth: 2 * sx, lineCap: .round, dash: [3 * sx, 4 * sx])
                )

                for (pt, r) in [(top, 9.0), (left, 8.0), (right, 8.0)] {
                    let rect = CGRect(x: pt.x - r * sx, y: pt.y - r * sy, width: r * 2 * sx, height: r * 2 * sy)
                    let circle = Path(ellipseIn: rect)
                    ctx.fill(circle, with: .color(theme.card))
                    ctx.stroke(circle, with: .color(theme.tlFaint), lineWidth: 2 * sx)
                }
            }
            .frame(width: 56, height: 56)
            .padding(.bottom, 6)

            Text("No swarm in this conversation")
                .font(.ui(.base, .semibold))
                .foregroundStyle(theme.foreground)
                .multilineTextAlignment(.center)

            Text(emptyBodyText)
                .font(.ui(.sm))
                .foregroundStyle(theme.mutedForeground)
                .multilineTextAlignment(.center)
                .lineSpacing(2.5)
                .frame(maxWidth: 244)

            // Pulsing "Watching for a swarm" hint.
            HStack(spacing: 8) {
                TimelineView(.animation(paused: reduceMotion)) { tl in
                    let phase = reduceMotion ? 0.35
                        : (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4)) / 2.4
                    let pingScale = 1.0 + min(1.0, phase / 0.7) * 1.6
                    let pingOpacity = phase < 0.7 ? (1.0 - phase / 0.7) * 0.55 : 0.0
                    ZStack {
                        Circle()
                            .fill(theme.tlFaint.opacity(pingOpacity))
                            .frame(width: 6, height: 6)
                            .scaleEffect(pingScale)
                        Circle()
                            .fill(theme.tlFaint)
                            .frame(width: 6, height: 6)
                    }
                    .frame(width: 12, height: 12)
                }
                Text("Watching for a swarm")
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
            }
            .padding(.top, 10)

            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
    }

    private var emptyBodyText: AttributedString {
        let a = AttributedString("Swarms started here appear automatically with their board, members, and graph. Start one with\u{00A0}")
        var cmd = AttributedString("\u{00A0}/\u{2060}swarm\u{00A0}")
        cmd.font = .code(.xs, .medium)
        cmd.foregroundColor = theme.foreground
        cmd.backgroundColor = theme.tlFill
        let tail = AttributedString(".")
        return a + cmd + tail
    }
}

/// SwarmLoadingSkeletonCard is the swarm-loading shimmer skeleton matching
/// index.html lines 20-34 and styles.css lines 703-717.
struct SwarmLoadingSkeletonCard: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { tl in
            let phase = reduceMotion ? 0.5
                : (tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5)) / 1.5

            VStack(alignment: .leading, spacing: 0) {
                // Header skeleton.
                VStack(alignment: .leading, spacing: 8) {
                    skelBar(widthFraction: 0.52, height: 12, phase: phase)
                    skelBar(widthFraction: 0.32, height: 10, phase: phase)
                }

                // Tab bar skeleton.
                HStack(spacing: 16) {
                    ForEach(0..<4, id: \.self) { _ in
                        skelBarFixed(width: 44, height: 11, phase: phase)
                    }
                }
                .padding(.top, 18)
                .padding(.bottom, 10)

                Separator()
                    .padding(.bottom, 16)

                // Feed row skeletons.
                VStack(alignment: .leading, spacing: 20) {
                    skelStack([0.24, 0.88, 0.62], phase: phase)
                    skelStack([0.20, 0.74], phase: phase)
                    skelStack([0.28, 0.92, 0.48], phase: phase)
                }

                Spacer(minLength: 14)

                Text("Looking for this conversation’s swarm…")
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
            .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
        }
    }

    private func skelStack(_ widths: [CGFloat], phase: Double) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, frac in
                skelBar(widthFraction: frac, height: 9.5, phase: phase)
            }
        }
    }

    private func skelBar(widthFraction: CGFloat, height: CGFloat, phase: Double) -> some View {
        GeometryReader { geo in
            skelBarFixed(width: geo.size.width * widthFraction, height: height, phase: phase)
        }
        .frame(height: height)
    }

    private func skelBarFixed(width: CGFloat, height: CGFloat, phase: Double) -> some View {
        let base = theme.foreground.opacity(theme.isDark ? 0.08 : 0.07)
        let hi = theme.foreground.opacity(theme.isDark ? 0.19 : 0.16)
        let startX = -0.6 + phase * 1.6
        return RoundedRectangle(cornerRadius: 4)
            .fill(
                LinearGradient(
                    colors: [base, hi, base],
                    startPoint: UnitPoint(x: startX, y: 0),
                    endPoint: UnitPoint(x: startX + 0.6, y: 1)
                )
            )
            .frame(width: max(8, width), height: height)
    }
}

private struct SwarmEmptyLoadingPreview: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("EMPTY STATE")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(theme.mutedForeground)
                SwarmEmptyStateCard()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("LOADING SKELETON")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(theme.mutedForeground)
                SwarmLoadingSkeletonCard()
            }
        }
    }
}

// MARK: - Previews

#Preview("Swarm · Progress Reel") {
    SwarmProgressReelPreview()
        .previewSurface(height: 406, padding: 16)
}

#Preview("Swarm · Timeline Viewer") {
    SwarmTimelineViewer(frames: sampleReelFrames, initialIndex: 2)
}

#Preview("Swarm · Stall & Alerts") {
    SwarmStallAlertsView()
        .previewSurface(height: 416, padding: 18)
}

#Preview("Swarm · Large Hive") {
    SwarmLargeHiveView()
        .previewSurface(height: 468, padding: 18)
}

#Preview("Swarm · Empty & Loading") {
    SwarmEmptyLoadingPreview()
        .previewSurface(height: 376, padding: 18)
}
