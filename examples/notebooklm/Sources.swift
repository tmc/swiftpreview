// Sources is the left pane of a notebook window: the notebook's sources,
// with checkboxes that choose which ones chat and studio use.

import SwiftUI

/// SourcesPane lists a workspace's sources grouped by label, with
/// selection checkboxes, processing and sync status, and freshness badges.
struct SourcesPane: View {
    var workspace: Workspace
    var onOpen: (Source) -> Void
    var onAdd: () -> Void

    @State private var expanded: String?
    @State private var filter: String?
    @State private var grouped: Bool
    @State private var hovered: String?

    /// expandedSourceID opens a failed source's error details;
    /// labelFilter shows only sources with that SourceLabel id; grouped
    /// draws a section per label instead of label pills on each row.
    init(
        workspace: Workspace,
        onOpen: @escaping (Source) -> Void = { _ in },
        onAdd: @escaping () -> Void = {},
        expandedSourceID: String? = nil,
        labelFilter: String? = nil,
        grouped: Bool = true
    ) {
        self.workspace = workspace
        self.onOpen = onOpen
        self.onAdd = onAdd
        _expanded = State(initialValue: expandedSourceID)
        _filter = State(initialValue: labelFilter)
        _grouped = State(initialValue: grouped)
    }

    private var state: ScreenState {
        if workspace.sourcesState == .loaded && workspace.sources.isEmpty { return .empty }
        return workspace.sourcesState
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            StateSwitch(state: state) {
                list
            } empty: {
                SourcesEmptyDropZone(onAdd: onAdd)
            } loading: {
                SkeletonRows(count: 7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }

    // MARK: Header

    private var header: some View {
        PaneHeader(title: "Sources", subtitle: workspace.sources.isEmpty ? nil : "\(workspace.sources.count)") {
            HStack(spacing: 6) {
                if !workspace.labels.isEmpty {
                    filterMenu
                }
                Button(action: onAdd) {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .help("Add sources (⇧⌘A)")
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: $filter) {
                Text("All Sources").tag(String?.none)
                Divider()
                ForEach(workspace.labels) { l in
                    Text(l.name).tag(String?.some(l.id))
                }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle("Group by Label", isOn: $grouped)
        } label: {
            Image(systemName: filter == nil
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Filter by label")
    }

    // MARK: List

    private var visible: [Source] {
        guard let filter else { return workspace.sources }
        return workspace.sources.filter { $0.labelIDs.contains(filter) }
    }

    private var selectable: [Source] {
        visible.filter(\.isSelectable)
    }

    private var sections: [(title: String?, color: Color, sources: [Source])] {
        guard grouped else { return [(nil, .secondary, visible)] }
        var out: [(title: String?, color: Color, sources: [Source])] = []
        for l in workspace.labels {
            let s = visible.filter { $0.labelIDs.first == l.id }
            if !s.isEmpty { out.append((l.name, l.color, s)) }
        }
        let rest = visible.filter { s in !workspace.labels.contains { $0.id == s.labelIDs.first } }
        if !rest.isEmpty { out.append((out.isEmpty ? nil : "Unlabeled", .secondary, rest)) }
        return out
    }

    private var list: some View {
        VStack(spacing: 0) {
            if let filter, let l = workspace.labels.first(where: { $0.id == filter }) {
                filterBar(l)
            }
            selectAllRow
            Divider().padding(.horizontal, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(sections, id: \.title) { section in
                        if let title = section.title {
                            sectionHeader(title, color: section.color, count: section.sources.count)
                        }
                        ForEach(section.sources) { s in
                            row(s)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            Divider()
            footer
        }
    }

    private func filterBar(_ l: SourceLabel) -> some View {
        HStack(spacing: 6) {
            Circle().fill(l.color).frame(width: 7, height: 7)
            Text("Showing \(l.name)").font(.caption)
            Spacer()
            Button("Show All") { filter = nil }
                .buttonStyle(.link)
                .font(.caption)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(l.color.opacity(0.08))
    }

    private var selectAllRow: some View {
        let bindings = selectable.map(binding)
        return HStack {
            Toggle(sources: bindings, isOn: \.self) {
                Text("Select all sources")
            }
            .toggleStyle(.checkbox)
            .disabled(bindings.isEmpty)
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func sectionHeader(_ title: String, color: Color, count: Int) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
            Text("\(count)").foregroundStyle(.tertiary)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 3)
    }

    private var footer: some View {
        let n = workspace.sources.filter { workspace.selectedSources.contains($0.id) }.count
        return HStack {
            Text("\(n) of \(workspace.sources.count) sources used in chat")
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 28)
    }

    // MARK: Rows

    private func binding(_ s: Source) -> Binding<Bool> {
        Binding(
            get: { workspace.selectedSources.contains(s.id) },
            set: { on in
                if on {
                    workspace.selectedSources.insert(s.id)
                } else {
                    workspace.selectedSources.remove(s.id)
                }
            })
    }

    private func row(_ s: Source) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 9) {
                Toggle("Use \(s.title)", isOn: binding(s))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(!s.isSelectable)
                SourceIcon(type: s.type, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title)
                        .font(.callout)
                        .lineLimit(1)
                        .foregroundStyle(s.status.isError ? .secondary : .primary)
                    detail(s)
                        .lineLimit(1)
                    if s.currentFreshness == .stale {
                        staleBadge(s)
                    }
                }
                Spacer(minLength: 4)
                trailing(s)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(.rect)
            .onTapGesture {
                if s.status.isError {
                    expanded = expanded == s.id ? nil : s.id
                } else {
                    onOpen(s)
                }
            }

            if expanded == s.id, case .error(let issue) = s.status {
                SourcesIssueDetail(source: s, issue: issue)
                    .padding(.leading, 41)
                    .padding(.trailing, 8)
                    .padding(.bottom, 8)
            }
        }
        .background(
            (hovered == s.id || expanded == s.id) ? Color.primary.opacity(0.05) : .clear,
            in: .rect(cornerRadius: 7))
        .onHover { hovered = $0 ? s.id : (hovered == s.id ? nil : hovered) }
        .contextMenu { menu(s) }
    }

    @ViewBuilder
    private func detail(_ s: Source) -> some View {
        switch s.status {
        case .processing(let p):
            HStack(spacing: 6) {
                ProgressView(value: p)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .frame(width: 70)
                Text("Processing \(Int(p * 100))%")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case .error:
            Text("Couldn't add · \(s.type.label)")
                .font(.caption)
                .foregroundStyle(.red)
        case .enabled, .disabled:
            if let sync = s.sync {
                if sync.partsUploaded < sync.parts {
                    HStack(spacing: 6) {
                        ProgressView(value: Double(sync.partsUploaded), total: Double(sync.parts))
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                            .frame(width: 60)
                        Text("Uploading part \(sync.partsUploaded + 1) of \(sync.parts)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                } else {
                    Text("\(sync.parts) parts · \(sync.files) files · \(byteCount(sync.bytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if !grouped && !s.labelIDs.isEmpty {
                HStack(spacing: 4) {
                    ForEach(workspace.labels.filter { s.labelIDs.contains($0.id) }) { l in
                        Pill(text: l.name, tint: l.color)
                    }
                    Text(s.words.formatted() + " words")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("\(s.type.label) · \(s.words.formatted()) words")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func trailing(_ s: Source) -> some View {
        if case .error(let issue) = s.status {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .help(issue.message)
        } else if let sync = s.sync, sync.partsUploaded < sync.parts {
            Image(systemName: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
                .help("Syncing \(sync.path)")
        } else if s.currentFreshness == .checking {
            ProgressView().controlSize(.mini)
                .help("Checking for changes")
        }
    }

    private func staleBadge(_ s: Source) -> some View {
        Button {
        } label: {
            Label("Out of date — Sync", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.orange.opacity(0.14), in: .capsule)
                .foregroundStyle(.orange)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .help(s.sync.map { "\($0.path) changed since it was synced \(relative($0.lastSynced))" }
              ?? "The original changed since it was added")
    }

    @ViewBuilder
    private func menu(_ s: Source) -> some View {
        Button("Open Source Guide") { onOpen(s) }
            .disabled(s.status.isError)
        Button("Rename…") {}
        if s.sync != nil {
            Button("Sync Now") {}
        } else if s.status.isError {
            Button("Retry") {}
        } else {
            Button("Refresh") {}
                .disabled(s.freshness == nil)
        }
        Menu("Add Label") {
            ForEach(workspace.labels) { l in
                Toggle(l.name, isOn: .constant(s.labelIDs.contains(l.id)))
            }
            Divider()
            Button("New Label…") {}
        }
        Divider()
        Button("Remove Source", role: .destructive) {}
    }
}

extension Source {
    /// isSelectable reports whether the source can be used in chat.
    fileprivate var isSelectable: Bool {
        switch status {
        case .enabled, .disabled: true
        case .processing, .error: false
        }
    }

    /// currentFreshness is the sync freshness for synced sources and the
    /// Drive freshness otherwise.
    fileprivate var currentFreshness: Freshness? {
        sync?.freshness ?? freshness
    }
}

/// SourcesIssueDetail is a failed source's expanded error with recovery
/// actions.
private struct SourcesIssueDetail: View {
    var source: Source
    var issue: SourceIssue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(issue.message)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            if !source.url.isEmpty {
                Text(source.url)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack(spacing: 6) {
                Button("Retry") {}
                    .buttonStyle(.bordered)
                Button("Remove", role: .destructive) {}
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.red.opacity(0.07), in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.red.opacity(0.2)))
    }
}

/// SourcesEmptyDropZone invites a first source in a new notebook.
private struct SourcesEmptyDropZone: View {
    var onAdd: () -> Void
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Add your first source")
                    .font(.headline)
                Text("Drop PDFs, text, Markdown, or audio files here. You can also add websites, YouTube videos, Google Docs, and pasted text.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onAdd) {
                    Label("Add Source", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 4)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(targeted ? Color.accentColor.opacity(0.08) : .clear, in: .rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.45),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .dropDestination(for: URL.self) { _, _ in true } isTargeted: { targeted = $0 }
            Text("Sources stay private to this notebook unless you share it.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Spacer()
            Spacer()
        }
        .padding(18)
    }
}

// MARK: - Previews

private func sourcesSyncingWorkspace() -> Workspace {
    var sources = SampleData.sources
    if let i = sources.firstIndex(where: { $0.id == "s-repo" }) {
        sources[i].sync?.partsUploaded = 1
        sources[i].sync?.freshness = .fresh
        sources[i].sync?.lastSynced = Sample.ago(minutes: 1)
    }
    return Workspace(sources: sources)
}

#Preview("Sources") {
    SourcesPane(workspace: Workspace())
        .frame(width: 320, height: 700)
}

#Preview("Sources · Ungrouped") {
    SourcesPane(workspace: Workspace(), grouped: false)
        .frame(width: 320, height: 600)
}

#Preview("Sources · Label Filter") {
    SourcesPane(workspace: Workspace(), labelFilter: "l-sw")
        .frame(width: 320, height: 500)
}

#Preview("Sources · Syncing") {
    SourcesPane(workspace: sourcesSyncingWorkspace())
        .frame(width: 320, height: 700)
}

#Preview("Sources · Failed Source Expanded") {
    SourcesPane(workspace: Workspace(), expandedSourceID: "s-private")
        .frame(width: 320, height: 700)
}

#Preview("Sources · Empty") {
    SourcesPane(workspace: .empty)
        .frame(width: 320, height: 600)
}

#Preview("Sources · Loading") {
    let w = Workspace()
    w.sourcesState = .loading
    return SourcesPane(workspace: w)
        .frame(width: 320, height: 600)
}

#Preview("Sources · Error") {
    let w = Workspace()
    w.sourcesState = .failed(.offline)
    return SourcesPane(workspace: w)
        .frame(width: 320, height: 600)
}
