// Swarm is a native SwiftUI port of Antigravity's swarm_board plugin UI:
// the Overview (goal, running tasks, progress ring, threads, and team),
// the Board feed (@mentions, #seq citations, channels, unread divider),
// the Members roster with live shimmering activity, the Graph tab (both
// the Hive honeycomb map and the Mentions directed graph with replay),
// Raw files, and the first-run Starting onboarding diagram.
//
// Members are rendered as procedural 22x18 pixel bees (coordinator in
// gold with a jeweled crown; workers hashed into a 12-hue palette)
// matching swarm_board/hive.js.
//
//	SwarmPane(snapshot: sampleSwarm)
//	SwarmHiveMapView(snapshot: sampleSwarm, replaySeq: nil)
//	SwarmMentionsGraphView(snapshot: sampleSwarm, replayIndex: nil)

import SwiftUI

// MARK: - Theme Extensions

extension Theme {
    /// swarmInfo is the accent blue used for active tasks, selection rings,
    /// direct mentions, and message beams (matching --sw-primary).
    var swarmInfo: Color { isDark ? Color(hex: 0x38BDF8) : Color(hex: 0x007ACC) }
    /// swarmField is the subtle input surface fill.
    var swarmField: Color { foreground.opacity(isDark ? 0.065 : 0.045) }
    /// swarmFill is the neutral pill and chip fill.
    var swarmFill: Color { foreground.opacity(isDark ? 0.08 : 0.06) }
    /// swarmHover is the subtle row hover wash.
    var swarmHover: Color { foreground.opacity(isDark ? 0.06 : 0.05) }
    /// swarmFaint is the faint metadata and dotted-line color.
    var swarmFaint: Color { isDark ? Color(hex: 0x71717A) : Color(hex: 0x9DA5AB) }
    /// swarmLine is the quiet hairline divider.
    var swarmLine: Color { foreground.opacity(0.08) }
    /// swarmSuccess matches the toolkit green dot.
    var swarmSuccess: Color { isDark ? Color(hex: 0x7AAE66) : Color(hex: 0x63984F) }
    /// swarmWarning matches the toolkit amber dot.
    var swarmWarning: Color { isDark ? Color(hex: 0xCAB43E) : Color(hex: 0xBCA136) }
    /// swarmError matches the toolkit error red.
    var swarmError: Color { isDark ? Color(hex: 0xF87171) : Color(hex: 0xCB3D3D) }
}

// MARK: - Model

/// SwarmTab selects the active view in the swarm pane.
enum SwarmTab: String, CaseIterable, Hashable {
    case overview = "Overview"
    case board = "Board"
    case members = "Members"
    case graph = "Graph"
    case raw = "Raw"
}

/// SwarmGraphMode toggles the Graph tab between the honeycomb Hive map
/// and the Mentions directed graph.
enum SwarmGraphMode: String, CaseIterable, Hashable {
    case hive = "Hive"
    case mentions = "Mentions"
}

/// SwarmMemberStatus mirrors swarm_board's roster state.
enum SwarmMemberStatus: String, Hashable {
    case working
    case waitingOn = "waiting_on"
    case needsYou = "needs_you"
    case parked
    case retired
    case issue
}

/// SwarmTaskState mirrors swarm_board's workstream state.
enum SwarmTaskState: String, Hashable {
    case done, running, blocked, queued
}

/// SwarmMember is one agent on the swarm roster.
struct SwarmMember: Identifiable, Hashable {
    var name: String
    var role: String = "worker"
    var title: String = ""
    var model: String = ""
    var status: SwarmMemberStatus = .parked
    var waitingOn: String? = nil
    var activity: String? = nil
    var activityIsThinking: Bool = false
    var now: String = ""
    var posts: Int = 0
    var lastSeq: Int = 0
    var unread: Int = 0
    var ownerHost: String? = nil
    var workspace: String? = nil
    var channels: [String] = []
    var isCurrentUser: Bool = false

    var id: String { name }
    var isCoordinator: Bool { role == "coordinator" || name == "coordinator" }
    var isKilled: Bool { status == .retired }
}

/// SwarmWorkstream is one tracked task owned by one or more members.
struct SwarmWorkstream: Identifiable, Hashable {
    var id: String
    var title: String
    var owners: [String]
    var state: SwarmTaskState
    var inReview: Bool = false
    var progressDone: Int = 0
    var progressTotal: Int = 0
    var note: String = ""
    var blockedOn: String? = nil
}

/// SwarmAttention is an ask or issue surfaced in a thread or banner.
struct SwarmAttention: Identifiable, Hashable {
    enum Kind: String, Hashable { case needsYou, waitingCoordinator, issue }
    var id: String
    var kind: Kind
    var title: String
    var line: String
    var from: String
    var seq: Int? = nil
}

/// SwarmThread groups workstreams by the outcome they deliver.
struct SwarmThread: Identifiable, Hashable {
    var id: String
    var title: String
    var goal: String
    var now: String = ""
    var workstreamIDs: [String]
    var attentionIDs: [String] = []
}

/// SwarmPost is one message appended to board.jsonl.
struct SwarmPost: Identifiable, Hashable {
    var seq: Int
    var agent: String
    var text: String
    var time: String
    var channel: String = "main"
    var mentions: [String] = []
    var isAll: Bool = false
    var isControl: Bool = false
    var isUnread: Bool = false

    var id: Int { seq }
}

/// SwarmChannel is a named board channel beyond #main.
struct SwarmChannel: Identifiable, Hashable {
    var name: String
    var topic: String = ""
    var count: Int = 0
    var archived: Bool = false

    var id: String { name }
}

/// SwarmSnapshot holds the complete state rendered by SwarmPane.
struct SwarmSnapshot: Hashable {
    var title: String
    var goalTitle: String
    var goalLine: String
    var phaseLabel: String = "In progress"
    var phaseIndex: Int = 1
    var phaseTotal: Int = 1
    var runningSummary: String = ""
    var sourceLabel: String? = nil
    var isLive: Bool = true
    var isStarting: Bool = false
    var stallAgent: String? = nil
    var stallSeq: Int? = nil
    var stallText: String? = nil
    var currentMember: String = "coordinator"
    var members: [SwarmMember]
    var workstreams: [SwarmWorkstream]
    var threads: [SwarmThread]
    var attention: [SwarmAttention]
    var channels: [SwarmChannel]
    var posts: [SwarmPost]

    func member(_ name: String) -> SwarmMember? {
        members.first { $0.name == name }
    }

    var activeTeamCount: Int {
        members.filter { !$0.isKilled }.count
    }

    var alertCount: Int {
        attention.count + (stallText != nil ? 1 : 0)
    }
}

// MARK: - Procedural Pixel Bee Renderer (22×18, ported from hive.js)

/// SwarmBeePalette reproduces hive.js's deterministic hue ramp and tile tint.
enum SwarmBeePalette {
    private static let palette: [Double] = [12, 150, 262, 330, 196, 228, 96, 28, 290, 175, 350, 60]

    static func hue(for name: String) -> Double {
        if name == "coordinator" { return 46 }
        var h: UInt32 = 7
        for u in name.unicodeScalars {
            h = h &* 31 &+ u.value
        }
        return palette[Int(h % 12)]
    }

    static func shiftHue(_ h: Double, toward target: Double, by amount: Double) -> Double {
        let d = (target - h + 540).truncatingRemainder(dividingBy: 360) - 180
        return h + d * amount
    }

    static func hsl(_ h: Double, _ s: Double, _ l: Double, alpha: Double = 1) -> Color {
        let hh = ((h.truncatingRemainder(dividingBy: 360)) + 360).truncatingRemainder(dividingBy: 360)
        let ss = s / 100.0
        let ll = l / 100.0
        let a = ss * min(ll, 1 - ll)
        func f(_ n: Double) -> Double {
            let k = (n + hh / 30.0).truncatingRemainder(dividingBy: 12.0)
            return ll - a * max(-1, min(k - 3, min(9 - k, 1)))
        }
        return Color(.sRGB, red: f(0), green: f(8), blue: f(4), opacity: alpha)
    }

    struct Ramp {
        let spec, hi, mid, sh, ol, skh, sk, skd: Color
    }

    static func ramp(for name: String) -> Ramp {
        let h = hue(for: name)
        return Ramp(
            spec: hsl(shiftHue(h, toward: 55, by: 0.28), 96, 90),
            hi: hsl(shiftHue(h, toward: 55, by: 0.18), 90, 74),
            mid: hsl(h, 78, 60),
            sh: hsl(shiftHue(h, toward: 265, by: 0.22), 58, 44),
            ol: hsl(shiftHue(h, toward: 265, by: 0.35), 42, 19),
            skh: hsl(shiftHue(h, toward: 265, by: 0.15), 20, 30),
            sk: hsl(shiftHue(h, toward: 265, by: 0.30), 24, 18),
            skd: hsl(shiftHue(h, toward: 265, by: 0.45), 32, 10)
        )
    }

    static func accentColor(for name: String) -> Color {
        hsl(hue(for: name), 78, 60)
    }

    static func tileBackground(for name: String, theme: Theme) -> Color {
        if name == "coordinator" {
            return Color(hex: 0x1C1B22)
        }
        return theme.card.mix(with: accentColor(for: name), by: 0.22)
    }
}

/// SwarmBeeSprite draws the 22×18 pixel-art bee from hive.js at an integer
/// pixel scale (1x = 22×18, 2x = 44×36, 3x = 66×54), flapping its wings when
/// active.
struct SwarmBeeSprite: View {
    var name: String
    var status: SwarmMemberStatus = .working
    var pixelScale: CGFloat = 2
    var animate: Bool = true
    var asleep: Bool? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let gridW = 22
    private static let gridH = 18

    private var isLanded: Bool {
        status == .parked || status == .retired
    }

    private var isAsleep: Bool {
        asleep ?? (status == .parked)
    }

    private var flapPeriod: Double? {
        guard animate && !reduceMotion else { return nil }
        switch status {
        case .working, .needsYou: return 0.22
        case .waitingOn: return 0.90
        default: return nil
        }
    }

    var body: some View {
        Group {
            if let period = flapPeriod {
                TimelineView(.periodic(from: .now, by: period / 2)) { tl in
                    let tick = Int(floor(tl.date.timeIntervalSinceReferenceDate / (period / 2)))
                    beeCanvas(frame: tick & 1)
                }
            } else {
                beeCanvas(frame: 0)
            }
        }
        .frame(width: CGFloat(Self.gridW) * pixelScale,
               height: CGFloat(Self.gridH) * pixelScale)
        .opacity(status == .retired ? 0.55 : 1)
        .saturation(status == .retired ? 0.15 : 1)
    }

    private func beeCanvas(frame: Int) -> some View {
        let ramp = SwarmBeePalette.ramp(for: name)
        let queen = name == "coordinator"
        let landed = isLanded
        let asleep = isAsleep
        let cell = pixelScale

        return Canvas(opaque: false, rendersAsynchronously: false) { ctx, _ in
            let w = Self.gridW
            let h = Self.gridH
            func px(_ x: Int, _ y: Int, _ color: Color) {
                guard x >= 0 && y >= 0 && x < w && y < h else { return }
                ctx.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)),
                         with: .color(color))
            }

            let cx = 11.0, cy = 10.5, rx = 7.3, ry = 4.8
            func inside(_ x: Int, _ y: Int) -> Bool {
                let nx = (Double(x) + 0.5 - cx) / rx
                let ny = (Double(y) + 0.5 - cy) / ry
                return nx * nx + ny * ny <= 1
            }

            let lLen = hypot(hypot(-0.42, -0.62), 0.66)
            let lx = -0.42 / lLen, ly = -0.62 / lLen, lz = 0.66 / lLen
            let n4 = [(1, 0), (-1, 0), (0, 1), (0, -1)]

            func rowPts(_ spec: [(Int, Int, Int)]) -> [(Int, Int)] {
                var pts: [(Int, Int)] = []
                for (y, x0, x1) in spec {
                    for x in x0...x1 { pts.append((x, y)) }
                }
                return pts
            }

            func drawWing(_ pts: [(Int, Int)], glint: Bool) {
                let set = Set(pts.map { $0.1 * 32 + $0.0 })
                let edgeCol = Color(.sRGB, red: 140/255, green: 160/255, blue: 192/255, opacity: 0.9)
                let fillCol = Color.white.opacity(0.72)
                var interior: [(Int, Int)] = []
                for (x, y) in pts {
                    let isEdge = n4.contains { !set.contains((y + $0.1) * 32 + (x + $0.0)) }
                    px(x, y, isEdge ? edgeCol : fillCol)
                    if !isEdge { interior.append((x, y)) }
                }
                if glint, let tl = interior.min(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }) {
                    px(tl.0, tl.1, .white)
                }
            }

            let backWing: [(Int, Int)]?
            let frontWing: [(Int, Int)]
            if landed {
                backWing = nil
                frontWing = rowPts([(5, 14, 17), (6, 13, 18)])
            } else if frame == 0 {
                backWing = rowPts([(1, 16, 17), (2, 16, 18), (3, 15, 18), (4, 15, 17), (5, 15, 16)])
                frontWing = rowPts([(0, 13, 14), (1, 12, 15), (2, 11, 15), (3, 11, 14), (4, 11, 13), (5, 11, 12)])
            } else {
                backWing = rowPts([(3, 16, 18), (4, 15, 19), (5, 16, 18)])
                frontWing = rowPts([(3, 13, 16), (4, 12, 17), (5, 12, 17), (6, 13, 15)])
            }

            if let backWing { drawWing(backWing, glint: false) }

            func isStripe(_ x: Int, _ y: Int) -> Bool {
                let ny = (Double(y) + 0.5 - cy) / ry
                let u = Double(x) + 0.5 + 1.15 * ny * ny
                return (u > 10.6 && u < 12.5) || (u > 14.3 && u < 16.1) || (u > 17.9)
            }

            // Shaded body ellipsoid
            for y in 0..<h {
                for x in 0..<w where inside(x, y) {
                    let nx = (Double(x) + 0.5 - cx) / rx
                    let ny = (Double(y) + 0.5 - cy) / ry
                    let rr = min(1.0, nx * nx + ny * ny)
                    let nz = sqrt(1.0 - rr)
                    let light = nx * lx + ny * ly + nz * lz
                    let col: Color
                    if isStripe(x, y) {
                        col = light > 0.80 ? ramp.skh : (light > 0.30 ? ramp.sk : ramp.skd)
                    } else {
                        col = light > 0.965 ? ramp.spec : (light > 0.78 ? ramp.hi : (light > 0.26 ? ramp.mid : ramp.sh))
                    }
                    px(x, y, col)
                }
            }

            // Shaded 1px outline
            for y in 0..<h {
                for x in 0..<w where !inside(x, y) {
                    let nbs = n4.filter { inside(x + $0.0, y + $0.1) }
                    guard !nbs.isEmpty else { continue }
                    let nx = (Double(x) + 0.5 - cx) / rx
                    let ny = (Double(y) + 0.5 - cy) / ry
                    let n = hypot(nx, ny)
                    let d = (nx / n) * lx + (ny / n) * ly
                    let nextToStripe = nbs.contains { isStripe(x + $0.0, y + $0.1) }
                    px(x, y, (d > 0.5 && !nextToStripe) ? ramp.sh : ramp.ol)
                }
            }

            // Stinger
            px(19, 10, ramp.ol); px(20, 10, ramp.ol)

            // Face & rosy cheek
            if asleep {
                px(6, 10, ramp.ol); px(7, 10, ramp.ol)
            } else {
                px(6, 9, .white); px(7, 9, ramp.skd)
                px(6, 10, ramp.skd); px(7, 10, ramp.skd)
            }
            px(5, 11, Color(.sRGB, red: 1, green: 128/255, blue: 150/255, opacity: 0.55))
            px(4, 11, Color(.sRGB, red: 1, green: 128/255, blue: 150/255, opacity: 0.35))

            // Crown (coordinator) or antennae (workers)
            if queen {
                let g1 = Color(hex: 0xF7CE5B)
                let g2 = Color(hex: 0xFFE9A6)
                let g3 = Color(hex: 0xC98A2B)
                for x in 5...9 { px(x, 5, g1) }
                px(5, 4, g2); px(7, 4, g2); px(9, 4, g2); px(7, 3, g2)
                px(5, 5, g3); px(9, 5, g3); px(7, 5, Color(hex: 0xE4566A))
            } else {
                px(7, 5, ramp.ol); px(6, 4, ramp.ol); px(5, 3, ramp.ol); px(4, 3, ramp.sk)
                px(9, 5, ramp.ol); px(9, 4, ramp.ol); px(9, 3, ramp.ol); px(8, 2, ramp.sk)
            }

            drawWing(frontWing, glint: true)

            if asleep {
                let z = Color(hex: 0x8C90A6)
                for (x, y) in [(0,0),(1,0),(2,0),(3,0),(2,1),(1,2),(0,3),(1,3),(2,3),(3,3)] {
                    px(x, y, z)
                }
            }
        }
    }
}

/// SwarmBeeTile frames a pixel bee inside its tinted tile (or dark hex-patterned
/// tile for the coordinator) with an optional corner status dot.
struct SwarmBeeTile: View {
    enum Size {
        case avatar, sm, md, lg, memberRow
        var width: CGFloat {
            switch self {
            case .avatar: 30
            case .sm: 44
            case .md: 54
            case .lg: 68
            case .memberRow: 50
            }
        }
        var height: CGFloat {
            switch self {
            case .avatar: 26
            case .sm: 44
            case .md: 54
            case .lg: 68
            case .memberRow: 44
            }
        }
        var scale: CGFloat {
            switch self {
            case .avatar: 1
            case .sm, .md, .memberRow: 2
            case .lg: 3
            }
        }
        var radius: CGFloat { self == .lg || self == .memberRow ? 10 : 8 }
    }

    var name: String
    var status: SwarmMemberStatus = .working
    var size: Size = .sm
    var showStatusDot: Bool = false
    var statusDotAlignment: Alignment = .bottomTrailing
    var selected: Bool = false
    var asleep: Bool? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size.radius)
                .fill(SwarmBeePalette.tileBackground(for: name, theme: theme))
                .overlay {
                    if name == "coordinator" {
                        CoordinatorHexPattern()
                            .clipShape(RoundedRectangle(cornerRadius: size.radius))
                    }
                }
            SwarmBeeSprite(name: name, status: status, pixelScale: size.scale, asleep: asleep)
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            RoundedRectangle(cornerRadius: size.radius)
                .strokeBorder(selected ? theme.foreground : theme.border, lineWidth: selected ? 2 : 1)
        }
        .overlay(alignment: statusDotAlignment) {
            if showStatusDot, let dotColor = statusDotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(theme.background, lineWidth: 2))
                    .offset(x: 2, y: statusDotAlignment == .topTrailing ? -2 : 2)
            }
        }
    }

    private var statusDotColor: Color? {
        switch status {
        case .working: theme.swarmSuccess
        case .needsYou, .waitingOn: theme.swarmWarning
        case .issue: theme.swarmError
        case .parked, .retired: nil
        }
    }
}

/// CoordinatorHexPattern draws the faint dark honeycomb pattern behind the queen bee.
private struct CoordinatorHexPattern: View {
    var body: some View {
        Canvas { ctx, size in
            let r: CGFloat = 11
            let dx = r * 1.5
            let dy = r * sqrt(3)
            var path = Path()
            var col = 0
            var x: CGFloat = -r
            while x < size.width + r {
                var y: CGFloat = (col % 2 == 0) ? 0 : dy / 2
                while y < size.height + r {
                    for k in 0..<6 {
                        let a = CGFloat(k) * .pi / 3
                        let pt = CGPoint(x: x + r * cos(a), y: y + r * sin(a))
                        if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    path.closeSubpath()
                    y += dy
                }
                x += dx
                col += 1
            }
            ctx.stroke(path, with: .color(.white.opacity(0.08)), lineWidth: 1)
        }
    }
}

/// SwarmWorkerChip is the compact 1x pixel-bee pill used inside Running and Thread rows.
struct SwarmWorkerChip: View {
    var name: String
    var status: SwarmMemberStatus = .working
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            SwarmBeeSprite(name: name, status: status, pixelScale: 1, asleep: false)
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.foreground.opacity(0.85))
                .lineLimit(1)
        }
        .padding(.leading, 3)
        .padding(.trailing, 7)
        .frame(height: 22)
        .background(Capsule().fill(theme.secondary.opacity(0.85)))
        .fixedSize()
    }
}

/// SwarmLiveDot is the pulsing green (or amber when stale) live indicator dot.
struct SwarmLiveDot: View {
    var live: Bool = true
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = live ? theme.swarmSuccess : theme.swarmWarning
        ZStack {
            if live && !reduceMotion {
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
                    let scale = 1.0 + min(t / 0.7, 1.0) * 1.5
                    let opacity = max(0, 0.5 * (1.0 - t / 0.7))
                    Circle()
                        .fill(color.opacity(opacity))
                        .frame(width: 6, height: 6)
                        .scaleEffect(scale)
                }
            }
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
        }
        .frame(width: 12, height: 12)
    }
}

/// SwarmTaskIndicator draws the 14px status circle (green check, blue spinner,
/// amber ring, or dashed grey circle).
struct SwarmTaskIndicator: View {
    var state: SwarmTaskState
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            switch state {
            case .done:
                ZStack {
                    Circle().fill(theme.swarmSuccess.opacity(0.22))
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(theme.swarmSuccess)
                }
            case .running:
                Spinner(size: 14)
                    .foregroundStyle(theme.swarmInfo)
            case .blocked:
                Circle()
                    .strokeBorder(theme.swarmWarning, lineWidth: 2)
            case .queued:
                Circle()
                    .strokeBorder(theme.swarmFaint, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2]))
            }
        }
        .frame(width: 14, height: 14)
    }
}

/// SwarmProgressRing draws the multi-segment 18px completion ring from hive.js.
struct SwarmProgressRing: View {
    var done: Int
    var running: Int
    var blocked: Int
    var total: Int
    @Environment(\.theme) private var theme

    var body: some View {
        let sum = max(1, total)
        if total > 0 && done >= total {
            ZStack {
                Circle().fill(theme.swarmSuccess.opacity(0.22))
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(theme.swarmSuccess)
            }
            .frame(width: 18, height: 18)
        } else {
            let fDone = Double(done) / Double(sum)
            let fRun = Double(running) / Double(sum)
            let fBlk = Double(blocked) / Double(sum)
            ZStack {
                Circle().stroke(theme.secondary, lineWidth: 2.2)
                if done > 0 {
                    Circle()
                        .trim(from: 0, to: fDone)
                        .stroke(theme.swarmSuccess, style: StrokeStyle(lineWidth: 2.2, lineCap: .butt))
                }
                if running > 0 {
                    Circle()
                        .trim(from: fDone, to: fDone + fRun)
                        .stroke(theme.swarmInfo, style: StrokeStyle(lineWidth: 2.2, lineCap: .butt))
                }
                if blocked > 0 {
                    Circle()
                        .trim(from: fDone + fRun, to: min(1, fDone + fRun + fBlk))
                        .stroke(theme.swarmWarning, style: StrokeStyle(lineWidth: 2.2, lineCap: .butt))
                }
            }
            .rotationEffect(.degrees(-90))
            .frame(width: 16, height: 16)
        }
    }
}

/// SwarmMiniBar draws the 26×4px segmented bar shown on each thread header.
struct SwarmMiniBar: View {
    var done: Int
    var running: Int
    var blocked: Int
    var queued: Int
    @Environment(\.theme) private var theme

    var body: some View {
        let total = max(1, done + running + blocked + queued)
        GeometryReader { g in
            HStack(spacing: 1) {
                if done > 0 {
                    Rectangle().fill(theme.swarmSuccess)
                        .frame(width: max(2, g.size.width * CGFloat(done) / CGFloat(total)))
                }
                if running > 0 {
                    Rectangle().fill(theme.swarmInfo)
                        .frame(width: max(2, g.size.width * CGFloat(running) / CGFloat(total)))
                }
                if blocked > 0 {
                    Rectangle().fill(theme.swarmWarning)
                        .frame(width: max(2, g.size.width * CGFloat(blocked) / CGFloat(total)))
                }
                if queued > 0 {
                    Rectangle().fill(theme.swarmFaint.opacity(0.45))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(width: 28, height: 4)
        .background(theme.secondary)
        .clipShape(Capsule())
    }
}

// MARK: - Header & Tabs

/// SwarmHeader is the sticky top header with title, Live badge, and underline tabs.
struct SwarmHeader: View {
    var snapshot: SwarmSnapshot
    @Binding var tab: SwarmTab
    var showRawTab: Bool = false
    @Namespace private var tabNS
    @Environment(\.theme) private var theme

    private var visibleTabs: [SwarmTab] {
        showRawTab ? SwarmTab.allCases : SwarmTab.allCases.filter { $0 != .raw }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Text(snapshot.title)
                    .font(.ui(.base, .semibold))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                if let src = snapshot.sourceLabel {
                    HStack(spacing: 5) {
                        Circle().fill(theme.swarmSuccess).frame(width: 6, height: 6)
                        Text(src)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.mutedForeground)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(Capsule().fill(theme.swarmFill))
                }
                HStack(spacing: 4) {
                    SwarmLiveDot(live: snapshot.isLive)
                    Text(snapshot.isLive ? "Live" : "Stale")
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                }
            }

            HStack(spacing: 18) {
                ForEach(visibleTabs, id: \.self) { t in
                    tabButton(t)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .background(theme.background)
        .overlay(alignment: .bottom) { Separator() }
    }

    private func tabButton(_ t: SwarmTab) -> some View {
        let active = tab == t
        return Button {
            withMotion(Motion.snappy) { tab = t }
        } label: {
            HStack(spacing: 5) {
                Text(t.rawValue)
                    .font(.ui(.sm, .medium))
                    .foregroundStyle(active ? theme.foreground : theme.mutedForeground)
                if t == .overview && snapshot.alertCount > 0 {
                    Text("\(snapshot.alertCount)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(theme.foreground)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 16)
                        .frame(height: 16)
                        .background(Capsule().fill(theme.swarmFill))
                } else if t == .board && !snapshot.posts.isEmpty {
                    Text("\(snapshot.posts.count)")
                        .font(.ui(.xs).monospacedDigit())
                        .foregroundStyle(theme.mutedForeground)
                } else if t == .members {
                    Text("\(snapshot.activeTeamCount)")
                        .font(.ui(.xs).monospacedDigit())
                        .foregroundStyle(theme.mutedForeground)
                }
            }
            .frame(height: 32)
            .overlay(alignment: .bottom) {
                if active {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(theme.foreground)
                        .frame(height: 2)
                        .matchedGeometryEffect(id: "swarm-tab-underline", in: tabNS)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Overview Tab

/// SwarmOverviewView renders the goal card, stall banner, running tasks card,
/// expandable progress ring card, collapsible thread cards, and the team strip.
struct SwarmOverviewView: View {
    var snapshot: SwarmSnapshot
    var expandProgressInitially: Bool = false
    var showGoal: Bool = true
    var showTeam: Bool = true
    var showRunning: Bool = true
    var onJumpPost: (Int) -> Void = { _ in }
    var onOpenMembers: () -> Void = {}

    @State private var selectedWorker: String? = nil
    @State private var progressOpen: Bool
    @State private var openThreads: Set<String>
    @Environment(\.theme) private var theme

    init(snapshot: SwarmSnapshot,
         expandProgressInitially: Bool = false,
         showGoal: Bool = true,
         showTeam: Bool = true,
         showRunning: Bool = true,
         initialOpenThreads: Set<String> = ["t-perf"],
         onJumpPost: @escaping (Int) -> Void = { _ in },
         onOpenMembers: @escaping () -> Void = {}) {
        self.snapshot = snapshot
        self.expandProgressInitially = expandProgressInitially
        self.showGoal = showGoal
        self.showTeam = showTeam
        self.showRunning = showRunning
        self.onJumpPost = onJumpPost
        self.onOpenMembers = onOpenMembers
        _progressOpen = State(initialValue: expandProgressInitially)
        _openThreads = State(initialValue: initialOpenThreads)
    }

    private var filteredWorkstreams: [SwarmWorkstream] {
        guard let who = selectedWorker else { return snapshot.workstreams }
        return snapshot.workstreams.filter { $0.owners.contains(who) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if let stallText = snapshot.stallText, let agent = snapshot.stallAgent, let seq = snapshot.stallSeq {
                    stallBanner(agent: agent, seq: seq, text: stallText)
                }
                if showGoal {
                    goalCard
                }
                if showRunning {
                    let running = filteredWorkstreams.filter { $0.state == .running || $0.state == .blocked }
                    if !running.isEmpty {
                        runningCard(running)
                    }
                }
                progressCard
                threadsSection
                if showTeam {
                    teamSection
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
    }

    private func stallBanner(agent: String, seq: Int, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Circle().fill(theme.swarmWarning).frame(width: 8, height: 8)
                Text("Swarm stalled — no agents working")
                    .font(.ui(.sm, .semibold))
                    .foregroundStyle(theme.foreground)
                Button { onJumpPost(seq) } label: {
                    Text("@\(agent) #\(seq)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.swarmWarning)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Capsule().fill(theme.swarmWarning.opacity(0.16)))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            Text(text)
                .font(.ui(.xs))
                .foregroundStyle(theme.foreground.opacity(0.8))
                .padding(.leading, 15)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.card.mix(with: theme.swarmWarning, by: 0.08)))
        .hairline(radius: 10, color: theme.swarmWarning.opacity(0.45))
    }

    private var goalCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("GOAL")
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(theme.mutedForeground)
            Text(snapshot.goalTitle)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.foreground)
            if !snapshot.goalLine.isEmpty {
                Text(snapshot.goalLine)
                    .font(.ui(.sm))
                    .foregroundStyle(theme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
        .hairline(radius: 12)
    }

    private func runningCard(_ list: [SwarmWorkstream]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(theme.swarmInfo)
                    .frame(width: 8, height: 8)
                    .shadow(color: theme.swarmInfo.opacity(0.45), radius: 3)
                Text("Running")
                    .font(.ui(.sm, .semibold))
                Text("\(list.count)")
                    .font(.ui(.xs).monospacedDigit())
                    .foregroundStyle(theme.mutedForeground)
                Spacer()
                if snapshot.phaseTotal > 1 {
                    Text("\(snapshot.phaseLabel) · \(snapshot.phaseIndex)/\(snapshot.phaseTotal)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.mutedForeground)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(theme.secondary.opacity(0.7)))
                }
            }

            if !snapshot.runningSummary.isEmpty {
                Text(snapshot.runningSummary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.foreground.opacity(0.82))
                    .padding(.top, 5)
            }

            VStack(spacing: 0) {
                ForEach(list) { ws in
                    Separator().padding(.top, 6)
                    runningRow(ws)
                        .padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
        .hairline(radius: 12)
    }

    private func runningRow(_ ws: SwarmWorkstream) -> some View {
        let liveMember = ws.owners.compactMap { snapshot.member($0) }.first { !$0.isKilled && $0.activity != nil }
        return HStack(alignment: .top, spacing: 9) {
            SwarmTaskIndicator(state: ws.state)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(ws.title)
                        .font(.ui(.sm, .semibold))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    taskProgressPill(ws)
                    ForEach(ws.owners.prefix(2), id: \.self) { owner in
                        let st = snapshot.member(owner)?.status ?? .parked
                        SwarmWorkerChip(name: owner, status: st)
                    }
                }
                if let act = liveMember?.activity, ws.state == .running {
                    Text(act)
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(1)
                        .shimmer(true)
                } else if !ws.note.isEmpty {
                    Text(ws.note)
                        .font(.ui(.xs))
                        .foregroundStyle(ws.state == .blocked ? theme.swarmWarning : theme.mutedForeground)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private func taskProgressPill(_ ws: SwarmWorkstream) -> some View {
        if ws.progressTotal > 0 {
            let pct = min(1, max(0, Double(ws.progressDone) / Double(ws.progressTotal)))
            HStack(spacing: 5) {
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.secondary)
                    Capsule().fill(theme.swarmInfo).frame(width: max(3, 22 * pct))
                }
                .frame(width: 22, height: 3.5)
                Text("\(ws.progressDone)/\(ws.progressTotal)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.mutedForeground)
            }
            .padding(.horizontal, 6)
            .frame(height: 19)
            .background(Capsule().fill(theme.swarmInfo.opacity(0.12)))
        } else if ws.inReview {
            Text("In review")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.swarmInfo)
                .padding(.horizontal, 7)
                .frame(height: 19)
                .background(Capsule().fill(theme.swarmInfo.opacity(0.12)))
        }
    }

    private var progressCard: some View {
        let ws = filteredWorkstreams
        let done = ws.filter { $0.state == .done }
        let running = ws.filter { $0.state == .running }
        let blocked = ws.filter { $0.state == .blocked }
        let queued = ws.filter { $0.state == .queued }
        let needsYou = snapshot.attention.filter { $0.kind == .needsYou }.count
        let waitingCoord = snapshot.attention.filter { $0.kind == .waitingCoordinator }.count
        let issues = snapshot.attention.filter { $0.kind == .issue }.count
        let openThreadsCount = snapshot.threads.filter { t in
            let tws = t.workstreamIDs.compactMap { id in ws.first { $0.id == id } }
            return tws.isEmpty || tws.contains { $0.state != .done }
        }.count

        return VStack(spacing: 0) {
            Button {
                withMotion(Motion.smooth) { progressOpen.toggle() }
            } label: {
                HStack(spacing: 9) {
                    SwarmProgressRing(done: done.count, running: running.count,
                                      blocked: blocked.count, total: ws.count)
                    HStack(spacing: 4) {
                        Text("\(done.count) of \(ws.count)")
                            .font(.ui(.sm, .semibold).monospacedDigit())
                            .foregroundStyle(theme.foreground)
                        Text("tasks done")
                            .font(.ui(.sm))
                            .foregroundStyle(theme.mutedForeground)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 8) {
                        if needsYou > 0 {
                            progressChip("\(needsYou) needs you", color: theme.swarmWarning, dot: true)
                        }
                        if waitingCoord > 0 {
                            progressChip("\(waitingCoord) waiting on @coordinator", color: theme.swarmWarning, dot: true)
                        }
                        if issues > 0 {
                            progressChip("\(issues) stuck", color: theme.swarmError, dot: true)
                        }
                        if openThreadsCount > 0 {
                            progressChip("\(openThreadsCount) \(openThreadsCount == 1 ? "thread" : "threads") open",
                                         color: theme.mutedForeground, dot: false)
                        }
                        Chevron(isOpen: progressOpen)
                            .foregroundStyle(theme.swarmFaint)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if progressOpen {
                Separator()
                VStack(alignment: .leading, spacing: 6) {
                    if done.isEmpty {
                        Text("No tasks completed yet.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.mutedForeground)
                            .padding(.vertical, 2)
                    } else {
                        ForEach(done) { item in
                            HStack(spacing: 8) {
                                SwarmTaskIndicator(state: .done)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(theme.foreground)
                                        .lineLimit(1)
                                    if !item.note.isEmpty {
                                        Text(item.note)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(theme.mutedForeground)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 6)
                                ForEach(item.owners.prefix(1), id: \.self) { owner in
                                    SwarmWorkerChip(name: owner, status: .parked)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    if !queued.isEmpty {
                        Separator().padding(.vertical, 2)
                        Text("UP NEXT · \(queued.count)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(theme.mutedForeground)
                        ForEach(queued) { item in
                            HStack(spacing: 8) {
                                SwarmTaskIndicator(state: .queued)
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(theme.foreground.opacity(0.85))
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                ForEach(item.owners.prefix(1), id: \.self) { owner in
                                    SwarmWorkerChip(name: owner, status: .parked)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .transition(.opacity)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.card))
        .hairline(radius: 10)
    }

    private func progressChip(_ text: String, color: Color, dot: Bool) -> some View {
        HStack(spacing: 4) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) }
            Text(text)
                .font(.ui(.xs, .medium).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }

    private var threadsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Threads")
                .font(.ui(.sm, .semibold))
                .foregroundStyle(theme.foreground)
                .padding(.top, 1)

            ForEach(snapshot.threads) { thread in
                threadCard(thread)
            }
        }
    }

    private func threadCard(_ thread: SwarmThread) -> some View {
        let ws = thread.workstreamIDs.compactMap { id in filteredWorkstreams.first { $0.id == id } }
        let atts = thread.attentionIDs.compactMap { id in snapshot.attention.first { $0.id == id } }
        let done = ws.filter { $0.state == .done }.count
        let running = ws.filter { $0.state == .running }.count
        let blocked = ws.filter { $0.state == .blocked }.count
        let queued = ws.filter { $0.state == .queued }.count
        let isOpen = openThreads.contains(thread.id)

        let dotColor: Color
        let stateLabel: String
        let borderColor: Color
        if atts.contains(where: { $0.kind == .needsYou }) {
            dotColor = theme.swarmWarning; stateLabel = "Needs you"; borderColor = theme.swarmWarning.opacity(0.4)
        } else if atts.contains(where: { $0.kind == .issue }) {
            dotColor = theme.swarmError; stateLabel = "Stuck"; borderColor = theme.swarmError.opacity(0.35)
        } else if blocked > 0 || atts.contains(where: { $0.kind == .waitingCoordinator }) {
            dotColor = theme.swarmWarning; stateLabel = "Waiting on @coordinator"; borderColor = theme.swarmWarning.opacity(0.4)
        } else if running > 0 {
            dotColor = theme.swarmInfo; stateLabel = "Moving"; borderColor = theme.border
        } else if !ws.isEmpty && done == ws.count {
            dotColor = theme.swarmSuccess; stateLabel = "Done"; borderColor = theme.border
        } else {
            dotColor = theme.swarmFaint; stateLabel = "Not started"; borderColor = theme.border
        }

        let isAllDone = !ws.isEmpty && done == ws.count && atts.isEmpty

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withMotion(Motion.smooth) {
                    if isOpen { openThreads.remove(thread.id) } else { openThreads.insert(thread.id) }
                }
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(dotColor).frame(width: 8, height: 8)
                    Text(thread.title)
                        .font(.ui(.base, .semibold))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                    Text(stateLabel)
                        .font(.ui(.xs))
                        .foregroundStyle((dotColor == theme.swarmWarning || dotColor == theme.swarmError) ? dotColor : theme.mutedForeground)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    SwarmMiniBar(done: done, running: running, blocked: blocked, queued: queued)
                    Text("\(done)/\(ws.count)")
                        .font(.ui(.xs).monospacedDigit())
                        .foregroundStyle(theme.mutedForeground)
                    Chevron(isOpen: isOpen)
                        .foregroundStyle(theme.swarmFaint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !thread.goal.isEmpty {
                Text(thread.goal)
                    .font(.ui(.sm))
                    .foregroundStyle(theme.foreground.opacity(0.8))
                    .padding(.leading, 16)
                    .padding(.top, 3)
            }

            if !thread.now.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !isAllDone {
                        Text("Now")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.foreground.opacity(0.85))
                    }
                    Text(thread.now)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.mutedForeground)
                }
                .padding(.leading, 16)
                .padding(.top, 4)
            }

            ForEach(atts) { att in
                let isIssue = att.kind == .issue
                let tint = isIssue ? theme.swarmError : theme.swarmWarning
                Button {
                    if let seq = att.seq { onJumpPost(seq) }
                } label: {
                    HStack(alignment: .center, spacing: 10) {
                        Circle().fill(tint).frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(att.title)
                                .font(.ui(.sm, .semibold))
                                .foregroundStyle(theme.foreground)
                                .lineLimit(1)
                            Text(att.line)
                                .font(.ui(.xs))
                                .foregroundStyle(theme.mutedForeground)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if let seq = att.seq {
                            Text("#\(seq)")
                                .font(.code(.xs))
                                .foregroundStyle(tint)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(isIssue ? 0.08 : 0.10)))
                }
                .buttonStyle(.plain)
                .padding(.leading, 16)
                .padding(.top, 8)
            }

            if isOpen && !ws.isEmpty {
                Separator()
                    .padding(.leading, 16)
                    .padding(.top, 9)
                VStack(spacing: 6) {
                    ForEach(ws) { item in
                        HStack(spacing: 8) {
                            SwarmTaskIndicator(state: item.state)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.ui(.sm))
                                    .foregroundStyle(item.state == .done ? theme.mutedForeground : theme.foreground.opacity(0.88))
                                    .lineLimit(1)
                                if let waiter = item.blockedOn {
                                    Text("Waiting on @\(waiter)")
                                        .font(.ui(.xs, .medium))
                                        .foregroundStyle(theme.swarmWarning)
                                }
                            }
                            Spacer(minLength: 6)
                            taskProgressPill(item)
                            ForEach(item.owners.prefix(1), id: \.self) { owner in
                                SwarmWorkerChip(name: owner, status: snapshot.member(owner)?.status ?? .parked)
                            }
                        }
                    }
                }
                .padding(.leading, 16)
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(isAllDone ? Color.clear : theme.card))
        .hairline(radius: 10, color: borderColor)
    }

    private var teamSection: some View {
        let lead = snapshot.members.first(where: \.isCoordinator)
        let workers = snapshot.members.filter { !$0.isCoordinator && !$0.isKilled }
        return VStack(alignment: .leading, spacing: 10) {
            Text("The team")
                .font(.ui(.sm, .semibold))
                .foregroundStyle(theme.foreground)
                .padding(.top, 6)

            if let lead {
                HStack(spacing: 12) {
                    SwarmBeeTile(name: "coordinator", status: lead.status, size: .lg)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Coordinator")
                            .font(.ui(.base, .semibold))
                            .foregroundStyle(theme.foreground)
                        if let act = lead.activity {
                            Text(act)
                                .font(.ui(.sm))
                                .foregroundStyle(theme.mutedForeground)
                                .lineLimit(1)
                                .shimmer(true)
                        } else {
                            Text(lead.now)
                                .font(.ui(.sm))
                                .foregroundStyle(theme.mutedForeground)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(theme.card))
                .hairline(radius: 10)
            }

            // Filter by worker strip (All 3-bee mini swarm + workers)
            HStack(spacing: 8) {
                Button {
                    withMotion(Motion.snappy) { selectedWorker = nil }
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(theme.secondary)
                            let trio = Array(workers.prefix(3))
                            if trio.count >= 1 {
                                SwarmBeeSprite(name: trio[0].name, status: .working, pixelScale: 1)
                                    .offset(x: -8, y: -6)
                            }
                            if trio.count >= 2 {
                                SwarmBeeSprite(name: trio[1].name, status: .working, pixelScale: 1)
                                    .offset(x: 9, y: -9)
                            }
                            if trio.count >= 3 {
                                SwarmBeeSprite(name: trio[2].name, status: .working, pixelScale: 1)
                                    .offset(x: 0, y: 9)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(selectedWorker == nil ? theme.foreground : theme.border,
                                              lineWidth: selectedWorker == nil ? 2 : 1)
                        }
                        Text("All")
                            .font(.system(size: 11))
                            .foregroundStyle(selectedWorker == nil ? theme.foreground : theme.mutedForeground)
                    }
                    .frame(width: 52)
                }
                .buttonStyle(.plain)

                ForEach(workers.prefix(5)) { w in
                    let isSel = selectedWorker == w.name
                    Button {
                        withMotion(Motion.snappy) {
                            selectedWorker = isSel ? nil : w.name
                        }
                    } label: {
                        VStack(spacing: 4) {
                            SwarmBeeTile(name: w.name, status: w.status, size: .sm,
                                         showStatusDot: true, statusDotAlignment: .topTrailing,
                                         selected: isSel)
                            Text("@\(w.name)")
                                .font(.system(size: 11))
                                .foregroundStyle(isSel ? theme.foreground : theme.mutedForeground)
                                .lineLimit(1)
                        }
                        .frame(width: 52)
                    }
                    .buttonStyle(.plain)
                }

                if workers.count > 5 {
                    Button(action: onOpenMembers) {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(theme.secondary)
                                .frame(width: 44, height: 44)
                                .overlay {
                                    Text("+\(workers.count - 5)")
                                        .font(.ui(.xs, .medium))
                                        .foregroundStyle(theme.foreground.opacity(0.8))
                                }
                            Text(" ")
                                .font(.system(size: 11))
                        }
                        .frame(width: 52)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Board Feed Tab

/// SwarmBoardView renders the searchable, channel-filterable swarm message board
/// with pixel bee avatars, @mention pills, #seq citation pills, direct-mention
/// left rules, and the New unread divider.
struct SwarmBoardView: View {
    var snapshot: SwarmSnapshot
    var showFiltersInitially: Bool = false
    var scrollToBottom: Bool = false
    @State private var query: String = ""
    @State private var showFilters: Bool
    @State private var activeChannel: String = ""
    @State private var hiddenAgents: Set<String> = []
    @State private var follow: Bool = true
    @Environment(\.theme) private var theme

    init(snapshot: SwarmSnapshot, showFiltersInitially: Bool = false, scrollToBottom: Bool = false) {
        self.snapshot = snapshot
        self.showFiltersInitially = showFiltersInitially
        self.scrollToBottom = scrollToBottom
        _showFilters = State(initialValue: showFiltersInitially)
    }

    private var filteredPosts: [SwarmPost] {
        snapshot.posts.filter { p in
            if !activeChannel.isEmpty && p.channel != activeChannel { return false }
            if hiddenAgents.contains(p.agent) { return false }
            if !query.isEmpty {
                let q = query.lowercased()
                return p.text.lowercased().contains(q) || p.agent.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Separator()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let posts = filteredPosts
                    let firstUnreadSeq = posts.first(where: \.isUnread)?.seq
                    ForEach(Array(posts.enumerated()), id: \.element.id) { idx, post in
                        if post.seq == firstUnreadSeq {
                            unreadDivider
                        }
                        let grouped = idx > 0 && !post.isControl && !posts[idx - 1].isControl
                            && posts[idx - 1].agent == post.agent
                            && post.seq != firstUnreadSeq
                        postRow(post, grouped: grouped)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .defaultScrollAnchor(scrollToBottom ? .bottom : .top)
            .scrollIndicators(.hidden)
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.mutedForeground)
                    TextField("Search", text: $query)
                        .textFieldStyle(.plain)
                        .font(.ui(.sm))
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.swarmField))

                Button {
                    withMotion(Motion.snappy) { showFilters.toggle() }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(showFilters ? theme.foreground : theme.mutedForeground)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 6).fill(showFilters ? theme.swarmFill : .clear))
                        if !hiddenAgents.isEmpty || !activeChannel.isEmpty {
                            Circle()
                                .fill(theme.swarmInfo)
                                .frame(width: 6, height: 6)
                                .offset(x: -5, y: 5)
                        }
                    }
                }
                .buttonStyle(.plain)
            }

            if !snapshot.channels.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        channelTab("", label: "All", count: nil, archived: false)
                        ForEach(snapshot.channels) { ch in
                            channelTab(ch.name, label: "#\(ch.name)", count: ch.count, archived: ch.archived)
                        }
                    }
                }
            }

            if showFilters {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("From anyone ⌄").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
                        Text("To anyone ⌄").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
                        Spacer()
                        Toggle("Follow", isOn: $follow)
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .font(.ui(.xs))
                            .foregroundStyle(theme.mutedForeground)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(snapshot.members.filter { !$0.isKilled }) { m in
                                let hidden = hiddenAgents.contains(m.name)
                                Button {
                                    withMotion(Motion.snappy) {
                                        if hidden { hiddenAgents.remove(m.name) } else { hiddenAgents.insert(m.name) }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(m.name)
                                            .font(.ui(.xs))
                                        Text("\(m.posts)")
                                            .font(.ui(.xs).monospacedDigit())
                                            .foregroundStyle(theme.mutedForeground)
                                    }
                                    .foregroundStyle(hidden ? theme.swarmFaint : theme.foreground)
                                    .padding(.horizontal, 9)
                                    .frame(height: 24)
                                    .background(Capsule().fill(hidden ? .clear : theme.swarmFill))
                                    .overlay(Capsule().strokeBorder(hidden ? theme.swarmLine : .clear, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(theme.background)
    }

    private func channelTab(_ value: String, label: String, count: Int?, archived: Bool) -> some View {
        let on = activeChannel == value
        return Button {
            withMotion(Motion.snappy) { activeChannel = value }
        } label: {
            HStack(spacing: 4) {
                Text(label)
                    .font(.ui(.xs, on ? .medium : .regular))
                    .strikethrough(archived)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.ui(.xs).monospacedDigit())
                        .foregroundStyle(theme.mutedForeground)
                }
            }
            .foregroundStyle(archived ? theme.swarmFaint : (on ? theme.foreground : theme.mutedForeground))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? theme.swarmFill : .clear))
        }
        .buttonStyle(.plain)
    }

    private var unreadDivider: some View {
        HStack(spacing: 8) {
            Text("New")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.swarmInfo)
            Rectangle()
                .fill(theme.swarmInfo.opacity(0.35))
                .frame(height: 1)
        }
        .padding(.vertical, 8)
    }

    private func postRow(_ post: SwarmPost, grouped: Bool) -> some View {
        if post.isControl {
            return AnyView(
                HStack(spacing: 8) {
                    Text(post.text)
                        .font(.ui(.xs).italic())
                        .foregroundStyle(theme.mutedForeground)
                    Spacer()
                    Text(post.time)
                        .font(.ui(.xs).monospacedDigit())
                        .foregroundStyle(theme.swarmFaint)
                }
                .padding(.top, 10)
                .padding(.bottom, 6)
            )
        }

        let mentionsMe = post.mentions.contains(snapshot.currentMember) && !post.isAll
        return AnyView(
            HStack(alignment: .top, spacing: 10) {
                if !grouped {
                    SwarmBeeTile(name: post.agent, status: .parked, size: .avatar, asleep: false)
                        .padding(.top, 2)
                } else {
                    Color.clear.frame(width: 30, height: 1)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if !grouped {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(post.agent)
                                .font(.ui(.sm, .semibold))
                                .foregroundStyle(theme.foreground)
                            if post.isAll || !post.mentions.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(theme.swarmFaint)
                                    let recips = post.isAll ? ["@all"] : post.mentions.map { "@\($0)" }
                                    Text(recips.joined(separator: " "))
                                        .font(.ui(.xs, mentionsMe ? .medium : .regular))
                                        .foregroundStyle(mentionsMe ? theme.swarmInfo : theme.mutedForeground)
                                        .lineLimit(1)
                                }
                            }
                            if post.channel != "main" {
                                Button {
                                    withMotion(Motion.snappy) { activeChannel = post.channel }
                                } label: {
                                    Text("#\(post.channel)")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.foreground.opacity(0.8))
                                        .padding(.horizontal, 6)
                                        .frame(height: 17)
                                        .background(Capsule().fill(theme.swarmInfo.opacity(0.14)))
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 4)
                            Text("#\(post.seq) · \(post.time)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(theme.mutedForeground)
                        }
                    }
                    SwarmFormattedPostText(text: post.text)
                }
            }
            .padding(.leading, mentionsMe ? 8 : 0)
            .overlay(alignment: .leading) {
                if mentionsMe {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(theme.swarmInfo)
                        .frame(width: 2)
                }
            }
            .padding(.top, grouped ? 4 : 10)
        )
    }
}

/// SwarmFormattedPostText styles inline @mentions and #seq citations inside a post body.
private struct SwarmFormattedPostText: View {
    var text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(attributed)
            .font(.ui(.sm))
            .lineSpacing(3)
            .foregroundStyle(theme.foreground.opacity(0.92))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        let leadPunct = CharacterSet(charactersIn: "([\"'")
        let trailPunct = CharacterSet(charactersIn: ".,;:!?)]\"'")
        let tokens = text.split(separator: " ", omittingEmptySubsequences: false)
        for (i, tok) in tokens.enumerated() {
            if i > 0 { result.append(AttributedString(" ")) }
            var core = String(tok)
            var prefix = ""
            var suffix = ""
            while let first = core.unicodeScalars.first, leadPunct.contains(first) {
                prefix.append(Character(first))
                core.removeFirst()
            }
            while let last = core.unicodeScalars.last, trailPunct.contains(last) {
                suffix.insert(Character(last), at: suffix.startIndex)
                core.removeLast()
            }
            if !prefix.isEmpty { result.append(AttributedString(prefix)) }
            if core.hasPrefix("@"), core.count > 1 {
                var part = AttributedString(core)
                part.font = .ui(.sm, .medium)
                part.backgroundColor = theme.swarmFill
                result.append(part)
            } else if core.hasPrefix("#"), core.count > 1, core.dropFirst().allSatisfy(\.isNumber) {
                var part = AttributedString(core)
                part.font = .code(.xs, .medium)
                part.foregroundColor = theme.swarmInfo
                part.backgroundColor = theme.swarmInfo.opacity(0.12)
                result.append(part)
            } else if core.hasPrefix("`") && core.hasSuffix("`") && core.count > 2 {
                var part = AttributedString(String(core.dropFirst().dropLast()))
                part.font = .code(.xs)
                part.backgroundColor = theme.swarmFill
                result.append(part)
            } else if !core.isEmpty {
                result.append(AttributedString(core))
            }
            if !suffix.isEmpty { result.append(AttributedString(suffix)) }
        }
        return result
    }
}

// MARK: - Members Tab

/// SwarmMembersView renders the grouped roster (Coordinator, Active, Standing by,
/// Retired) with 2x pixel bee avatar tiles, status tags, tags, and shimmering live activity.
struct SwarmMembersView: View {
    var snapshot: SwarmSnapshot
    @State private var query: String = ""
    @State private var retiredOpen: Bool = false
    @Environment(\.theme) private var theme

    private func matches(_ m: SwarmMember) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        return m.name.lowercased().contains(q)
            || m.title.lowercased().contains(q)
            || m.model.lowercased().contains(q)
            || (m.activity?.lowercased().contains(q) ?? false)
            || m.now.lowercased().contains(q)
    }

    var body: some View {
        let coord = snapshot.members.first { $0.isCoordinator && matches($0) }
        let workers = snapshot.members.filter { !$0.isCoordinator && matches($0) }
        let active = workers.filter { !$0.isKilled && ($0.status == .needsYou || $0.status == .working || $0.status == .waitingOn || $0.status == .issue) }
        let standby = workers.filter { !$0.isKilled && $0.status == .parked }
        let retired = workers.filter(\.isKilled)

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Search bar
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.mutedForeground)
                    TextField("Search members", text: $query)
                        .textFieldStyle(.plain)
                        .font(.ui(.sm))
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.swarmField))

                if let coord {
                    memberRow(coord)
                    Separator()
                }

                if !active.isEmpty {
                    groupSection("ACTIVE", count: active.count, list: active)
                }

                if !standby.isEmpty {
                    groupSection("STANDING BY", count: standby.count, list: standby)
                }

                if !retired.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Separator()
                        Button {
                            withMotion(Motion.smooth) { retiredOpen.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Text("RETIRED")
                                    .font(.system(size: 11, weight: .semibold))
                                    .tracking(0.5)
                                    .foregroundStyle(theme.mutedForeground)
                                Text("\(retired.count)")
                                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                                    .foregroundStyle(theme.swarmFaint)
                                Spacer()
                                Chevron(isOpen: retiredOpen)
                                    .foregroundStyle(theme.swarmFaint)
                            }
                            .frame(height: 26)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if retiredOpen {
                            VStack(spacing: 2) {
                                ForEach(retired) { m in memberRow(m) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func groupSection(_ title: String, count: Int, list: [SwarmMember]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(theme.mutedForeground)
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.swarmFaint)
            }
            VStack(spacing: 2) {
                ForEach(list) { m in memberRow(m) }
            }
        }
    }

    private func memberRow(_ m: SwarmMember) -> some View {
        let meta = [m.model.isEmpty ? nil : m.model,
                    m.lastSeq > 0 ? "#\(m.lastSeq)" : (m.posts > 0 ? "\(m.posts) posts" : nil)]
            .compactMap { $0 }
            .joined(separator: " · ")

        return HStack(alignment: .top, spacing: 12) {
            SwarmBeeTile(name: m.isCoordinator ? "coordinator" : m.name,
                         status: m.status,
                         size: .memberRow,
                         showStatusDot: !m.isKilled && m.status != .parked)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("@\(m.isCoordinator ? "coordinator" : m.name)")
                        .font(.ui(.sm, .semibold))
                        .foregroundStyle(theme.foreground)
                        .strikethrough(m.isKilled)
                    statusTag(m)
                    Spacer(minLength: 4)
                    if !meta.isEmpty {
                        Text(meta)
                            .font(.code(.xs))
                            .foregroundStyle(theme.swarmFaint)
                            .lineLimit(1)
                    }
                }

                if !m.isCoordinator && !m.title.isEmpty && m.status != .parked && !m.isKilled {
                    Text(m.title)
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(1)
                }

                if m.ownerHost != nil || m.workspace != nil || !m.channels.isEmpty {
                    HStack(spacing: 4) {
                        if let host = m.ownerHost { memberTag(host) }
                        if let ws = m.workspace { memberTag(ws) }
                        if !m.channels.isEmpty {
                            memberTag(m.channels.map { "#\($0)" }.joined(separator: " "))
                        }
                    }
                    .padding(.top, 2)
                }

                if let act = m.activity, m.status == .working || (m.isCoordinator && m.status == .needsYou) {
                    Text(act)
                        .font(m.activityIsThinking ? .ui(.sm).italic() : .ui(.sm))
                        .foregroundStyle(theme.foreground.opacity(0.85))
                        .lineLimit(1)
                        .shimmer(true)
                        .padding(.top, 2)
                } else if !m.now.isEmpty {
                    Text(m.now)
                        .font(.ui(.sm))
                        .foregroundStyle(m.status == .parked || m.isKilled ? theme.mutedForeground : theme.foreground.opacity(0.8))
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .opacity(m.isKilled ? 0.68 : 1)
        .background(RoundedRectangle(cornerRadius: 10).fill(.clear))
    }

    @ViewBuilder
    private func statusTag(_ m: SwarmMember) -> some View {
        if m.isCoordinator {
            switch m.status {
            case .needsYou:
                Text("Needs you").font(.ui(.xs, .medium)).foregroundStyle(theme.swarmWarning)
            case .working:
                Text("Coordinator · Working").font(.ui(.xs, .medium)).foregroundStyle(theme.swarmInfo)
            default:
                Text("Coordinator").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            }
        } else if m.isKilled {
            Text(m.title.isEmpty ? "Retired" : m.title).font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
        } else {
            switch m.status {
            case .issue:
                Text("Stuck").font(.ui(.xs, .medium)).foregroundStyle(theme.swarmError)
            case .working:
                Text("Working").font(.ui(.xs, .medium)).foregroundStyle(theme.swarmInfo)
            case .waitingOn:
                Text("Waiting on @\(m.waitingOn ?? "coordinator")")
                    .font(.ui(.xs, .medium))
                    .foregroundStyle(theme.swarmWarning)
            case .needsYou:
                Text("Needs you").font(.ui(.xs, .medium)).foregroundStyle(theme.swarmWarning)
            case .parked, .retired:
                if !m.title.isEmpty {
                    Text(m.title).font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
                }
            }
        }
    }

    private func memberTag(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10.5))
            .foregroundStyle(theme.mutedForeground)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Capsule().fill(theme.secondary.opacity(0.75)))
            .lineLimit(1)
    }
}

// MARK: - Graph Tab (Hive Map + Mentions Graph + Replay Bar)

/// SwarmGraphView wraps the replay player toolbar and switches between the
/// honeycomb Hive map and the Mentions directed graph.
struct SwarmGraphView: View {
    var snapshot: SwarmSnapshot
    @State var mode: SwarmGraphMode
    @State var replayIndex: Int? // nil = Live
    @State private var isPlaying: Bool = false
    @State private var hideInactive: Bool = false
    @State private var expandAll: Bool = false
    @State private var selectedThreadID: String? = nil
    @Environment(\.theme) private var theme

    init(snapshot: SwarmSnapshot, mode: SwarmGraphMode = .hive, replayIndex: Int? = nil) {
        self.snapshot = snapshot
        _mode = State(initialValue: mode)
        _replayIndex = State(initialValue: replayIndex)
    }

    private var nonControlPosts: [SwarmPost] {
        snapshot.posts.filter { !$0.isControl }
    }

    private var effectiveCount: Int {
        if let idx = replayIndex {
            return max(1, min(idx + 1, nonControlPosts.count))
        }
        return nonControlPosts.count
    }

    private var currentPost: SwarmPost? {
        guard let idx = replayIndex, idx >= 0, idx < nonControlPosts.count else {
            return nonControlPosts.last
        }
        return nonControlPosts[idx]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                replayPlayer
                if mode == .hive {
                    SwarmHiveMapView(
                        snapshot: snapshot,
                        activePost: currentPost,
                        selectedThreadID: $selectedThreadID
                    )
                } else {
                    SwarmMentionsGraphView(
                        snapshot: snapshot,
                        posts: Array(nonControlPosts.prefix(effectiveCount)),
                        currentPost: replayIndex != nil ? currentPost : nil,
                        hideInactive: hideInactive,
                        expandAll: expandAll
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
    }

    private var replayPlayer: some View {
        let total = max(1, nonControlPosts.count)
        let sliderBinding = Binding<Double>(
            get: { Double(replayIndex ?? (total - 1)) },
            set: { val in
                let i = Int(round(val))
                replayIndex = (i >= total - 1) ? nil : i
            }
        )

        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    transportBtn("backward.end.fill") { replayIndex = 0 }
                    transportBtn("chevron.left") {
                        let cur = replayIndex ?? (total - 1)
                        replayIndex = max(0, cur - 1)
                    }
                    Button {
                        withMotion(Motion.snappy) { isPlaying.toggle() }
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.foreground)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(theme.swarmFill))
                    }
                    .buttonStyle(.plain)
                    transportBtn("chevron.right") {
                        if let cur = replayIndex {
                            replayIndex = (cur + 1 >= total - 1) ? nil : cur + 1
                        }
                    }
                }

                Slider(value: sliderBinding, in: 0...Double(max(1, total - 1)))
                    .controlSize(.mini)

                Button {
                    withMotion(Motion.snappy) { replayIndex = nil; isPlaying = false }
                } label: {
                    HStack(spacing: 4) {
                        SwarmLiveDot(live: replayIndex == nil)
                        Text("Live")
                            .font(.ui(.xs, replayIndex == nil ? .medium : .regular))
                            .foregroundStyle(replayIndex == nil ? theme.foreground : theme.mutedForeground)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Capsule().fill(replayIndex == nil ? theme.swarmFill : .clear))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                if let p = currentPost {
                    Text(replayIndex == nil ? "\(total) posts · live" : "Post \(effectiveCount) of \(total) (#\(p.seq)) · @\(p.agent)")
                        .font(.ui(.xs).monospacedDigit())
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                // Segmented Hive / Mentions picker
                HStack(spacing: 2) {
                    ForEach(SwarmGraphMode.allCases, id: \.self) { m in
                        let on = mode == m
                        Button {
                            withMotion(Motion.snappy) { mode = m }
                        } label: {
                            Text(m.rawValue)
                                .font(.ui(.xs, on ? .medium : .regular))
                                .foregroundStyle(on ? theme.foreground : theme.mutedForeground)
                                .padding(.horizontal, 9)
                                .frame(height: 22)
                                .background(RoundedRectangle(cornerRadius: 5).fill(on ? theme.background : .clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.swarmFill))

                if mode == .mentions {
                    Toggle("Hide inactive", isOn: $hideInactive)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.mutedForeground)
                    Toggle("Expand @all", isOn: $expandAll)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.mutedForeground)
                }
            }
        }
    }

    private func transportBtn(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.mutedForeground)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 5).fill(.clear))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Hive Honeycomb Map (ported from hive.js)

/// SwarmHiveMapView draws threads as flat-top honeycomb cells around the
/// coordinator's center cell, with progress borders, worker bees positioned
/// inside each cell, dashed amber waiting arrows, and a blue message beam.
struct SwarmHiveMapView: View {
    var snapshot: SwarmSnapshot
    var activePost: SwarmPost?
    @Binding var selectedThreadID: String?
    @Environment(\.theme) private var theme

    private static let ring: [(Int, Int)] = [(0,-1), (1,-1), (1,0), (0,1), (-1,1), (-1,0)]
    private static let fewSlots: [Int: [Int]] = [1:[0], 2:[5,1], 3:[0,2,4], 4:[5,1,4,2], 5:[5,0,1,4,2]]

    private struct CellModel: Identifiable {
        var id: String
        var title: String
        var goal: String
        var done: Int
        var total: Int
        var bees: [String]
        var q: Int
        var r: Int
    }

    private var cells: [CellModel] {
        let threads = snapshot.threads
        let n = threads.count
        let slots: [(Int, Int)]
        if n <= 5, let pick = Self.fewSlots[n] {
            slots = pick.map { Self.ring[$0] }
        } else {
            slots = Array(Self.ring.prefix(min(6, n)))
        }
        let workers = snapshot.members.filter { !$0.isCoordinator && !$0.isKilled }.map(\.name)
        var homed = Set<String>()
        var out: [CellModel] = []
        for (i, t) in threads.prefix(slots.count).enumerated() {
            let ws = t.workstreamIDs.compactMap { id in snapshot.workstreams.first { $0.id == id } }
            let done = ws.filter { $0.state == .done }.count
            var cellBees: [String] = []
            for w in workers where !homed.contains(w) {
                if ws.contains(where: { $0.owners.contains(w) }) {
                    cellBees.append(w)
                    homed.insert(w)
                }
            }
            out.append(CellModel(id: t.id, title: t.title, goal: t.goal,
                                 done: done, total: max(1, ws.count),
                                 bees: cellBees, q: slots[i].0, r: slots[i].1))
        }
        return out
    }

    private func hexPath(cx: CGFloat, cy: CGFloat, r: CGFloat, startDeg: CGFloat = 0) -> Path {
        var p = Path()
        for k in 0..<6 {
            let a = (startDeg + 60 * CGFloat(k)) * .pi / 180
            let pt = CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    var body: some View {
        let k = sqrt(3.0) / 2.0
        let cellList = cells
        let width: CGFloat = 608
        let height: CGFloat = 330
        let gap: CGFloat = 6
        let ys: [CGFloat] = [0] + cellList.map { 2 * k * (CGFloat($0.r) + CGFloat($0.q) / 2) }
        let minY = ys.min() ?? 0
        let maxY = ys.max() ?? 0
        let spanY = maxY - minY + 2 * k
        let R: CGFloat = min(84, floor(((height - 10) / spanY) - gap / 2))
        let G = R + gap / 2
        let ox = width / 2
        let oy = (height - (maxY - minY) * G) / 2 - minY * G

        let totalDone = snapshot.workstreams.filter { $0.state == .done }.count
        let totalCount = max(1, snapshot.workstreams.count)
        let coordNeedsYou = snapshot.member("coordinator")?.status == .needsYou

        // Precompute bee anchor coordinates for arrows and overlay sprites.
        var beePos: [String: CGPoint] = ["coordinator": CGPoint(x: ox, y: oy - R * 0.14)]
        for c in cellList {
            let cx = ox + 1.5 * CGFloat(c.q) * G
            let cy = oy + 2 * k * (CGFloat(c.r) + CGFloat(c.q) / 2) * G
            let shown = min(c.bees.count, 3)
            for (bi, name) in c.bees.prefix(3).enumerated() {
                let spread: CGFloat = shown == 1 ? 0 : min(38, R * 0.50)
                let bx = cx + (CGFloat(bi) - CGFloat(shown - 1) / 2) * spread
                let by = cy + R * 0.17
                beePos[name] = CGPoint(x: bx, y: by)
            }
        }

        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                // Vector honeycomb cells, progress perimeter arcs, waiting arrows & message beams
                Canvas { ctx, _ in
                    // Center Coordinator cell
                    drawHexCell(ctx: &ctx, cx: ox, cy: oy, r: R,
                                fraction: CGFloat(totalDone) / CGFloat(totalCount),
                                selected: false)

                    // Surrounding thread cells
                    for c in cellList {
                        let cx = ox + 1.5 * CGFloat(c.q) * G
                        let cy = oy + 2 * k * (CGFloat(c.r) + CGFloat(c.q) / 2) * G
                        let frac = CGFloat(c.done) / CGFloat(max(1, c.total))
                        let isSel = selectedThreadID == c.id
                        drawHexCell(ctx: &ctx, cx: cx, cy: cy, r: R,
                                    fraction: frac, selected: isSel)
                    }

                    // Dashed amber waiting arrows (from waiting bee -> awaited member)
                    for m in snapshot.members where m.status == .waitingOn {
                        if let waiter = m.waitingOn,
                           let a = beePos[m.name], let b = beePos[waiter] {
                            drawCurvedLink(ctx: &ctx, from: a, to: b,
                                           padA: 24, padB: waiter == "coordinator" ? 32 : 24,
                                           color: theme.swarmWarning.opacity(0.76),
                                           dashed: true, arrow: true, dot: false)
                        }
                    }

                    // Blue message beam for the active/newest post
                    if let post = activePost, let fromPt = beePos[post.agent] {
                        for target in post.mentions {
                            if let toPt = beePos[target] {
                                let downPadA: CGFloat = toPt.y > fromPt.y + 20 ? 31 : 24
                                drawCurvedLink(ctx: &ctx, from: fromPt, to: toPt,
                                               padA: post.agent == "coordinator" ? 32 : downPadA,
                                               padB: target == "coordinator" ? 30 : 24,
                                               color: theme.swarmInfo.opacity(0.78),
                                               dashed: false, arrow: false, dot: true)
                            }
                        }
                    }
                }
                .frame(width: width, height: height)

                // Center coordinator labels
                VStack(spacing: 1) {
                    Text("Coordinator")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.foreground)
                    Text(coordNeedsYou ? "Needs you" : "\(totalDone) of \(totalCount) done")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(coordNeedsYou ? theme.swarmWarning : theme.mutedForeground)
                }
                .position(x: ox, y: oy + R * 0.44)

                // Thread cell hit areas & titles
                ForEach(cellList) { c in
                    let cx = ox + 1.5 * CGFloat(c.q) * G
                    let cy = oy + 2 * k * (CGFloat(c.r) + CGFloat(c.q) / 2) * G
                    Button {
                        withMotion(Motion.snappy) {
                            selectedThreadID = selectedThreadID == c.id ? nil : c.id
                        }
                    } label: {
                        VStack(spacing: 1) {
                            Text(c.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(theme.foreground)
                                .lineLimit(1)
                            Text("\(c.done)/\(c.total)")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(theme.mutedForeground)
                        }
                        .frame(width: R * 1.38)
                    }
                    .buttonStyle(.plain)
                    .position(x: cx, y: cy - k * R + 27)
                }

                // Coordinator queen bee
                if let pt = beePos["coordinator"] {
                    let st = snapshot.member("coordinator")?.status ?? .working
                    SwarmBeeSprite(name: "coordinator", status: st, pixelScale: 2.2)
                        .position(x: pt.x, y: pt.y)
                }

                // Worker bees inside their cells
                ForEach(cellList) { c in
                    ForEach(c.bees.prefix(3), id: \.self) { name in
                        if let pt = beePos[name], let m = snapshot.member(name) {
                            VStack(spacing: 1) {
                                ZStack(alignment: .topTrailing) {
                                    SwarmBeeSprite(name: name, status: m.status, pixelScale: 1.5)
                                        .rotationEffect(.degrees(m.status == .waitingOn ? -12 : 0))
                                    if let dotCol = beeCornerDot(m.status) {
                                        Circle()
                                            .fill(dotCol)
                                            .frame(width: 7, height: 7)
                                            .overlay(Circle().stroke(theme.card, lineWidth: 1.5))
                                            .offset(x: 2, y: -2)
                                    }
                                }
                                Text(name)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(theme.mutedForeground)
                                    .lineLimit(1)
                            }
                            .position(x: pt.x, y: pt.y + 4)
                        }
                    }
                }
            }
            .frame(width: width, height: height)

            // Legend
            HStack(spacing: 16) {
                legendLine("Tasks done", color: theme.swarmSuccess, dashed: false, arrow: false)
                legendLine("Message just sent", color: theme.swarmInfo, dashed: false, arrow: false)
                legendLine("Waiting on", color: theme.swarmWarning, dashed: true, arrow: true)
                Spacer()
            }
            .font(.system(size: 11))
            .foregroundStyle(theme.mutedForeground)

            // Selected thread detail card (when a cell is tapped)
            if let selID = selectedThreadID, let sel = cellList.first(where: { $0.id == selID }) {
                selectedThreadCard(sel)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    private func drawHexCell(ctx: inout GraphicsContext, cx: CGFloat, cy: CGFloat, r: CGFloat,
                             fraction: CGFloat, selected: Bool) {
        let path = hexPath(cx: cx, cy: cy, r: r, startDeg: 0)
        let fill: Color
        if selected {
            fill = theme.card.mix(with: theme.swarmInfo, by: 0.10)
        } else if fraction >= 1 {
            fill = theme.card.mix(with: theme.swarmSuccess, by: 0.09)
        } else {
            fill = theme.card
        }
        ctx.fill(path, with: .color(fill))
        ctx.stroke(path, with: .color(theme.border), lineWidth: 1)

        if fraction > 0 {
            let progPath = hexPath(cx: cx, cy: cy, r: r - 2, startDeg: -120)
                .trimmedPath(from: 0, to: min(1, fraction))
            ctx.stroke(progPath, with: .color(theme.swarmSuccess),
                       style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
        }
        if selected {
            let ring = hexPath(cx: cx, cy: cy, r: r + 1.5, startDeg: 0)
            ctx.stroke(ring, with: .color(theme.swarmInfo),
                       style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
        }
    }

    private func drawCurvedLink(ctx: inout GraphicsContext, from a: CGPoint, to b: CGPoint,
                                padA: CGFloat, padB: CGFloat, color: Color,
                                dashed: Bool, arrow: Bool, dot: Bool) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = max(1, hypot(dx, dy))
        guard len > padA + padB + 8 else { return }
        let vx = dx / len, vy = dy / len
        let s = CGPoint(x: a.x + vx * padA, y: a.y + vy * padA)
        let e = CGPoint(x: b.x - vx * padB, y: b.y - vy * padB)
        let bend = min(24, (len - padA - padB) * 0.22)
        let ctrl = CGPoint(x: (s.x + e.x) / 2 - vy * bend, y: (s.y + e.y) / 2 + vx * bend)

        var path = Path()
        path.move(to: s)
        path.addQuadCurve(to: e, control: ctrl)
        ctx.stroke(path, with: .color(color),
                   style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: dashed ? [4, 4] : []))

        if arrow {
            let tx = e.x - ctrl.x, ty = e.y - ctrl.y
            let tl = max(1, hypot(tx, ty))
            let ux = tx / tl, uy = ty / tl
            let bx = e.x - ux * 8, by = e.y - uy * 8
            var head = Path()
            head.move(to: e)
            head.addLine(to: CGPoint(x: bx - uy * 3.5, y: by + ux * 3.5))
            head.addLine(to: CGPoint(x: bx + uy * 3.5, y: by - ux * 3.5))
            head.closeSubpath()
            ctx.fill(head, with: .color(color))
        }

        if dot {
            let dRect = CGRect(x: e.x - 3, y: e.y - 3, width: 6, height: 6)
            ctx.fill(Path(ellipseIn: dRect), with: .color(color))
        }
    }

    private func beeCornerDot(_ st: SwarmMemberStatus) -> Color? {
        switch st {
        case .waitingOn, .needsYou: theme.swarmWarning
        case .issue: theme.swarmError
        case .parked: theme.swarmSuccess
        default: nil
        }
    }

    private func legendLine(_ label: String, color: Color, dashed: Bool, arrow: Bool = false) -> some View {
        HStack(spacing: 6) {
            ZStack(alignment: .trailing) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: 4))
                    p.addLine(to: CGPoint(x: arrow ? 14 : 18, y: 4))
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.8, dash: dashed ? [3.5, 3] : []))
                if arrow {
                    Path { p in
                        p.move(to: CGPoint(x: 19, y: 4))
                        p.addLine(to: CGPoint(x: 13, y: 1))
                        p.addLine(to: CGPoint(x: 13, y: 7))
                        p.closeSubpath()
                    }
                    .fill(color)
                }
            }
            .frame(width: arrow ? 19 : 18, height: 8)
            Text(label)
        }
    }

    private func selectedThreadCard(_ c: CellModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).font(.ui(.base, .semibold))
                    if !c.goal.isEmpty {
                        Text(c.goal).font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
                    }
                }
                Spacer()
                Text("\(c.done) of \(c.total) done")
                    .font(.ui(.xs).monospacedDigit())
                    .foregroundStyle(theme.mutedForeground)
                Button {
                    withMotion(Motion.snappy) { selectedThreadID = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.mutedForeground)
                }
                .buttonStyle(.plain)
            }
            ForEach(c.bees, id: \.self) { name in
                if let m = snapshot.member(name) {
                    HStack(spacing: 10) {
                        SwarmBeeSprite(name: name, status: m.status, pixelScale: 1.5)
                        Text("@\(name)").font(.ui(.sm, .semibold))
                        Text(m.title).font(.ui(.xs)).foregroundStyle(theme.mutedForeground).lineLimit(1)
                        Spacer()
                        Text(m.status == .working ? "Working" : m.status == .waitingOn ? "Waiting" : "Done")
                            .font(.ui(.xs, .medium))
                            .foregroundStyle(m.status == .working ? theme.swarmInfo : m.status == .waitingOn ? theme.swarmWarning : theme.swarmSuccess)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
        .hairline(radius: 12)
    }
}

// MARK: - Mentions Directed Graph (ported from app.js)

/// SwarmMentionsGraphView places members on an ellipse (coordinator at top),
/// renders curved weighted @mention edges with arrowheads and counts, @all
/// broadcast badges, a legend, and an optional replay caption card.
struct SwarmMentionsGraphView: View {
    var snapshot: SwarmSnapshot
    var posts: [SwarmPost]
    var currentPost: SwarmPost?
    var hideInactive: Bool = false
    var expandAll: Bool = false
    @Environment(\.theme) private var theme

    private struct EdgeKey: Hashable {
        let from: String
        let to: String
    }

    private struct EdgeCount {
        var direct = 0
        var viaAll = 0
        var total: Int { direct + viaAll }
    }

    var body: some View {
        let visibleMembers = snapshot.members.filter { m in
            !hideInactive || !m.isKilled
        }
        let memberNames = visibleMembers.map(\.name)
        var edges: [EdgeKey: EdgeCount] = [:]
        var broadcasts: [String: Int] = [:]

        for p in posts {
            if p.isAll {
                broadcasts[p.agent, default: 0] += 1
                if expandAll {
                    for target in memberNames where target != p.agent {
                        edges[EdgeKey(from: p.agent, to: target), default: EdgeCount()].viaAll += 1
                    }
                }
            }
            for target in p.mentions where target != p.agent {
                edges[EdgeKey(from: p.agent, to: target), default: EdgeCount()].direct += 1
            }
        }

        let maxCount = max(1, edges.values.map(\.total).max() ?? 1)
        let width: CGFloat = 608
        let height: CGFloat = 248
        let cx = width / 2
        let cy = height / 2 + 2
        let rx: CGFloat = 208
        let ry: CGFloat = 88

        var nodePos: [String: CGPoint] = [:]
        var nodeWidth: [String: CGFloat] = [:]
        for (i, m) in visibleMembers.enumerated() {
            let angle = -CGFloat.pi / 2 + (2 * CGFloat.pi * CGFloat(i)) / CGFloat(max(1, visibleMembers.count))
            nodePos[m.name] = CGPoint(x: cx + rx * cos(angle), y: cy + ry * sin(angle))
            nodeWidth[m.name] = max(92, min(148, 56 + CGFloat(m.name.count) * 6.8))
        }

        return VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                // Curved weighted edges + arrowheads + count badges
                Canvas { ctx, _ in
                    for (key, ec) in edges {
                        guard let a = nodePos[key.from], let b = nodePos[key.to] else { continue }
                        let wa = nodeWidth[key.from] ?? 100
                        let wb = nodeWidth[key.to] ?? 100
                        let isCur = currentPost?.agent == key.from && (currentPost?.mentions.contains(key.to) ?? false)
                        let viaAllOnly = ec.direct == 0 && ec.viaAll > 0

                        let dx = b.x - a.x, dy = b.y - a.y
                        let len = max(1, hypot(dx, dy))
                        let nx = -dy / len, ny = dx / len
                        let bend: CGFloat = 22
                        let mx = (a.x + b.x) / 2 + nx * bend
                        let my = (a.y + b.y) / 2 + ny * bend
                        let ctrl = CGPoint(x: mx, y: my)

                        func trim(_ p: CGPoint, w: CGFloat, toward q: CGPoint) -> CGPoint {
                            let tx = q.x - p.x, ty = q.y - p.y
                            let l = max(1, hypot(tx, ty))
                            let ux = tx / l, uy = ty / l
                            let toBorder = min(ux != 0 ? (w / 2) / abs(ux) : .infinity,
                                               uy != 0 ? (15.0) / abs(uy) : .infinity)
                            let t = min(0.45 * l, toBorder + 4)
                            return CGPoint(x: p.x + ux * t, y: p.y + uy * t)
                        }

                        let s1 = trim(a, w: wa, toward: ctrl)
                        let e1 = trim(b, w: wb, toward: ctrl)
                        var path = Path()
                        path.move(to: s1)
                        path.addQuadCurve(to: e1, control: ctrl)

                        let strokeW = 1.2 + (CGFloat(ec.total) / CGFloat(maxCount)) * 2.2
                        let opacity: Double = isCur ? 0.88 : (viaAllOnly ? 0.22 : 0.34)
                        let edgeCol = isCur ? theme.swarmInfo : theme.foreground.opacity(opacity)
                        ctx.stroke(path, with: .color(edgeCol),
                                   style: StrokeStyle(lineWidth: strokeW, lineCap: .round,
                                                      dash: viaAllOnly ? [4, 4] : []))

                        // Arrowhead
                        let tx = e1.x - ctrl.x, ty = e1.y - ctrl.y
                        let tl = max(1, hypot(tx, ty))
                        let ux = tx / tl, uy = ty / tl
                        let bx = e1.x - ux * 7, by = e1.y - uy * 7
                        var head = Path()
                        head.move(to: e1)
                        head.addLine(to: CGPoint(x: bx - uy * 3.2, y: by + ux * 3.2))
                        head.addLine(to: CGPoint(x: bx + uy * 3.2, y: by - ux * 3.2))
                        head.closeSubpath()
                        ctx.fill(head, with: .color(isCur ? theme.swarmInfo : theme.foreground.opacity(0.48)))

                        // Travelling dot on active replay edge
                        if isCur {
                            let mid = CGPoint(x: 0.25 * s1.x + 0.5 * ctrl.x + 0.25 * e1.x,
                                              y: 0.25 * s1.y + 0.5 * ctrl.y + 0.25 * e1.y)
                            ctx.fill(Path(ellipseIn: CGRect(x: mid.x - 3.5, y: mid.y - 3.5, width: 7, height: 7)),
                                     with: .color(theme.foreground))
                        }

                        // Count label at curve midpoint
                        if ec.total > 1 {
                            let lp = CGPoint(x: 0.25 * s1.x + 0.5 * ctrl.x + 0.25 * e1.x,
                                             y: 0.25 * s1.y + 0.5 * ctrl.y + 0.25 * e1.y)
                            let pill = CGRect(x: lp.x - 9, y: lp.y - 7, width: 18, height: 14)
                            ctx.fill(Path(roundedRect: pill, cornerRadius: 4), with: .color(theme.background))
                            ctx.draw(Text("\(ec.total)").font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(theme.mutedForeground),
                                     at: lp)
                        }
                    }
                }
                .frame(width: width, height: height)

                // Pill nodes
                ForEach(visibleMembers) { m in
                    if let pt = nodePos[m.name] {
                        let isHot = currentPost?.agent == m.name || (currentPost?.mentions.contains(m.name) ?? false)
                        let bcast = broadcasts[m.name] ?? 0
                        HStack(spacing: 5) {
                            SwarmBeeSprite(name: m.isCoordinator ? "coordinator" : m.name,
                                           status: m.isKilled ? .retired : .parked,
                                           pixelScale: 1, animate: false, asleep: false)
                            Circle()
                                .fill(m.status == .working ? theme.swarmSuccess : (m.isKilled ? theme.swarmFaint : .clear))
                                .overlay(Circle().strokeBorder(m.status == .working || m.isKilled ? .clear : theme.swarmFaint, lineWidth: 1.4))
                                .frame(width: 6, height: 6)
                            Text(m.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(m.isKilled ? theme.mutedForeground : theme.foreground)
                                .strikethrough(m.isKilled)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(Capsule(style: .circular).fill(isHot ? theme.swarmFill : theme.background))
                        .overlay {
                            let strokeColor = isHot ? theme.foreground : theme.foreground.opacity(0.24)
                            let lineWidth: CGFloat = isHot ? 1.5 : 1
                            if m.isKilled {
                                Capsule(style: .circular).strokeBorder(
                                    strokeColor,
                                    style: StrokeStyle(lineWidth: lineWidth, dash: [2, 2])
                                )
                            } else {
                                Capsule(style: .circular).strokeBorder(strokeColor, lineWidth: lineWidth)
                            }
                        }
                        .overlay(alignment: .topTrailing) {
                            if bcast > 0 && !expandAll {
                                Text("@all \(bcast)")
                                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(theme.mutedForeground)
                                    .padding(.horizontal, 5)
                                    .frame(height: 14)
                                    .background(Capsule().fill(theme.background))
                                    .overlay(Capsule().strokeBorder(theme.foreground.opacity(0.2), lineWidth: 1))
                                    .offset(x: 8, y: -7)
                            }
                        }
                        .position(x: pt.x, y: pt.y)
                    }
                }
            }
            .frame(width: width, height: height)

            // Legend
            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Rectangle().fill(theme.mutedForeground).frame(width: 16, height: 1.5)
                    Text("@mention, width = count")
                }
                HStack(spacing: 5) {
                    Path { p in p.move(to: .init(x: 0, y: 4)); p.addLine(to: .init(x: 16, y: 4)) }
                        .stroke(theme.mutedForeground, style: StrokeStyle(lineWidth: 1.5, dash: [3.5, 2.5]))
                        .frame(width: 16, height: 8)
                    Text("via @all")
                }
                HStack(spacing: 5) {
                    Text("@all 2")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5).frame(height: 14)
                        .background(Capsule().fill(theme.swarmFill))
                    Text("@all posts")
                }
                Spacer()
            }
            .font(.system(size: 11))
            .foregroundStyle(theme.mutedForeground)

            // Replay caption card
            if let cap = currentPost ?? posts.last {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(cap.agent).font(.ui(.xs, .semibold))
                        if !cap.mentions.isEmpty {
                            Text("→ " + cap.mentions.map { "@\($0)" }.joined(separator: " "))
                                .font(.ui(.xs))
                                .foregroundStyle(theme.mutedForeground)
                        }
                        Spacer()
                        Text("#\(cap.seq) · \(cap.time)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(theme.mutedForeground)
                    }
                    SwarmFormattedPostText(text: cap.text)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.swarmFill))
            }
        }
    }
}

// MARK: - Raw Tab

/// SwarmRawView shows the on-disk members.json / board.jsonl / plan.json view with copy.
struct SwarmRawView: View {
    var snapshot: SwarmSnapshot
    @State private var selectedFile = 0
    @Environment(\.theme) private var theme

    private let files = ["members.json", "board.jsonl", "plan.json"]

    private var rawContent: String {
        switch selectedFile {
        case 0:
            let rows = snapshot.members.map { m in
                "    \"\(m.name)\": {\"role\": \"\(m.role)\", \"status\": \"\(m.status.rawValue)\", \"model\": \"\(m.model)\", \"posts\": \(m.posts)}"
            }.joined(separator: ",\n")
            return "{\n  \"title\": \"\(snapshot.title)\",\n  \"members\": {\n\(rows)\n  }\n}"
        case 1:
            return snapshot.posts.map { p in
                "{\"seq\":\(p.seq),\"agent\":\"\(p.agent)\",\"channel\":\"\(p.channel)\",\"text\":\"\(p.text.prefix(72))\"}"
            }.joined(separator: "\n")
        default:
            return "{\n  \"goal\": {\"title\": \"\(snapshot.goalTitle)\", \"line\": \"\(snapshot.goalLine)\"},\n  \"threads\": \(snapshot.threads.count)\n}"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 2) {
                    ForEach(Array(files.enumerated()), id: \.offset) { idx, name in
                        let on = selectedFile == idx
                        Button {
                            withMotion(Motion.snappy) { selectedFile = idx }
                        } label: {
                            Text(name)
                                .font(.code(.xs))
                                .foregroundStyle(on ? theme.foreground : theme.mutedForeground)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(RoundedRectangle(cornerRadius: 5).fill(on ? theme.background : .clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.swarmFill))
                Spacer()
                CopyButton(text: rawContent)
            }

            Text("~/.gemini/antigravity/brain/…/.system_generated/swarm/\(files[selectedFile])")
                .font(.code(.xs))
                .foregroundStyle(theme.mutedForeground)
                .lineLimit(1)
                .truncationMode(.middle)

            ScrollView {
                Text(rawContent)
                    .font(.code(.xs))
                    .foregroundStyle(theme.foreground.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.swarmFill))
        }
        .padding(16)
    }
}

// MARK: - First-Run Starting / Onboarding View (ported from hive.js onboardView)

/// SwarmOnboardingView renders the first-run diagram where the coordinator
/// sends gold task dots along dashed Bezier paths to three bobbing worker bees.
struct SwarmOnboardingView: View {
    var workers: [String] = ["docs", "fixer", "verifier"]
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            // Animated coordinator -> 3 workers Bezier stage
            TimelineView(.animation) { tl in
                let t = reduceMotion ? 0.35 : tl.date.timeIntervalSinceReferenceDate
                let ys: [CGFloat] = [28, 74, 120]
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, _ in
                        for (i, y) in ys.enumerated() {
                            var p = Path()
                            p.move(to: CGPoint(x: 78, y: 74))
                            p.addCurve(to: CGPoint(x: 230, y: y),
                                       control1: CGPoint(x: 146, y: 74),
                                       control2: CGPoint(x: 158, y: y))
                            ctx.stroke(p, with: .color(theme.foreground.opacity(theme.isDark ? 0.16 : 0.18)),
                                       style: StrokeStyle(lineWidth: 1.5, dash: [3, 5]))

                            // Outbound coordinator gold dot & inbound worker color dot
                            let uOut = ((t + Double(i) * 0.8) / 2.4).truncatingRemainder(dividingBy: 1.0)
                            let uIn = 1.0 - (((t + Double(i) * 0.8 + 1.2) / 2.4).truncatingRemainder(dividingBy: 1.0))
                            let ptOut = cubicPoint(p0: CGPoint(x: 78, y: 74),
                                                   p1: CGPoint(x: 146, y: 74),
                                                   p2: CGPoint(x: 158, y: y),
                                                   p3: CGPoint(x: 230, y: y), t: uOut)
                            let ptIn = cubicPoint(p0: CGPoint(x: 78, y: 74),
                                                  p1: CGPoint(x: 146, y: 74),
                                                  p2: CGPoint(x: 158, y: y),
                                                  p3: CGPoint(x: 230, y: y), t: uIn)
                            let oAlpha = sin(uOut * .pi)
                            let iAlpha = sin(uIn * .pi)
                            ctx.fill(Path(ellipseIn: CGRect(x: ptOut.x - 3, y: ptOut.y - 3, width: 6, height: 6)),
                                     with: .color(SwarmBeePalette.accentColor(for: "coordinator").opacity(oAlpha)))
                            ctx.fill(Path(ellipseIn: CGRect(x: ptIn.x - 3, y: ptIn.y - 3, width: 6, height: 6)),
                                     with: .color(SwarmBeePalette.accentColor(for: workers[i]).opacity(iAlpha)))
                        }
                    }
                    .frame(width: 310, height: 148)

                    SwarmBeeTile(name: "coordinator", status: .working, size: .memberRow)
                        .position(x: 48, y: 74)

                    ForEach(Array(workers.prefix(3).enumerated()), id: \.offset) { i, name in
                        let bob = reduceMotion ? 0 : sin(t * 2.4 + Double(i) * 1.1) * 2.5
                        SwarmBeeTile(name: name, status: .working, size: .memberRow)
                            .position(x: 262, y: ys[i] + bob)
                    }
                }
                .frame(width: 310, height: 148)
            }

            Text("Your swarm is starting")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.foreground)

            VStack(alignment: .leading, spacing: 10) {
                stepRow(bee: "coordinator", title: "One goal",
                        detail: "The coordinator splits it into tasks.")
                stepRow(bee: workers[0], title: "Many workers",
                        detail: "Each takes a task, and they run in parallel.")
                stepRow(bee: workers[1], title: "One board",
                        detail: "Updates land here. You step in only when asked.")
            }
            .frame(maxWidth: 340)

            Text("Waiting for the first update")
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground)
                .shimmer(true)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    private func stepRow(bee: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            SwarmBeeTile(name: bee, status: .parked, size: .avatar, asleep: false)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.ui(.sm, .semibold)).foregroundStyle(theme.foreground)
                Text(detail).font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            }
        }
    }

    private func cubicPoint(p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint, t: Double) -> CGPoint {
        let u = CGFloat(1 - t)
        let tt = CGFloat(t)
        let x = u*u*u*p0.x + 3*u*u*tt*p1.x + 3*u*tt*tt*p2.x + tt*tt*tt*p3.x
        let y = u*u*u*p0.y + 3*u*u*tt*p1.y + 3*u*tt*tt*p2.y + tt*tt*tt*p3.y
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Complete Swarm Pane

/// SwarmPane is the complete side-pane container combining SwarmHeader and all
/// five swarm views (Overview, Board, Members, Graph, Raw).
struct SwarmPane: View {
    var snapshot: SwarmSnapshot
    @State var tab: SwarmTab
    @State var graphMode: SwarmGraphMode
    @State var replayIndex: Int?
    var showRawTab: Bool = false
    var expandProgressInitially: Bool = false
    var showGoal: Bool = true
    var showRunning: Bool = true
    var initialOpenThreads: Set<String> = ["t-perf"]
    var showBoardFiltersInitially: Bool = false
    var scrollBoardToBottom: Bool = false

    init(snapshot: SwarmSnapshot,
         tab: SwarmTab = .overview,
         graphMode: SwarmGraphMode = .hive,
         replayIndex: Int? = nil,
         showRawTab: Bool = false,
         expandProgressInitially: Bool = false,
         showGoal: Bool = true,
         showRunning: Bool = true,
         initialOpenThreads: Set<String> = ["t-perf"],
         showBoardFiltersInitially: Bool = false,
         scrollBoardToBottom: Bool = false) {
        self.snapshot = snapshot
        _tab = State(initialValue: tab)
        _graphMode = State(initialValue: graphMode)
        _replayIndex = State(initialValue: replayIndex)
        self.showRawTab = showRawTab
        self.expandProgressInitially = expandProgressInitially
        self.showGoal = showGoal
        self.showRunning = showRunning
        self.initialOpenThreads = initialOpenThreads
        self.showBoardFiltersInitially = showBoardFiltersInitially
        self.scrollBoardToBottom = scrollBoardToBottom
    }

    var body: some View {
        VStack(spacing: 0) {
            SwarmHeader(snapshot: snapshot, tab: $tab, showRawTab: showRawTab)
            Group {
                switch tab {
                case .overview:
                    if snapshot.isStarting {
                        SwarmOnboardingView()
                    } else {
                        SwarmOverviewView(
                            snapshot: snapshot,
                            expandProgressInitially: expandProgressInitially,
                            showGoal: showGoal,
                            showRunning: showRunning,
                            initialOpenThreads: initialOpenThreads,
                            onJumpPost: { _ in withMotion(Motion.snappy) { tab = .board } },
                            onOpenMembers: { withMotion(Motion.snappy) { tab = .members } }
                        )
                    }
                case .board:
                    SwarmBoardView(
                        snapshot: snapshot,
                        showFiltersInitially: showBoardFiltersInitially,
                        scrollToBottom: scrollBoardToBottom
                    )
                case .members:
                    SwarmMembersView(snapshot: snapshot)
                case .graph:
                    SwarmGraphView(snapshot: snapshot, mode: graphMode, replayIndex: replayIndex)
                case .raw:
                    SwarmRawView(snapshot: snapshot)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

// MARK: - Demo Data

private let demoSwarm = SwarmSnapshot(
    title: "Fix Hub split pane layouts & perf",
    goalTitle: "Unify split pane cards and cut redraw latency",
    goalLine: "Audit layout edges, batch canvas redraws, and verify in dark and light themes.",
    phaseLabel: "Verify",
    phaseIndex: 2,
    phaseTotal: 3,
    runningSummary: "Split-card patch is in review while perf profiler validates frame pacing.",
    sourceLabel: "dgx · 2 machines",
    isLive: true,
    currentMember: "coordinator",
    members: [
        SwarmMember(
            name: "coordinator", role: "coordinator", title: "Coordinator",
            model: "gemini-3-pro", status: .working,
            activity: "Reviewing verifier's diff before merging wt-split",
            now: "Coordinating layout audit, perf pass, and visual verification.",
            posts: 6, lastSeq: 12, workspace: "…/hub/main"
        ),
        SwarmMember(
            name: "fixer", role: "worker", title: "Put split panes in one card",
            model: "claude-sonnet-4.5", status: .working,
            activity: "Running swiftpreview render on SplitPaneCard.swift",
            now: "Collapsed nested borders into one shared card header.",
            posts: 5, lastSeq: 11, workspace: "worktree · …/wt-split", channels: ["ui"]
        ),
        SwarmMember(
            name: "profiler", role: "worker", title: "Batch canvas redraws",
            model: "gemini-3-pro", status: .waitingOn, waitingOn: "coordinator",
            now: "Ready to drop legacy offscreen cache — ok to remove fallback path?",
            posts: 4, lastSeq: 10, ownerHost: "agent@dgx-1", workspace: "share · …/wt-perf", channels: ["perf"]
        ),
        SwarmMember(
            name: "verifier", role: "worker", title: "Verify dark & light snapshots",
            model: "gemini-3-flash", status: .working,
            activity: "Comparing 14 baseline PNGs across themes",
            activityIsThinking: true,
            now: "12/14 themes pass; checking high-contrast divider delta.",
            posts: 3, lastSeq: 9, channels: ["ui", "verify"]
        ),
        SwarmMember(
            name: "audit", role: "worker", title: "Audit split pane states",
            model: "gemini-3-flash", status: .parked,
            now: "Logged all 6 edge states in #4; standing by.",
            posts: 3, lastSeq: 4, channels: ["ui"]
        ),
        SwarmMember(
            name: "docs", role: "worker", title: "Update layout notes",
            model: "gemini-3-flash", status: .issue,
            now: "Hit permission error writing docs/layout.md in shared checkout.",
            posts: 1, lastSeq: 8
        ),
        SwarmMember(
            name: "bench-old", role: "worker", title: "Baseline trace capture",
            model: "gemini-3-flash", status: .retired,
            now: "Captured p99 baseline (18.4ms) and handed off to @profiler.",
            posts: 2, lastSeq: 2
        ),
    ],
    workstreams: [
        SwarmWorkstream(id: "ws-audit", title: "Audit split panes across states", owners: ["audit"],
                        state: .done, note: "Catalogued 6 layout states and header clipping cases"),
        SwarmWorkstream(id: "ws-card", title: "Unify split panes into one card", owners: ["fixer"],
                        state: .running, inReview: true, note: "Shared header + single hairline border landed"),
        SwarmWorkstream(id: "ws-verify", title: "Verify dark and light snapshots", owners: ["verifier"],
                        state: .running, progressDone: 12, progressTotal: 14, note: "Checking high-contrast divider"),
        SwarmWorkstream(id: "ws-perf", title: "Batch canvas redraws under 8ms", owners: ["profiler"],
                        state: .blocked, progressDone: 3, progressTotal: 4,
                        note: "Waiting on @coordinator to approve removing fallback cache", blockedOn: "coordinator"),
        SwarmWorkstream(id: "ws-bench", title: "Capture baseline p99 trace", owners: ["bench-old"],
                        state: .done, note: "Recorded 18.4ms p99 frame time on M4 Max"),
        SwarmWorkstream(id: "ws-docs", title: "Document split-card tokens", owners: ["docs"],
                        state: .queued, note: "Queued behind final token review"),
    ],
    threads: [
        SwarmThread(id: "t-split", title: "Split pane cards",
                    goal: "Panes share one card with clean headers.",
                    now: "Card patch is in review; 12/14 theme checks green.",
                    workstreamIDs: ["ws-audit", "ws-card", "ws-verify"]),
        SwarmThread(id: "t-perf", title: "Redraw latency",
                    goal: "Hold frame pacing under 8ms on 60Hz resize.",
                    now: "Batching drops p99 from 18.4ms to 5.1ms.",
                    workstreamIDs: ["ws-bench", "ws-perf"],
                    attentionIDs: ["att-cache"]),
        SwarmThread(id: "t-docs", title: "Layout notes",
                    goal: "Keep token table synced with Styles.swift.",
                    workstreamIDs: ["ws-docs"],
                    attentionIDs: ["att-docs"]),
    ],
    attention: [
        SwarmAttention(id: "att-cache", kind: .waitingCoordinator,
                       title: "Remove legacy offscreen cache fallback?",
                       line: "@profiler asks if legacy fallback can be deleted now that batched redraws pass.",
                       from: "profiler", seq: 10),
        SwarmAttention(id: "att-docs", kind: .issue,
                       title: "@docs hit a write error",
                       line: "Permission denied on shared checkout path docs/layout.md.",
                       from: "docs", seq: 8),
    ],
    channels: [
        SwarmChannel(name: "main", topic: "Whole swarm", count: 7),
        SwarmChannel(name: "ui", topic: "Split pane visuals", count: 3),
        SwarmChannel(name: "perf", topic: "Frame pacing traces", count: 2),
        SwarmChannel(name: "verify", topic: "Theme diffs", count: 1),
    ],
    posts: [
        SwarmPost(seq: 1, agent: "coordinator",
                  text: "@all Split into 3 threads: @audit + @fixer on split-pane cards, @profiler on redraw latency, @verifier on theme snapshots.",
                  time: "8:51 PM", isAll: true),
        SwarmPost(seq: 2, agent: "bench-old",
                  text: "@profiler Baseline trace saved: p99 is `18.4ms` during live split drag. Handing off.",
                  time: "8:54 PM", channel: "perf", mentions: ["profiler"]),
        SwarmPost(seq: 4, agent: "audit",
                  text: "@fixer Found double 1px hairlines on nested panes and truncated header tabs at 360px. Ready for patch.",
                  time: "8:57 PM", channel: "ui", mentions: ["fixer"]),
        SwarmPost(seq: 6, agent: "fixer",
                  text: "@verifier Landed unified card container per #4 in `wt-split`. Can you verify dark + light snapshots?",
                  time: "9:01 PM", channel: "ui", mentions: ["verifier"]),
        SwarmPost(seq: 7, agent: "coordinator",
                  text: "Created channel #verify for theme diff reports.",
                  time: "9:02 PM", isControl: true),
        SwarmPost(seq: 8, agent: "docs",
                  text: "@coordinator Blocked writing `docs/layout.md` — shared checkout is read-only from my sandbox.",
                  time: "9:04 PM", mentions: ["coordinator"]),
        SwarmPost(seq: 9, agent: "verifier",
                  text: "@fixer 12/14 theme snapshots match baseline; checking high-contrast divider in #6 now.",
                  time: "9:06 PM", channel: "verify", mentions: ["fixer"], isUnread: true),
        SwarmPost(seq: 10, agent: "profiler",
                  text: "@coordinator Batched redraws cut p99 from `18.4ms` to `5.1ms` (see #2). OK to delete the legacy offscreen cache?",
                  time: "9:08 PM", channel: "perf", mentions: ["coordinator"], isUnread: true),
        SwarmPost(seq: 11, agent: "fixer",
                  text: "@coordinator @verifier Pushed high-contrast divider tweak; re-rendering final 2 snapshots now.",
                  time: "9:09 PM", channel: "ui", mentions: ["coordinator", "verifier"], isUnread: true),
    ]
)

private var demoSwarmStarting: SwarmSnapshot {
    var s = demoSwarm
    s.isStarting = true
    s.title = "Refactor renderer pipeline"
    s.sourceLabel = nil
    s.attention = []
    s.posts = []
    return s
}

private let demoCurrentSwarm = SwarmSnapshot(
    title: "AgentUI Swarm Views & Live Gallery",
    goalTitle: "Build AgentUI SwiftUI swarm views",
    goalLine: "Port swarm_board views to SwiftUI and render in live gallery.",
    isLive: true,
    currentMember: "coordinator",
    members: [
        SwarmMember(
            name: "coordinator", role: "coordinator", title: "Coordinator",
            model: "gemini-4-neon-high", status: .parked,
            now: "You are this swarm's stall monitor",
            posts: 4, lastSeq: 4
        ),
        SwarmMember(
            name: "swarm-core", role: "worker", title: "Polish Swarm.swift core views and publish",
            model: "gemini-4-neon-high", status: .working,
            activity: "Edit Swarm.swift",
            now: "Polishing core Swarm.swift views and publishing to gallery.",
            posts: 0, lastSeq: 0
        ),
        SwarmMember(
            name: "swarm-extras", role: "worker", title: "Build SwarmTimeline.swift reel, alerts, and large hive",
            model: "gemini-4-neon-high", status: .parked,
            now: "Queued to build SwarmTimeline.swift.",
            posts: 0, lastSeq: 0
        ),
        SwarmMember(
            name: "verifier", role: "worker", title: "Verify dark/light renders and live gallery tiles",
            model: "gemini-4-neon-high", status: .parked,
            now: "Waiting for initial builds to verify.",
            posts: 0, lastSeq: 0
        ),
    ],
    workstreams: [
        SwarmWorkstream(id: "ws-core", title: "Polish Swarm.swift core views and publish",
                        owners: ["swarm-core"], state: .running, note: "Edit Swarm.swift"),
        SwarmWorkstream(id: "ws-extras", title: "Build SwarmTimeline.swift reel, alerts, and large hive",
                        owners: ["swarm-extras"], state: .queued),
        SwarmWorkstream(id: "ws-verify", title: "Verify dark/light renders and live gallery tiles",
                        owners: ["verifier"], state: .queued),
    ],
    threads: [
        SwarmThread(id: "t-core", title: "Core swarm views",
                    goal: "Overview, Hive map, Mentions graph, Board, Members, and Starting.",
                    now: "Edit Swarm.swift",
                    workstreamIDs: ["ws-core"]),
        SwarmThread(id: "t-extras", title: "Timeline, alerts, and large hive",
                    goal: "Progress reel, lightbox viewer, stall/narrator chrome, and 19-thread hive.",
                    workstreamIDs: ["ws-extras"]),
        SwarmThread(id: "t-verify", title: "Visual and gallery verification",
                    goal: "Audit every dark/light preview and confirm live gallery tiles.",
                    workstreamIDs: ["ws-verify"]),
    ],
    attention: [],
    channels: [],
    posts: [
        SwarmPost(seq: 1, agent: "coordinator",
                  text: "@swarm-core Own Swarm.swift: fix compile error, verify dark/light renders, and publish to gallery.",
                  time: "9:16 PM", mentions: ["swarm-core"]),
        SwarmPost(seq: 2, agent: "coordinator",
                  text: "@swarm-extras Own SwarmTimeline.swift: build Progress Reel, Timeline Viewer, Stall & Alerts, Large Hive, and Empty & Loading.",
                  time: "9:16 PM", mentions: ["swarm-extras"]),
        SwarmPost(seq: 3, agent: "coordinator",
                  text: "@verifier Visually verify dark/light renders and live gallery tiles for Swarm.swift and SwarmTimeline.swift.",
                  time: "9:16 PM", mentions: ["verifier"]),
        SwarmPost(seq: 4, agent: "coordinator",
                  text: "@monitor You are this swarm's stall monitor. Post only to break a stall.",
                  time: "9:16 PM", mentions: ["monitor"]),
    ]
)

// MARK: - Previews

#Preview("Swarm") {
    SwarmPane(snapshot: demoSwarm, tab: .overview, initialOpenThreads: [])
        .previewSurface(height: 520, padding: 0)
}

#Preview("Swarm · Current Swarm") {
    SwarmPane(snapshot: demoCurrentSwarm, tab: .overview, expandProgressInitially: true, initialOpenThreads: [])
        .previewSurface(height: 520, padding: 0)
}

#Preview("Swarm · Hive Map") {
    SwarmPane(snapshot: demoSwarm, tab: .graph, graphMode: .hive)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Swarm · Mentions Graph") {
    SwarmPane(snapshot: demoSwarm, tab: .graph, graphMode: .mentions, replayIndex: 6)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Swarm · Board") {
    SwarmPane(snapshot: demoSwarm, tab: .board, showBoardFiltersInitially: true, scrollBoardToBottom: true)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Swarm · Members") {
    SwarmPane(snapshot: demoSwarm, tab: .members)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Swarm · Progress & Threads") {
    SwarmPane(snapshot: demoSwarm, tab: .overview, expandProgressInitially: true,
              showGoal: false, showRunning: false, initialOpenThreads: ["t-perf"])
        .previewSurface(height: 520, padding: 0)
}

#Preview("Swarm · Starting") {
    SwarmPane(snapshot: demoSwarmStarting, tab: .overview)
        .previewSurface(height: 460, padding: 0)
}
