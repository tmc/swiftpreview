// SwarmDashboard composes the swarm controls into one window: swarms on the
// left; the communication graph over the agent roster in the middle; triage
// (or the selected agent) over the activity feed on the right. Selecting an
// agent anywhere selects it everywhere and narrows the feed to it.
//
// It reads an export directory (default ~/tmp/swiftpreview/swarmui) and
// rereads files as they change; with no export it shows invented data.
//
//	swiftpreview render -dep ../agentui/Primitives.swift -dep SwarmModel.swift \
//		-dep SwarmRoster.swift -dep SwarmGraph.swift -dep SwarmTriage.swift \
//		-dep SwarmFeed.swift SwarmDashboard.swift

import SwiftUI

/// SwarmListView is the list of swarms with their tool-reported counts.
struct SwarmListView: View {
    var swarms: [SwarmSummary]
    var selected: String?
    var available: (String) -> Bool = { _ in true }
    var now: Date
    var onSelect: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(swarms) { s in
                    let on = available(s.name)
                    Button { onSelect(s.name) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle().fill(s.live > 0 ? theme.success : theme.mutedForeground.opacity(0.4))
                                    .frame(width: 6, height: 6)
                                Text(s.title).fontWeight(.medium).lineLimit(1)
                                if s.stale == true { Badge("renamed", variant: .outline) }
                                Spacer(minLength: 0)
                            }
                            Text("\(s.live)/\(s.panes) live · \(s.wires) wires · \(ago(s.lastSeen))")
                                .foregroundStyle(theme.mutedForeground).monospacedDigit()
                        }
                        .font(.ui(.xs))
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Theme.radius)
                            .fill(selected == s.name ? theme.accent : .clear))
                        .contentShape(Rectangle())
                        .opacity(on ? 1 : 0.45)
                    }
                    .buttonStyle(.plain)
                    .help(on ? s.name : "\(s.name): not exported (swarm -json show \(s.name))")
                }
            }
            .padding(8)
        }
    }

    private func ago(_ d: Date) -> String {
        let s = max(0, now.timeIntervalSince(d))
        if s < 60 { return "now" }
        return Duration.seconds(s).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1)) + " ago"
    }
}

/// SwarmDashboard is the composed swarm analysis window.
struct SwarmDashboard: View {
    @State private var snap: SwarmSnapshot
    @State private var selection: String?
    var now: Date?
    @Environment(\.theme) private var theme

    init(snapshot: SwarmSnapshot = SwarmSnapshot(), selection: String? = nil, now: Date? = nil) {
        _snap = State(initialValue: snapshot)
        _selection = State(initialValue: selection)
        self.now = now
    }

    var body: some View {
        HStack(spacing: 0) {
            SwarmListView(swarms: snap.list, selected: snap.selected,
                          available: { name in snap.dir.map { snap.hasView($0, name) } ?? (name == snap.selected) },
                          now: now ?? Date()) { name in
                selection = nil
                snap.select(name)
            }
            .frame(width: 220)
            Separator(vertical: true)
            if let v = snap.view {
                main(v)
            } else {
                VStack(spacing: 8) {
                    Text("No view for \(snap.selected ?? "this swarm")").font(.headline)
                    Text("Export it with: swarm -since 48h json \(snap.selected ?? "NAME") > \(snap.selected ?? "NAME").graph.json")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(theme.mutedForeground)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard !snap.isSample else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                snap.reload()
            }
        }
    }

    private func main(_ v: SwarmView) -> some View {
        VStack(spacing: 0) {
            header(v)
            Separator()
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    SwarmGraph(view: v, selection: $selection)
                        .frame(minHeight: 300)
                    SwarmGraphLegend()
                    Separator()
                    SwarmRoster(view: v, selection: $selection)
                        .frame(minHeight: 220)
                }
                .padding(16)
                Separator(vertical: true)
                VStack(alignment: .leading, spacing: 12) {
                    ScrollView {
                        if let id = selection, let n = v.node(id) {
                            SwarmAgentInspector(node: n, view: v) { selection = $0 }
                        } else {
                            SwarmTriage(view: v, selection: $selection)
                        }
                    }
                    .frame(maxHeight: 380)
                    Separator()
                    SwarmFeedView(entries: snap.feed, view: v, now: now ?? Date(), agent: selection)
                }
                .padding(16)
                .frame(width: 400)
            }
        }
    }

    private func header(_ v: SwarmView) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(v.swarm).font(.headline)
                    if snap.isSample { Badge("sample data", variant: .outline) }
                }
                Text("\(v.nodes.filter(\.isLive).count) of \(v.nodes.count) live · \(v.links.reduce(0) { $0 + $1.count }) messages · \(v.nodes.compactMap(\.commits).reduce(0, +)) commits")
                    .font(.ui(.xs)).foregroundStyle(theme.mutedForeground).monospacedDigit()
            }
            Spacer()
            ForEach(snap.errors.keys.sorted(), id: \.self) { f in
                Badge("\(f) failed to load", systemImage: "exclamationmark.triangle", variant: .destructive)
                    .help(snap.errors[f] ?? "")
            }
            if selection != nil {
                Button("Clear selection") { selection = nil }
                    .buttonStyle(ShadcnButtonStyle(variant: .ghost, size: .sm))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

/// SwarmSurface sizes a preview root on the theme background.
struct SwarmSurface: ViewModifier {
    var width: CGFloat
    var height: CGFloat
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.ui(.sm))
            .foregroundStyle(theme.foreground)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(theme.background)
    }
}

// MARK: - Previews

#Preview("Swarm dashboard") {
    SwarmDashboard()
        .modifier(SwarmSurface(width: 1280, height: 860))
}

#Preview("Swarm dashboard · Sample") {
    SwarmDashboard(snapshot: SwarmSnapshot(dir: nil), now: SwarmSample.now)
        .modifier(SwarmSurface(width: 1280, height: 860))
}

#Preview("Swarm dashboard · Agent selected") {
    SwarmDashboard(snapshot: SwarmSnapshot(dir: nil), selection: "C3BEEF02", now: SwarmSample.now)
        .modifier(SwarmSurface(width: 1280, height: 860))
}

#Preview("Swarm dashboard · 52 agents") {
    SwarmDashboard(snapshot: SwarmSnapshot(dir: nil, sample: .large), now: SwarmSample.now)
        .modifier(SwarmSurface(width: 1280, height: 860))
}
