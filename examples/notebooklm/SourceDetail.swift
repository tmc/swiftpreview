// SourceDetail is one source opened from the sources pane or from a
// citation: its source guide, metadata, sync state, and indexed passages.

import SwiftUI

/// SourceDetailView shows a source's guide and passages. highlightedPassage
/// is a Passage.id (Citation.passageID): that passage is highlighted and
/// scrolled into view. guideState is the GetSourceGuide request state.
struct SourceDetailView: View {
    var source: Source
    var highlightedPassage: String? = nil
    var guideState: ScreenState = .loaded
    var onBack: () -> Void = {}
    var onSync: () -> Void = {}
    var onRetry: () -> Void = {}
    var onRemove: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        titleBlock
                        statusBanner
                        if source.status == .enabled || source.status == .disabled {
                            guide
                        }
                        metadata
                        if let sync = source.sync {
                            SourceDetailSyncSection(title: source.title, sync: sync, onSync: onSync)
                        }
                        passages
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onAppear {
                    if let highlightedPassage {
                        proxy.scrollTo(highlightedPassage, anchor: .center)
                    }
                }
            }
        }
        .background(.background)
    }

    // MARK: Header

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Label("Sources", systemImage: "chevron.left")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("[", modifiers: .command)
            .help("Back to sources (⌘[)")
            Spacer()
            if !source.url.isEmpty {
                Button {
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.borderless)
                .help("Open original")
            }
            Menu {
                Button("Rename…") {}
                if source.sync != nil {
                    Button("Sync Now", action: onSync)
                } else {
                    Button("Refresh", action: onRetry)
                }
                Button("Copy Link") {}
                Divider()
                Button("Remove Source", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var titleBlock: some View {
        HStack(alignment: .top, spacing: 12) {
            SourceIcon(type: source.type, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.title)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(source.type.label)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        switch source.status {
        case .processing(let p):
            HStack(alignment: .top, spacing: 10) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Reading and indexing… \(Int(p * 100))%")
                        .font(.callout.weight(.medium))
                    ProgressView(value: p)
                        .progressViewStyle(.linear)
                    Text("The source guide and passages appear when processing finishes. You can keep chatting with your other sources.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.07), in: .rect(cornerRadius: 10))
        case .error(let issue):
            VStack(alignment: .leading, spacing: 10) {
                Label("This source couldn't be added", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.red)
                Text(issue.message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Retry", action: onRetry)
                        .buttonStyle(.borderedProminent)
                    Button("Remove Source", role: .destructive, action: onRemove)
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.red.opacity(0.07), in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.red.opacity(0.2)))
        case .disabled:
            Label("Not used in chat. Select this source in the sources pane to include it.", systemImage: "eye.slash")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .enabled:
            EmptyView()
        }
    }

    // MARK: Guide

    private var guide: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Source guide", systemImage: "sparkles")
                .font(.headline)
            switch guideState {
            case .loading:
                VStack(alignment: .leading, spacing: 8) {
                    ForEach([1.0, 0.94, 0.97, 0.6], id: \.self) { w in
                        GeometryReader { g in
                            RoundedRectangle(cornerRadius: 3)
                                .frame(width: g.size.width * w, height: 9)
                        }
                        .frame(height: 9)
                    }
                    HStack(spacing: 6) {
                        ForEach([70.0, 90, 60], id: \.self) { w in
                            Capsule().frame(width: w, height: 20)
                        }
                    }
                    .padding(.top, 4)
                }
                .foregroundStyle(.quaternary)
                .accessibilityLabel("Loading source guide")
            case .failed(let f):
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: f.symbol)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Couldn't load the source guide")
                            .font(.callout.weight(.medium))
                        Text(f.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(f.action, action: onRetry)
                            .controlSize(.small)
                    }
                }
            case .empty:
                Text("No summary is available for this source.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .loaded:
                Text(source.summary)
                    .font(.body)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if !source.topics.isEmpty {
                    Text("Key topics")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    SourceDetailFlow(spacing: 6) {
                        ForEach(source.topics, id: \.self) { t in
                            Button(t) {}
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                                .help("Ask about \(t)")
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: .rect(cornerRadius: 10))
    }

    // MARK: Metadata

    private var metadata: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            metaRow("Type", source.type.label)
            metaRow("Added", "\(shortDate(source.added)) (\(relative(source.added)))")
            if source.words > 0 {
                metaRow("Words", source.words.formatted())
            }
            if !source.url.isEmpty {
                GridRow {
                    Text("Link").foregroundStyle(.secondary)
                    if let u = URL(string: source.url) {
                        Link(source.url, destination: u)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
        .font(.callout)
    }

    private func metaRow(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled)
        }
    }

    // MARK: Passages

    @ViewBuilder
    private var passages: some View {
        if !source.passages.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Passages").font(.headline)
                    Text("\(source.passages.count)").foregroundStyle(.secondary)
                    Spacer()
                    if highlightedPassage != nil {
                        Text("Showing cited passage")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(source.passages) { p in
                    SourceDetailPassage(passage: p, highlighted: p.id == highlightedPassage)
                        .id(p.id)
                }
            }
        }
    }
}

/// SourceDetailPassage is one indexed passage; highlighted marks the one a
/// citation points to.
private struct SourceDetailPassage: View {
    var passage: Passage
    var highlighted: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(highlighted ? Color.accentColor : Color.secondary.opacity(0.25))
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(passage.heading)
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if highlighted {
                        Pill(text: "Cited", symbol: "quote.opening", tint: .accentColor)
                    }
                    if let page = passage.page {
                        Text("p. \(page)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(passage.text)
                    .font(.callout)
                    .lineSpacing(2)
                    .foregroundStyle(highlighted ? .primary : .secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? Color.yellow.opacity(0.18) : .clear, in: .rect(cornerRadius: 6))
        .clipShape(.rect(cornerRadius: 6))
    }
}

/// SourceDetailSyncSection is the nlm sync state of a synced source: the
/// local path, size, and each uploaded part.
private struct SourceDetailSyncSection: View {
    var title: String
    var sync: SyncInfo
    var onSync: () -> Void

    private var syncing: Bool { sync.partsUploaded < sync.parts }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline)
                Spacer()
                freshnessBadge
            }
            Text(sync.path)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.head)
            HStack(spacing: 14) {
                stat("\(sync.files)", "files")
                stat(byteCount(sync.bytes), "total")
                stat("\(sync.parts)", sync.parts == 1 ? "part" : "parts")
            }
            VStack(spacing: 0) {
                ForEach(1...max(sync.parts, 1), id: \.self) { i in
                    partRow(i)
                    if i < sync.parts { Divider().padding(.leading, 34) }
                }
            }
            .background(.background, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            HStack {
                Text(syncing ? "Uploading part \(sync.partsUploaded + 1) of \(sync.parts)…" : "Last synced \(relative(sync.lastSynced))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onSync) {
                    Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(syncing)
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
        .padding(14)
        .background(Color.secondary.opacity(0.06), in: .rect(cornerRadius: 10))
    }

    @ViewBuilder
    private var freshnessBadge: some View {
        if syncing {
            Pill(text: "Syncing", symbol: "arrow.up.circle", tint: .accentColor)
        } else {
            switch sync.freshness {
            case .fresh: Pill(text: "Up to date", symbol: "checkmark", tint: .green)
            case .stale: Pill(text: "Out of date", symbol: "exclamationmark.arrow.triangle.2.circlepath", tint: .orange)
            case .checking: Pill(text: "Checking…", tint: .secondary)
            }
        }
    }

    private func stat(_ v: String, _ k: String) -> some View {
        HStack(spacing: 3) {
            Text(v).font(.callout.weight(.semibold).monospacedDigit())
            Text(k).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func partName(_ i: Int) -> String {
        i == 1 ? title : "\(title) (pt\(i))"
    }

    private func partRow(_ i: Int) -> some View {
        let done = i <= sync.partsUploaded
        let active = i == sync.partsUploaded + 1
        return HStack(spacing: 10) {
            Group {
                if done {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if active {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle.dashed").foregroundStyle(.tertiary)
                }
            }
            .frame(width: 16)
            Text(partName(i))
                .font(.callout)
                .lineLimit(1)
            Spacer()
            Text(done ? byteCount(sync.bytes / max(sync.parts, 1)) : active ? "Uploading" : "Waiting")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }
}

/// SourceDetailFlow lays out its subviews in wrapping rows.
private struct SourceDetailFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x > 0 && x + d.width > width {
                x = 0
                y += row + spacing
                row = 0
            }
            x += d.width + spacing
            maxX = max(maxX, x - spacing)
            row = max(row, d.height)
        }
        return CGSize(width: maxX, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let d = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + d.width > bounds.maxX {
                x = bounds.minX
                y += row + spacing
                row = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(d))
            x += d.width + spacing
            row = max(row, d.height)
        }
    }
}

// MARK: - Previews

private func sourceDetailSample(_ id: String) -> Source {
    SampleData.sources.first { $0.id == id }!
}

#Preview("Source Detail") {
    SourceDetailView(source: sourceDetailSample("s-manual"))
        .frame(width: 480, height: 720)
}

#Preview("Source Detail · Highlighted Passage") {
    SourceDetailView(source: sourceDetailSample("s-manual"), highlightedPassage: "p-dsky")
        .frame(width: 480, height: 720)
}

#Preview("Source Detail · Synced Stale") {
    SourceDetailView(source: sourceDetailSample("s-repo"))
        .frame(width: 480, height: 720)
}

#Preview("Source Detail · Syncing") {
    var s = sourceDetailSample("s-repo")
    s.sync?.partsUploaded = 1
    s.sync?.freshness = .fresh
    return SourceDetailView(source: s)
        .frame(width: 480, height: 720)
}

#Preview("Source Detail · Processing") {
    SourceDetailView(source: sourceDetailSample("s-slides"))
        .frame(width: 480, height: 520)
}

#Preview("Source Detail · Error") {
    SourceDetailView(source: sourceDetailSample("s-private"))
        .frame(width: 480, height: 520)
}

#Preview("Source Detail · Loading Guide") {
    SourceDetailView(source: sourceDetailSample("s-hamilton"), guideState: .loading)
        .frame(width: 480, height: 520)
}

#Preview("Source Detail · Guide Failed") {
    SourceDetailView(source: sourceDetailSample("s-hamilton"), guideState: .failed(.server))
        .frame(width: 480, height: 520)
}

#Preview("Source Detail · No Guide") {
    SourceDetailView(source: sourceDetailSample("s-transcript"), guideState: .empty)
        .frame(width: 480, height: 520)
}
