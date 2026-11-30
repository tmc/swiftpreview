// SwarmOverview is the compact session sidebar: an Overview section (review
// with its diff size, files, terminal, plugins), the subagents a session is
// running and its background tasks, each section collapsible and counted.
// Built from a swarm view, agents become subagents and codex exec jobs
// become background tasks.
//
//	swiftpreview render -dep ../agentui/Primitives.swift -dep SwarmModel.swift SwarmOverview.swift

import SwiftUI

/// OverviewStatus is how a subagent or task is doing.
enum OverviewStatus: Hashable {
    case running, done, waiting, failed, needsYou

    init(_ node: SwarmNode) {
        if !node.isLive {
            self = node.attentionState == .lost ? .failed : .done
            return
        }
        switch node.attentionState {
        case .needsHuman: self = .needsYou
        case .lost: self = .failed
        case .stalled, .awaitPeer: self = .waiting
        case .working, .awaitSub, nil: self = .running
        }
    }
}

/// OverviewTask is one row under Subagents or Background Tasks.
struct OverviewTask: Identifiable, Hashable {
    var id: String
    var title: String
    var status: OverviewStatus
    var systemImage: String?
    var detail: String?
}

/// OverviewData is everything the panel shows.
struct OverviewData {
    var added: Int?
    var removed: Int?
    var plugins = true
    var subagents: [OverviewTask]
    var background: [OverviewTask]

    /// sample matches a session running four swarm workers.
    static let sample = OverviewData(
        added: 19744, removed: 557,
        subagents: [
            OverviewTask(id: "monitor", title: "Swarm Worker (monitor)", status: .done),
            OverviewTask(id: "verifier", title: "Swarm Worker (verifier)", status: .done),
            OverviewTask(id: "extras", title: "Swarm Worker (swarm-extras)", status: .done),
            OverviewTask(id: "core", title: "Swarm Worker (swarm-core)", status: .done),
        ],
        background: [
            OverviewTask(id: "search", title: "Search for swarm plugin files", status: .running, systemImage: "terminal"),
        ])

    static let live = OverviewData(
        added: 1832, removed: 214,
        subagents: [
            OverviewTask(id: "monitor", title: "Swarm Worker (monitor)", status: .running),
            OverviewTask(id: "verifier", title: "Swarm Worker (verifier)", status: .waiting, detail: "waiting on swarm-core"),
            OverviewTask(id: "extras", title: "Swarm Worker (swarm-extras)", status: .failed, detail: "exit 1"),
            OverviewTask(id: "core", title: "Swarm Worker (swarm-core)", status: .needsYou, detail: "permission prompt"),
        ],
        background: [
            OverviewTask(id: "search", title: "Search for swarm plugin files", status: .running, systemImage: "terminal"),
            OverviewTask(id: "test", title: "go test ./...", status: .done, systemImage: "terminal"),
        ])

    /// init(view:) builds the panel from a swarm: each agent is a subagent
    /// and each codex exec job a background task. The diff size is left out;
    /// swarm reports commits, not lines.
    init(view: SwarmView) {
        added = nil
        removed = nil
        subagents = view.nodes.filter { $0.exec != true }.map {
            OverviewTask(id: $0.id, title: $0.name, status: OverviewStatus($0), detail: $0.waiting.map { "waiting on \(view.node($0)?.name ?? String($0.prefix(8)))" })
        }
        background = view.nodes.filter { $0.exec == true }.map {
            OverviewTask(id: $0.id, title: $0.name, status: OverviewStatus($0), systemImage: "terminal")
        }
    }

    init(added: Int?, removed: Int?, plugins: Bool = true, subagents: [OverviewTask], background: [OverviewTask]) {
        self.added = added
        self.removed = removed
        self.plugins = plugins
        self.subagents = subagents
        self.background = background
    }
}

/// OverviewRow is one 30pt row: icon, title, trailing accessory.
struct OverviewRow<Trailing: View>: View {
    var title: String
    var systemImage: String?
    var selected = false
    var action: () -> Void = {}
    @ViewBuilder var icon: () -> AnyView
    @ViewBuilder var trailing: () -> Trailing
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                icon().frame(width: 16)
                Text(title).lineLimit(1).truncationMode(.tail)
                trailing()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(.system(size: 13))
            .foregroundStyle(theme.foreground)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(selected ? theme.accent : hovering ? theme.accent.opacity(0.6) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

extension OverviewRow where Trailing == EmptyView {
    init(title: String, systemImage: String?, selected: Bool = false, action: @escaping () -> Void = {},
         icon: @escaping () -> AnyView) {
        self.init(title: title, systemImage: systemImage, selected: selected, action: action, icon: icon) { EmptyView() }
    }
}

/// OverviewSection is a muted header with an optional count and a
/// disclosure chevron, over its rows.
struct OverviewSection<Content: View, Accessory: View>: View {
    var title: String
    var count: Int?
    @Binding var open: Bool
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(theme.mutedForeground)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(theme.muted))
                        .foregroundStyle(theme.mutedForeground)
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { open.toggle() }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(open ? 0 : -90))
                            .foregroundStyle(theme.mutedForeground)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(open ? "Collapse \(title)" : "Expand \(title)")
                }
                Spacer()
                accessory()
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            if open {
                content().transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
    }
}

/// OverviewStatusIcon draws a task's status.
struct OverviewStatusIcon: View {
    var status: OverviewStatus
    @Environment(\.theme) private var theme

    var body: some View {
        switch status {
        case .running: Spinner(size: 13)
        case .done: Image(systemName: "checkmark.circle").foregroundStyle(theme.mutedForeground)
        case .waiting: Image(systemName: "hourglass.circle").foregroundStyle(theme.warning)
        case .failed: Image(systemName: "xmark.circle").foregroundStyle(theme.destructive)
        case .needsYou: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(theme.destructive)
        }
    }
}

/// SwarmOverview is the panel.
struct SwarmOverview: View {
    var data: OverviewData
    @Binding var selection: String?
    @State private var overviewOpen = true
    @State private var subagentsOpen: Bool
    @State private var backgroundOpen = true
    @Environment(\.theme) private var theme

    init(data: OverviewData, selection: Binding<String?> = .constant(nil), subagentsOpen: Bool = true) {
        self.data = data
        _selection = selection
        _subagentsOpen = State(initialValue: subagentsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OverviewSection(title: "Overview", open: $overviewOpen) {
                Menu {
                    Button("Collapse all") { withAnimation { subagentsOpen = false; backgroundOpen = false } }
                    Button("Expand all") { withAnimation { subagentsOpen = true; backgroundOpen = true } }
                } label: {
                    Image(systemName: "ellipsis").rotationEffect(.degrees(90))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.mutedForeground)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            } content: {
                row("review", "Review", "doc.on.doc") {
                    if let a = data.added { Text(verbatim: "+\(a)").foregroundStyle(theme.success).monospacedDigit() }
                    if let r = data.removed { Text(verbatim: "-\(r)").foregroundStyle(theme.destructive).monospacedDigit() }
                }
                row("files", "Files", "doc") { EmptyView() }
                row("terminal", "Terminal", "terminal") { EmptyView() }
                if data.plugins {
                    row("plugins", "Plugins", "puzzlepiece.extension") {
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.mutedForeground)
                    }
                }
            }
            divider
            OverviewSection(title: "Subagents", count: data.subagents.count, open: $subagentsOpen) {
                EmptyView()
            } content: {
                tasks(data.subagents)
            }
            if !data.background.isEmpty {
                divider
                OverviewSection(title: "Background Tasks", count: data.background.count, open: $backgroundOpen) {
                    EmptyView()
                } content: {
                    tasks(data.background)
                }
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.border, lineWidth: 1))
    }

    private var divider: some View {
        Separator().padding(.vertical, 6).padding(.horizontal, -6)
    }

    private func row<T: View>(_ id: String, _ title: String, _ image: String, @ViewBuilder trailing: @escaping () -> T) -> some View {
        OverviewRow(title: title, systemImage: image, selected: selection == id, action: { selection = id },
                    icon: { AnyView(Image(systemName: image).foregroundStyle(theme.mutedForeground)) },
                    trailing: trailing)
    }

    private func tasks(_ list: [OverviewTask]) -> some View {
        ForEach(list) { t in
            OverviewRow(title: t.title, systemImage: nil, selected: selection == t.id, action: { selection = t.id },
                        icon: {
                            // A task's own icon stands for it while all is well;
                            // trouble shows as its status instead.
                            AnyView(Group {
                                if let img = t.systemImage, t.status == .running || t.status == .done {
                                    Image(systemName: img).foregroundStyle(theme.mutedForeground)
                                } else {
                                    OverviewStatusIcon(status: t.status)
                                }
                            })
                        }) {
                if let d = t.detail {
                    Text(d).font(.system(size: 11)).foregroundStyle(theme.mutedForeground).lineLimit(1)
                }
            }
            .help(t.detail.map { "\(t.title): \($0)" } ?? t.title)
        }
    }
}

// MARK: - Previews

private struct OverviewPreview: View {
    var data: OverviewData
    var subagentsOpen = true
    @State private var selection: String?

    var body: some View {
        SwarmOverview(data: data, selection: $selection, subagentsOpen: subagentsOpen)
            .frame(width: 320)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#Preview("Overview") {
    OverviewPreview(data: .sample)
        .previewSurface(height: 420)
}

#Preview("Overview · Live") {
    OverviewPreview(data: .live)
        .previewSurface(height: 480)
}

#Preview("Overview · Collapsed") {
    OverviewPreview(data: .sample, subagentsOpen: false)
        .previewSurface(height: 300)
}

#Preview("Overview · From a swarm") {
    OverviewPreview(data: OverviewData(view: SwarmSample.small.view))
        .previewSurface(height: 520)
}
