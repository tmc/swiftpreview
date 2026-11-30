// SwarmFeed is what happened in a swarm, newest first: messages, commits,
// published artifacts, notes and spawns, with a chart of activity over time
// and filters by kind and by agent.
//
//	swiftpreview render -dep ../agentui/Primitives.swift -dep SwarmModel.swift SwarmFeed.swift

import Charts
import SwiftUI

enum SwarmFeedKind: String, CaseIterable {
    case send, commit, artifact, note, spawn

    var systemImage: String {
        switch self {
        case .send: "paperplane"
        case .commit: "checkmark.seal"
        case .artifact: "doc.richtext"
        case .note: "note.text"
        case .spawn: "sparkles"
        }
    }

    func color(_ theme: Theme) -> Color {
        switch self {
        case .send: theme.mutedForeground
        case .commit: theme.success
        case .artifact: Color(hex: 0x60A5FA)
        case .note: theme.warning
        case .spawn: Color(hex: 0xC084FC)
        }
    }
}

/// SwarmFeedRow is one event.
struct SwarmFeedRow: View {
    var entry: SwarmFeedEntry
    var now: Date
    var names: [String: String] = [:]
    @Environment(\.theme) private var theme

    var body: some View {
        let kind = SwarmFeedKind(rawValue: entry.kind)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: kind?.systemImage ?? "circle")
                .foregroundStyle(kind?.color(theme) ?? theme.mutedForeground)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    // The feed's own name is the transcript title, which can be harness
                    // text; the view's name for the agent is what the rest of the UI shows.
                    Text(names[entry.who] ?? entry.name ?? String(entry.who.prefix(8))).fontWeight(.medium).lineLimit(1)
                    if let to = entry.to {
                        Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(theme.mutedForeground)
                        Text(names[to] ?? String(to.prefix(8))).fontWeight(.medium)
                    }
                    Spacer(minLength: 4)
                    Text(ago).foregroundStyle(theme.mutedForeground).monospacedDigit()
                }
                if let what = entry.what, !what.isEmpty {
                    Text(what).lineLimit(2).foregroundStyle(entry.kind == "send" ? theme.foreground.opacity(0.85) : theme.foreground)
                }
            }
        }
        .font(.ui(.xs))
        .padding(.vertical, 4)
    }

    private var ago: String {
        let s = max(0, now.timeIntervalSince(entry.at))
        if s < 60 { return "now" }
        return Duration.seconds(s).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }
}

/// SwarmActivityChart counts feed events per time bucket, stacked by kind.
struct SwarmActivityChart: View {
    var entries: [SwarmFeedEntry]
    @Environment(\.theme) private var theme

    private struct Bucket: Identifiable {
        var start: Date
        var kind: String
        var count: Int
        var id: String { "\(start.timeIntervalSince1970)\(kind)" }
    }

    private var buckets: ([Bucket], TimeInterval) {
        guard let first = entries.map(\.at).min(), let last = entries.map(\.at).max() else { return ([], 600) }
        let span = max(last.timeIntervalSince(first), 600)
        let width = [300.0, 600, 900, 1800, 3600, 7200, 21600].first { span / $0 <= 36 } ?? 43200
        var counts: [String: Bucket] = [:]
        for e in entries {
            let start = Date(timeIntervalSince1970: (e.at.timeIntervalSince1970 / width).rounded(.down) * width)
            let key = "\(start.timeIntervalSince1970)\(e.kind)"
            counts[key, default: Bucket(start: start, kind: e.kind, count: 0)].count += 1
        }
        return (Array(counts.values), width)
    }

    var body: some View {
        let (data, width) = buckets
        Chart(data) { b in
            BarMark(x: .value("Time", b.start, unit: width >= 3600 ? .hour : .minute),
                    y: .value("Events", b.count), width: .ratio(0.8))
                .foregroundStyle(by: .value("Kind", b.kind))
        }
        .chartForegroundStyleScale(domain: SwarmFeedKind.allCases.map(\.rawValue),
                                   range: SwarmFeedKind.allCases.map { $0.color(theme) })
        .chartLegend(.hidden)
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
        .frame(height: 70)
    }
}

/// SwarmFeedView is the chart, the kind filters and the event list.
struct SwarmFeedView: View {
    var entries: [SwarmFeedEntry]
    var view: SwarmView?
    var now: Date = Date()
    /// agent, when set, narrows the feed to events from or to that agent.
    var agent: String?
    @State private var hidden: Set<String> = []
    @Environment(\.theme) private var theme

    private var scoped: [SwarmFeedEntry] {
        guard let a = agent else { return entries }
        return entries.filter { $0.who == a || $0.to == a }
    }

    private var shown: [SwarmFeedEntry] {
        scoped.filter { !hidden.contains($0.kind) }.sorted { $0.at > $1.at }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SwarmActivityChart(entries: shown)
            FlowLayout(spacing: 6) {
                ForEach(SwarmFeedKind.allCases, id: \.self) { k in
                    let n = scoped.filter { $0.kind == k.rawValue }.count
                    Button {
                        if hidden.contains(k.rawValue) { hidden.remove(k.rawValue) } else { hidden.insert(k.rawValue) }
                    } label: {
                        Label("\(k.rawValue) \(n)", systemImage: k.systemImage)
                            .foregroundStyle(hidden.contains(k.rawValue) ? theme.mutedForeground : k.color(theme))
                    }
                    .buttonStyle(ShadcnButtonStyle(variant: hidden.contains(k.rawValue) ? .ghost : .outline, size: .sm))
                    .disabled(n == 0)
                }
            }
            if shown.isEmpty {
                Text("Nothing happened in this window.").foregroundStyle(theme.mutedForeground).padding(.vertical, 12)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { e in
                        SwarmFeedRow(entry: e, now: now, names: names)
                        Separator()
                    }
                }
            }
        }
    }

    private var names: [String: String] {
        Dictionary(uniqueKeysWithValues: (view?.nodes ?? []).map { ($0.id, $0.name) })
    }
}

// MARK: - Inspector

/// SwarmAgentInspector is one agent in detail: state, last act, git, what it
/// published, who it talks to, and the commands to reach it.
struct SwarmAgentInspector: View {
    var node: SwarmNode
    var view: SwarmView
    var onSelect: (String) -> Void = { _ in }
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SwarmAgentRow(node: node)
            if let g = node.git {
                section("Git") {
                    if let err = g.err {
                        Text(err).foregroundStyle(theme.destructive)
                    } else {
                        Text([g.branch, g.head].compactMap { $0 }.joined(separator: " @ "))
                            .font(.system(size: 11, design: .monospaced))
                        Text(g.tree ?? node.tree ?? "").foregroundStyle(theme.mutedForeground).lineLimit(1).truncationMode(.head)
                    }
                }
            }
            if let arts = node.artifacts, !arts.isEmpty {
                section("Published") {
                    ForEach(arts, id: \.url) { a in
                        Label(a.title ?? a.path ?? a.url, systemImage: a.kind == "note" ? "note.text" : "doc.richtext")
                            .lineLimit(1)
                    }
                    if let more = node.moreArtifacts, more > 0 {
                        Text("and \(more) more").foregroundStyle(theme.mutedForeground)
                    }
                }
            }
            section("Talks to") {
                ForEach(peers, id: \.id) { p in
                    Button { onSelect(p.id) } label: {
                        HStack {
                            Text(view.node(p.id)?.name ?? String(p.id.prefix(8))).lineLimit(1)
                            Spacer()
                            Text("→\(p.out)  ←\(p.in)").monospacedDigit().foregroundStyle(theme.mutedForeground)
                            if p.watch > 0 {
                                Label("\(p.watch)", systemImage: "eye").foregroundStyle(theme.mutedForeground)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if let r = node.resume {
                section("Resume") {
                    CodeBlock(r, language: .shell, size: .sm, wrap: true)
                }
            }
        }
        .font(.ui(.xs))
    }

    private struct Peer { var id: String; var out = 0; var `in` = 0; var watch = 0 }

    private var peers: [Peer] {
        var m: [String: Peer] = [:]
        for l in view.links {
            if l.source == node.id {
                m[l.target, default: Peer(id: l.target)].out += l.count
                m[l.target, default: Peer(id: l.target)].watch += l.watch ?? 0
            } else if l.target == node.id {
                m[l.source, default: Peer(id: l.source)].in += l.count
            }
        }
        return m.values.sorted { $0.out + $0.in + $0.watch > $1.out + $1.in + $1.watch }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(theme.mutedForeground)
            content()
        }
    }
}

// MARK: - Previews

#Preview("Feed") {
    SwarmFeedView(entries: SwarmSample.small.feed, view: SwarmSample.small.view, now: SwarmSample.now)
        .previewSurface(height: 480)
}

#Preview("Feed · one agent") {
    SwarmFeedView(entries: SwarmSample.small.feed, view: SwarmSample.small.view, now: SwarmSample.now, agent: "B2D00D01")
        .previewSurface(height: 360)
}

#Preview("Inspector") {
    let s = SwarmSample.small
    SwarmAgentInspector(node: s.view.node("F6DEAD05")!, view: s.view)
        .previewSurface(height: 420)
}
