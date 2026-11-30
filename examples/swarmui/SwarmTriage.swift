// SwarmTriage answers "what needs me?" for a swarm: a count per attention
// state, then each wait-for chain, worst first. A deadlock (agents waiting
// on each other) and a dead end (waiting on an agent with no process) never
// clear on their own; an open chain usually does.
//
//	swiftpreview render -dep ../agentui/Primitives.swift -dep SwarmModel.swift SwarmTriage.swift

import SwiftUI

/// SwarmAttentionTile is one attention state and how many agents are in it.
struct SwarmAttentionTile: View {
    var state: SwarmAttention
    var count: Int
    var selected = false
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(state.label, systemImage: state.systemImage)
                .font(.ui(.xs))
                .foregroundStyle(count > 0 ? state.color(theme) : theme.mutedForeground)
            Text("\(count)")
                .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                .foregroundStyle(count > 0 ? theme.foreground : theme.mutedForeground)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(selected ? theme.accent : theme.card))
        .hairline()
    }
}

/// SwarmWaitRow draws one wait-for chain as name → name → name, with what
/// to do about it.
struct SwarmWaitRow: View {
    var wait: SwarmWait
    var view: SwarmView
    var onSelect: (String) -> Void = { _ in }
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Badge(title, systemImage: icon, variant: wait.kind == .deadlock ? .destructive : .outline)
                Text(remedy).font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            }
            FlowLayout(spacing: 4) {
                ForEach(Array(wait.chain.enumerated()), id: \.offset) { i, id in
                    HStack(spacing: 4) {
                        if i > 0 { Image(systemName: "arrow.right").foregroundStyle(theme.mutedForeground) }
                        Button { onSelect(id) } label: {
                            Text(view.node(id)?.name ?? String(id.prefix(8)))
                                .strikethrough(view.node(id).map { !$0.isLive } ?? true)
                        }
                        .buttonStyle(ShadcnButtonStyle(variant: .secondary, size: .sm))
                        .help(view.node(id).map { "\($0.id) · \($0.state)" } ?? "\(id) · not in this swarm")
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.card))
        .hairline(color: wait.kind == .deadlock ? theme.destructive.opacity(0.5) : nil)
    }

    private var title: String {
        switch wait.kind {
        case .deadlock: "Deadlock"
        case .deadEnd: "Waiting on a stopped agent"
        case .open: "Waiting"
        }
    }

    private var icon: String {
        switch wait.kind {
        case .deadlock: "arrow.triangle.2.circlepath"
        case .deadEnd: "moon.zzz"
        case .open: "hourglass"
        }
    }

    private var remedy: String {
        switch wait.kind {
        case .deadlock: "Each waits for the other; one has to be told to go first."
        case .deadEnd: "Resume the last agent or tell the first to stop waiting."
        case .open: "Usually clears on its own."
        }
    }
}

/// SwarmTriage is the attention summary and the wait-for chains.
struct SwarmTriage: View {
    var view: SwarmView
    @Binding var selection: String?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    ForEach([SwarmAttention.needsHuman, .lost, .stalled], id: \.self) { tile($0) }
                }
                GridRow {
                    ForEach([SwarmAttention.awaitPeer, .awaitSub, .working], id: \.self) { tile($0) }
                }
            }
            hidden
            let waits = view.waits
            if waits.isEmpty {
                Label("No one is waiting on anyone.", systemImage: "checkmark.circle")
                    .foregroundStyle(theme.mutedForeground)
            } else {
                ForEach(waits) { w in
                    SwarmWaitRow(wait: w, view: view) { selection = $0 }
                }
            }
        }
    }

    private func tile(_ a: SwarmAttention) -> some View {
        SwarmAttentionTile(state: a, count: view.count(a),
                           selected: selection.flatMap { view.node($0)?.attentionState } == a)
    }

    @ViewBuilder private var hidden: some View {
        let g = view.hidden?.ghosts ?? 0, s = view.hidden?.silent ?? 0
        if g + s > 0 {
            Text("Not shown: " + [g > 0 ? "\(g) addressed but left no transcript" : nil,
                                  s > 0 ? "\(s) silent in this window" : nil].compactMap { $0 }.joined(separator: ", "))
                .font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
        }
    }
}

// MARK: - Previews

private struct TriagePreview: View {
    var sample: SwarmSample
    @State private var selection: String?

    var body: some View {
        ScrollView { SwarmTriage(view: sample.view, selection: $selection) }
    }
}

#Preview("Triage") {
    TriagePreview(sample: .small)
        .previewSurface(height: 520)
}

#Preview("Triage · 52 agents") {
    TriagePreview(sample: .large)
        .previewSurface(height: 360)
}
