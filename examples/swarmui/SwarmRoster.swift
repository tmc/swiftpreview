// SwarmRoster lists a swarm's agents, most urgent first: what each needs
// from you, what it last did, where its work stands in git, and how much it
// talks. Its buttons copy swarm commands rather than run them.
//
//	swiftpreview render -dep ../agentui/Primitives.swift -dep SwarmModel.swift SwarmRoster.swift

import AppKit
import SwiftUI

/// SwarmRosterFilter narrows the roster.
enum SwarmRosterFilter: String, CaseIterable {
    case attention = "Needs attention", live = "Live", all = "All"
}

/// SwarmAgentRow is one agent: status, name, last act, git and traffic.
struct SwarmAgentRow: View {
    var node: SwarmNode
    var selected = false
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            statusDot.padding(.top, 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(node.name).font(.ui(.sm)).fontWeight(.medium).lineLimit(1)
                    Text(node.id.prefix(8)).font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.mutedForeground)
                    if let h = node.harness { Badge(h, variant: .outline) }
                    if node.forked == true { Badge("forked", systemImage: "arrow.triangle.branch", variant: .destructive) }
                    Spacer(minLength: 0)
                    traffic
                }
                HStack(spacing: 6) {
                    attentionLabel
                    if let act = node.act {
                        Text("·").foregroundStyle(theme.mutedForeground)
                        Text(actText(act)).lineLimit(1).truncationMode(.middle)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(theme.mutedForeground)
                    }
                }
                .font(.ui(.xs))
                gitLine
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(selected ? theme.accent : hovering ? theme.accent.opacity(0.5) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var attention: SwarmAttention? { node.attentionState }

    private var statusDot: some View {
        Circle()
            .fill(node.isLive ? (attention?.color(theme) ?? theme.mutedForeground) : .clear)
            .overlay(Circle().stroke(attention?.color(theme) ?? theme.mutedForeground, lineWidth: node.isLive ? 0 : 1.5))
            .frame(width: 8, height: 8)
    }

    @ViewBuilder private var attentionLabel: some View {
        if let a = attention {
            Label(a.label + quiet, systemImage: a.systemImage)
                .foregroundStyle(a.color(theme))
                .labelStyle(.titleAndIcon)
        } else {
            Text(node.state + quiet).foregroundStyle(theme.mutedForeground)
        }
        if let w = node.waiting {
            Text("on \(w.prefix(8))").font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.mutedForeground)
        }
    }

    private var quiet: String {
        guard let q = node.quietFor, q >= 60 else { return "" }
        return " · quiet \(Duration.seconds(q).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))"
    }

    @ViewBuilder private var gitLine: some View {
        if let g = node.git, g.err == nil, let branch = g.branch {
            HStack(spacing: 8) {
                Label(branch, systemImage: "arrow.triangle.branch").lineLimit(1)
                if let a = g.ahead, a > 0 { Text("↑\(a)").foregroundStyle(theme.success) }
                if let b = g.behind, b > 0 { Text("↓\(b)").foregroundStyle(theme.warning) }
                if let d = g.dirty, d > 0 { Text("\(d) dirty").foregroundStyle(theme.warning) }
                if let c = node.commits, c > 0 { Text("\(c) commits") }
            }
            .font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            .monospacedDigit()
        }
    }

    private var traffic: some View {
        HStack(spacing: 6) {
            Label("\(node.sent)", systemImage: "arrow.up.right").help("messages sent")
            Label("\(node.rcvd)", systemImage: "arrow.down.left").help("messages received")
        }
        .labelStyle(.titleAndIcon)
        .font(.ui(.xs)).foregroundStyle(theme.mutedForeground).monospacedDigit()
    }

    private func actText(_ a: SwarmAct) -> String {
        guard let t = a.target, !t.isEmpty else { return a.tool }
        return "\(a.tool) \(t)"
    }
}

/// SwarmRoster is the filterable agent list.
struct SwarmRoster: View {
    var view: SwarmView
    @Binding var selection: String?
    @State private var filter: SwarmRosterFilter = .attention
    @Environment(\.theme) private var theme

    init(view: SwarmView, selection: Binding<String?>, filter: SwarmRosterFilter = .attention) {
        self.view = view
        _selection = selection
        _filter = State(initialValue: filter)
    }

    private var rows: [SwarmNode] {
        let order = Dictionary(uniqueKeysWithValues: SwarmAttention.allCases.enumerated().map { ($1, $0) })
        let nodes = view.nodes.filter {
            switch filter {
            case .all: true
            case .live: $0.isLive
            case .attention: $0.attentionState.map { $0 != .working && $0 != .awaitSub } ?? false
            }
        }
        return nodes.sorted {
            let a = $0.attentionState.flatMap { order[$0] } ?? 99, b = $1.attentionState.flatMap { order[$0] } ?? 99
            return a != b ? a < b : ($0.quietFor ?? 0) > ($1.quietFor ?? 0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Show", selection: $filter) {
                    ForEach(SwarmRosterFilter.allCases, id: \.self) { f in
                        Text("\(f.rawValue) \(count(f))").tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
            }
            if rows.isEmpty {
                Text(filter == .attention ? "Nothing needs you." : "No agents.")
                    .foregroundStyle(theme.mutedForeground)
                    .frame(maxWidth: .infinity, alignment: .center).padding(24)
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { n in
                        SwarmAgentRow(node: n, selected: selection == n.id)
                            .onTapGesture { selection = selection == n.id ? nil : n.id }
                            .contextMenu { SwarmAgentActions(node: n) }
                    }
                }
            }
        }
    }

    private func count(_ f: SwarmRosterFilter) -> Int {
        switch f {
        case .all: view.nodes.count
        case .live: view.nodes.filter(\.isLive).count
        case .attention: view.nodes.filter { $0.attentionState.map { $0 != .working && $0 != .awaitSub } ?? false }.count
        }
    }
}

/// SwarmAgentActions copies the swarm commands for an agent. Nothing runs
/// from the view: focusing, messaging and resuming act on real panes.
struct SwarmAgentActions: View {
    var node: SwarmNode

    var body: some View {
        Button("Copy focus command") { copy("swarm focus \(node.id)") }
        Button("Copy send command") { copy("swarm send \(node.id) ''") }
        if let r = node.resume {
            Button("Copy resume command") { copy(r) }
        }
        Button("Copy pane id") { copy(node.session ?? node.id) }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

// MARK: - Previews

private struct RosterPreview: View {
    var sample: SwarmSample
    var filter: SwarmRosterFilter
    @State private var selection: String?

    var body: some View {
        SwarmRoster(view: sample.view, selection: $selection, filter: filter)
    }
}

#Preview("Roster · Needs attention") {
    RosterPreview(sample: .small, filter: .attention)
        .previewSurface(height: 420)
}

#Preview("Roster · All") {
    RosterPreview(sample: .small, filter: .all)
        .previewSurface(height: 560)
}

#Preview("Roster · 52 agents") {
    RosterPreview(sample: .large, filter: .all)
        .previewSurface(height: 560)
}
