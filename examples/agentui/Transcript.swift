// Transcript is the long-session view of a coding agent's history: a lazy
// list of a few hundred messages and tool calls with find-in-transcript
// (⌘F, match count, next and previous, highlighted hits that scroll into
// view), older tool calls folded into summary rows, a streaming tail, and
// a "Jump to latest" pill that counts new rows while you read history.
//
//	swiftpreview render -dep Primitives.swift Transcript.swift

import AppKit
import SwiftUI

// MARK: - Model

/// TranscriptTool is the kind of a tool call.
enum TranscriptTool: String, Hashable {
    case read = "Read", grep = "Grep", edit = "Edit", write = "Write", bash = "Bash"

    var systemImage: String {
        switch self {
        case .read: "doc.text"
        case .grep: "magnifyingglass"
        case .edit: "pencil"
        case .write: "doc.badge.plus"
        case .bash: "terminal"
        }
    }
}

/// TranscriptToolCall is one tool call: what ran, on what, and the lines
/// it added and removed.
struct TranscriptToolCall: Hashable {
    var tool: TranscriptTool
    var target: String
    var status: ActivityStatus = .success
    var added = 0
    var removed = 0

    var editsFile: Bool { tool == .edit || tool == .write }
}

/// TranscriptEntryKind is what a transcript entry holds.
enum TranscriptEntryKind: Hashable {
    case user(String)
    case assistant(String)
    case tool(TranscriptToolCall)
}

/// TranscriptEntry is one row of the session. IDs are stable and
/// increase with time.
struct TranscriptEntry: Identifiable, Hashable {
    var id: Int
    var kind: TranscriptEntryKind

    /// searchText is the text find-in-transcript matches against.
    var searchText: String {
        switch kind {
        case .user(let s), .assistant(let s): s
        case .tool(let c): c.target
        }
    }

    var toolCall: TranscriptToolCall? {
        if case .tool(let c) = kind { return c }
        return nil
    }
}

/// TranscriptToolGroup is a run of older tool calls folded into one
/// summary row.
struct TranscriptToolGroup: Identifiable {
    var id: Int
    var entries: [TranscriptEntry]

    var calls: [TranscriptToolCall] { entries.compactMap(\.toolCall) }
    var filesEdited: Int { Set(calls.filter(\.editsFile).map(\.target)).count }
    var added: Int { calls.reduce(0) { $0 + $1.added } }
    var removed: Int { calls.reduce(0) { $0 + $1.removed } }
    var failed: Int { calls.filter { $0.status == .error }.count }
}

/// TranscriptItem is one row of the laid-out transcript: an entry, or a
/// group of folded tool calls.
enum TranscriptItem: Identifiable {
    case entry(TranscriptEntry)
    case group(TranscriptToolGroup)

    var id: Int {
        switch self {
        case .entry(let e): e.id
        case .group(let g): g.id
        }
    }

    var entries: [TranscriptEntry] {
        switch self {
        case .entry(let e): [e]
        case .group(let g): g.entries
        }
    }
}

/// TranscriptMatch is one occurrence of the query: the entry it is in,
/// which occurrence within that entry, and the row that shows it.
struct TranscriptMatch: Hashable {
    var entryID: Int
    var occurrence: Int
    var itemID: Int
}

/// TranscriptStart is where the transcript opens.
enum TranscriptStart: Hashable {
    case top, bottom
    case item(Int)
}

/// TranscriptDemo scripts a preview: it advances the search, folds the
/// open group, or does nothing.
enum TranscriptDemo {
    case none, advanceSearch, collapseHistory
}

// MARK: - Layout and search

enum TranscriptLayout {
    /// groupIDBase offsets group IDs past every entry ID.
    static let groupIDBase = 1_000_000

    /// items folds each run of at least minRun tool calls older than
    /// collapseBefore into a group.
    static func items(_ entries: [TranscriptEntry], collapseBefore: Int, minRun: Int = 3) -> [TranscriptItem] {
        var out: [TranscriptItem] = []
        var run: [TranscriptEntry] = []
        func flush() {
            if run.count >= minRun {
                out.append(.group(TranscriptToolGroup(id: groupIDBase + run[0].id, entries: run)))
            } else {
                out += run.map { .entry($0) }
            }
            run = []
        }
        for e in entries {
            if e.toolCall != nil && e.id < collapseBefore {
                run.append(e)
            } else {
                flush()
                out.append(.entry(e))
            }
        }
        flush()
        return out
    }
}

enum TranscriptSearch {
    /// ranges returns the case-insensitive occurrences of query in text.
    static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        guard !query.isEmpty else { return [] }
        var out: [Range<String.Index>] = []
        var lo = text.startIndex
        while let r = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                 range: lo..<text.endIndex) {
            out.append(r)
            lo = r.upperBound
        }
        return out
    }

    /// matches lists every occurrence of query, in transcript order.
    static func matches(_ query: String, in items: [TranscriptItem]) -> [TranscriptMatch] {
        var out: [TranscriptMatch] = []
        for item in items {
            for e in item.entries {
                let n = ranges(of: query, in: e.searchText).count
                for i in 0..<n {
                    out.append(TranscriptMatch(entryID: e.id, occurrence: i, itemID: item.id))
                }
            }
        }
        return out
    }

    /// highlighted marks each occurrence of query in text, the current
    /// occurrence more strongly.
    static func highlighted(_ text: String, query: String, current: Int?, theme: Theme) -> AttributedString {
        let rs = ranges(of: query, in: text)
        guard !rs.isEmpty else { return AttributedString(text) }
        var out = AttributedString()
        var lo = text.startIndex
        for (i, r) in rs.enumerated() {
            out += AttributedString(String(text[lo..<r.lowerBound]))
            var hit = AttributedString(String(text[r]))
            if i == current {
                hit.backgroundColor = theme.warning
                hit.foregroundColor = Color(hex: 0x18181B)
            } else {
                hit.backgroundColor = theme.warning.opacity(theme.isDark ? 0.28 : 0.3)
            }
            out += hit
            lo = r.upperBound
        }
        out += AttributedString(String(text[lo...]))
        return out
    }
}

/// TranscriptRowContext is what every row needs from the transcript:
/// the query, the current hit and the streaming tail.
struct TranscriptRowContext {
    var query: String
    var current: TranscriptMatch?
    var streamingID: Int?
    var streamStart: Date

    /// occurrence is the current hit's index within entry, if it is there.
    func occurrence(in entry: TranscriptEntry) -> Int? {
        guard let current, current.entryID == entry.id else { return nil }
        return current.occurrence
    }
}

// MARK: - Transcript

/// TranscriptView is a long, searchable session transcript. Tool calls
/// older than the last keepRecent entries fold into summary rows. Rows in
/// live are appended one by one after it appears; a trailing assistant
/// reply streams in.
///
///	TranscriptView(entries: rows)
///	TranscriptView(entries: rows, query: "socket")
///	TranscriptView(entries: rows, start: .item(id), live: next)
struct TranscriptView: View {
    var title: String
    var live: [TranscriptEntry]
    var demo: TranscriptDemo
    var start: TranscriptStart
    let collapseBefore: Int

    @State private var entries: [TranscriptEntry]
    @State private var searchOpen: Bool
    @State private var query: String
    @State private var matches: [TranscriptMatch]
    @State private var current = 0
    @State private var expanded: Set<Int>
    @State private var position = ScrollPosition(idType: Int.self)
    @State private var pinned: Bool
    @State private var unseen = 0
    @State private var streamingID: Int?
    @State private var streamStart = Date()

    init(entries: [TranscriptEntry], title: String = "Session transcript", query: String? = nil,
         start: TranscriptStart = .bottom, keepRecent: Int = 24,
         live: [TranscriptEntry] = [], demo: TranscriptDemo = .none) {
        self.title = title
        self.live = live
        self.demo = demo
        self.start = start
        let cut = entries.count > keepRecent ? entries[entries.count - keepRecent].id : Int.min
        collapseBefore = cut
        let items = TranscriptLayout.items(entries, collapseBefore: cut)
        let found = TranscriptSearch.matches(query ?? "", in: items)
        var open: Set<Int> = []
        if let first = found.first, first.itemID >= TranscriptLayout.groupIDBase { open.insert(first.itemID) }
        if demo == .collapseHistory, case .group(let g)? = items.first(where: { if case .group = $0 { true } else { false } }) {
            open.insert(g.id)
        }
        _entries = State(initialValue: entries)
        _searchOpen = State(initialValue: query != nil)
        _query = State(initialValue: query ?? "")
        _matches = State(initialValue: found)
        _expanded = State(initialValue: open)
        _pinned = State(initialValue: start == .bottom)
    }

    private var items: [TranscriptItem] { TranscriptLayout.items(entries, collapseBefore: collapseBefore) }

    private var context: TranscriptRowContext {
        TranscriptRowContext(query: searchOpen ? query : "",
                             current: matches.indices.contains(current) ? matches[current] : nil,
                             streamingID: streamingID, streamStart: streamStart)
    }

    var body: some View {
        VStack(spacing: 0) {
            TranscriptHeader(title: title, entries: entries.count,
                             toolCalls: entries.filter { $0.toolCall != nil }.count,
                             searchOpen: searchOpen, onFind: openSearch)
            Separator()
            scroller
        }
        .overlay(alignment: .topTrailing) { searchBar }
        .onChange(of: query) { _, _ in refreshMatches(reset: true) }
        .onChange(of: entries.count) { _, _ in refreshMatches(reset: false) }
        .task { await run() }
    }

    @ViewBuilder private var searchBar: some View {
        if searchOpen {
            TranscriptSearchBar(query: $query, current: current, total: matches.count,
                                onNext: { step(1) }, onPrevious: { step(-1) }, onClose: closeSearch)
                .padding(.top, 9)
                .padding(.trailing, 14)
                .toastTransition(edge: .top)
        }
    }

    private var scroller: some View {
        ScrollView {
            TranscriptRows(items: items, context: context, expanded: expanded, onToggle: toggle)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(start == .bottom ? .bottom : .top, for: .initialOffset)
        .defaultScrollAnchor(pinned ? .bottom : nil, for: .sizeChanges)
        .onScrollGeometryChange(for: Bool.self) { g in
            g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 24
        } action: { _, atBottom in
            withMotion(Motion.snappy) {
                pinned = atBottom
                if atBottom { unseen = 0 }
            }
        }
        .overlay(alignment: .bottom) { jumpPill }
    }

    @ViewBuilder private var jumpPill: some View {
        if !pinned {
            ZStack(alignment: .bottom) {
                TranscriptBottomFade().transition(.opacity)
                TranscriptJumpPill(newCount: unseen, action: jumpToLatest)
                    .padding(.bottom, 14)
                    .toastTransition(edge: .bottom)
            }
        }
    }

    // MARK: Actions

    private func openSearch() {
        withMotion(Motion.snappy) { searchOpen = true }
    }

    private func closeSearch() {
        withMotion(Motion.snappy) {
            searchOpen = false
            query = ""
        }
    }

    private func toggle(_ id: Int) {
        withMotion(Motion.smooth) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    private func step(_ d: Int) {
        guard !matches.isEmpty else { return }
        let from = matches[current].itemID
        withMotion(Motion.snappy) { current = (current + d + matches.count) % matches.count }
        reveal(from: from)
    }

    /// reveal opens the group holding the current hit and scrolls to it.
    /// A nearby hit glides into view; a distant one cuts, since animating
    /// across hundreds of unmeasured lazy rows lands short.
    private func reveal(from previous: Int? = nil) {
        guard matches.indices.contains(current) else { return }
        let id = matches[current].itemID
        if isGroup(id) && !expanded.contains(id) {
            withMotion(Motion.smooth) { _ = expanded.insert(id) }
        }
        let near = previous.map { isNear($0, id) } ?? false
        Task {
            if near {
                withMotion(Motion.smooth) { position.scrollTo(id: id, anchor: anchor(for: id)) }
                try? await Task.sleep(for: .seconds(Motion.slow + 0.05))
            }
            await settle(on: id, anchor: anchor(for: id))
        }
    }

    /// isNear reports whether two rows are within a screen or so.
    private func isNear(_ a: Int, _ b: Int) -> Bool {
        let ids = items.map(\.id)
        guard let i = ids.firstIndex(of: a), let j = ids.firstIndex(of: b) else { return false }
        return abs(i - j) <= 10
    }

    private func isGroup(_ id: Int) -> Bool { id >= TranscriptLayout.groupIDBase }

    /// anchor centers a row, but keeps the top of an open group in view.
    private func anchor(for id: Int) -> UnitPoint { isGroup(id) ? UnitPoint(x: 0.5, y: 0.15) : .center }

    /// settle scrolls to id without animation, repeating while the lazy
    /// stack replaces estimated row heights with measured ones.
    private func settle(on id: Int, anchor: UnitPoint) async {
        for _ in 0..<3 {
            position.scrollTo(id: id, anchor: anchor)
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    private func refreshMatches(reset: Bool) {
        let found = TranscriptSearch.matches(searchOpen ? query : "", in: items)
        withMotion(Motion.snappy) {
            matches = found
            current = reset ? 0 : min(current, max(found.count - 1, 0))
        }
        if reset { reveal() }
    }

    private func jumpToLatest() {
        withMotion(Motion.smooth) { position.scrollTo(edge: .bottom) }
    }

    private func append(_ e: TranscriptEntry) {
        withMotion(Motion.gentle) {
            entries.append(e)
            if !pinned { unseen += 1 }
            if case .assistant = e.kind {
                streamingID = e.id
                streamStart = Date()
            }
        }
    }

    private func finish(_ id: Int) {
        guard let i = entries.firstIndex(where: { $0.id == id }), var c = entries[i].toolCall,
              c.status == .running else { return }
        c.status = .success
        withMotion(Motion.tween) { entries[i].kind = .tool(c) }
    }

    // MARK: Script

    private func run() async {
        if case .item(let id) = start {
            await settle(on: id, anchor: .top)
        }
        if searchOpen, matches.indices.contains(current) {
            let id = matches[current].itemID
            await settle(on: id, anchor: anchor(for: id))
        }
        switch demo {
        case .advanceSearch:
            try? await Task.sleep(for: .seconds(0.6))
            step(1)
        case .collapseHistory:
            try? await Task.sleep(for: .seconds(0.5))
            withMotion(Motion.smooth) { expanded.removeAll() }
        case .none:
            break
        }
        await feed()
    }

    private func feed() async {
        for e in live {
            try? await Task.sleep(for: .seconds(0.1))
            guard !Task.isCancelled else { return }
            append(e)
            if e.toolCall?.status == .running {
                try? await Task.sleep(for: .seconds(0.18))
                finish(e.id)
            }
        }
        guard let id = streamingID, let e = entries.last(where: { $0.id == id }) else { return }
        try? await Task.sleep(for: .seconds(TranscriptStreamingText.duration(e.searchText) + 0.8))
        withMotion(Motion.tween) { streamingID = nil }
    }
}

/// TranscriptRows is the lazy stack of transcript rows.
struct TranscriptRows: View {
    var items: [TranscriptItem]
    var context: TranscriptRowContext
    var expanded: Set<Int>
    var onToggle: (Int) -> Void

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                TranscriptItemRow(item: item, context: context,
                                  isOpen: expanded.contains(item.id), onToggle: onToggle)
                    .appearTransition()
            }
        }
        .scrollTargetLayout()
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

/// TranscriptItemRow shows one laid-out item.
struct TranscriptItemRow: View {
    var item: TranscriptItem
    var context: TranscriptRowContext
    var isOpen: Bool
    var onToggle: (Int) -> Void

    var body: some View {
        row.padding(.top, gap)
    }

    @ViewBuilder private var row: some View {
        switch item {
        case .entry(let e):
            TranscriptEntryRow(entry: e, context: context)
        case .group(let g):
            TranscriptToolGroupRow(group: g, context: context, isOpen: isOpen) { onToggle(g.id) }
        }
    }

    /// gap separates turns more than the tool calls within one.
    private var gap: CGFloat {
        guard case .entry(let e) = item else { return 6 }
        switch e.kind {
        case .user: return 18
        case .assistant: return 8
        case .tool: return 0
        }
    }
}

// MARK: - Rows

/// TranscriptEntryRow shows a user message, an assistant reply or a tool
/// call, with any search hits highlighted.
struct TranscriptEntryRow: View {
    var entry: TranscriptEntry
    var context: TranscriptRowContext

    var body: some View {
        let hit = context.occurrence(in: entry)
        Group {
            switch entry.kind {
            case .user(let s):
                TranscriptUserRow(text: s, query: context.query, current: hit)
            case .assistant(let s):
                TranscriptAssistantRow(text: s, query: context.query, current: hit,
                                       streamStart: context.streamingID == entry.id ? context.streamStart : nil)
            case .tool(let c):
                TranscriptToolRow(call: c, query: context.query, current: hit)
            }
        }
        .modifier(TranscriptHitFlash(isCurrent: hit != nil))
    }
}

/// TranscriptHitFlash fades a warm wash and a leading bar in behind the
/// row holding the current search hit.
struct TranscriptHitFlash: ViewModifier {
    var isCurrent: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(alignment: .leading) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: Theme.radiusMD)
                        .fill(theme.warning.opacity(isCurrent ? 0.09 : 0))
                    Capsule()
                        .fill(theme.warning)
                        .frame(width: 2)
                        .padding(.vertical, 3)
                        .scaleEffect(y: isCurrent || reduceMotion ? 1 : 0.3, anchor: .center)
                        .opacity(isCurrent ? 1 : 0)
                }
            }
            .padding(.horizontal, -8)
            .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: isCurrent)
    }
}

/// TranscriptUserRow is the person's message, at the trailing edge.
struct TranscriptUserRow: View {
    var text: String
    var query: String
    var current: Int?
    @Environment(\.theme) private var theme

    var body: some View {
        EndAligned(fraction: 0.78) {
            MessageBubble(variant: .secondary) {
                Text(TranscriptSearch.highlighted(text, query: query, current: current, theme: theme))
                    .contentTransition(.interpolate)
            }
        }
    }
}

/// TranscriptAssistantRow is the agent's reply after a leading dot. With
/// streamStart it streams in with a caret.
struct TranscriptAssistantRow: View {
    var text: String
    var query: String = ""
    var current: Int?
    var streamStart: Date?
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 6))
                .foregroundStyle(streamStart == nil ? theme.foreground : theme.warning)
                .symbolEffect(.pulse, options: .repeating, isActive: streamStart != nil && !reduceMotion)
                .animation(Motion.tween, value: streamStart == nil)
                .offset(y: -1.5)
            content
                .font(.ui(.sm))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var content: some View {
        if let streamStart {
            TranscriptStreamingText(text: text, start: streamStart)
        } else {
            Text(TranscriptSearch.highlighted(text, query: query, current: current, theme: theme))
                .contentTransition(.interpolate)
        }
    }
}

/// TranscriptToolRow is one compact tool call: status, tool, target and
/// diff stats.
struct TranscriptToolRow: View {
    var call: TranscriptToolCall
    var query: String = ""
    var current: Int?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            StatusIcon(call.status, size: 11)
            Image(systemName: call.tool.systemImage)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(theme.mutedForeground)
                .frame(width: 12)
            Text(call.tool.rawValue)
                .font(.code(.xs, .medium))
                .foregroundStyle(theme.foreground)
            Text(TranscriptSearch.highlighted(call.target, query: query, current: current, theme: theme))
                .font(.code(.xs))
                .foregroundStyle(theme.mutedForeground)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if call.editsFile {
                TranscriptDiffStat(added: call.added, removed: call.removed)
            }
        }
        .frame(height: 20)
    }
}

/// TranscriptDiffStat is "+12 −3" in success and destructive colors.
struct TranscriptDiffStat: View {
    var added: Int
    var removed: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text("+\(added)").foregroundStyle(theme.success).numericRoll(added)
            Text("−\(removed)").foregroundStyle(theme.destructive).numericRoll(removed)
        }
        .font(.code(.xs, .medium))
        .fixedSize()
    }
}

/// TranscriptToolGroupRow folds a run of tool calls into one summary
/// row ("12 tool calls · 3 files edited") that expands to list them.
struct TranscriptToolGroupRow: View {
    var group: TranscriptToolGroup
    var context: TranscriptRowContext
    var isOpen: Bool
    var onToggle: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                TranscriptGroupSummary(group: group, hits: hits, isOpen: isOpen)
            }
            .buttonStyle(.pressable)
            .hoverHighlight(radius: Theme.radius)
            HeightCollapse(isOpen: isOpen) { list }
        }
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted.opacity(theme.isDark ? 0.25 : 0.4)))
        .hairline(radius: Theme.radius)
        .animation(Motion.tween, value: hits)
    }

    private var hits: Int {
        group.entries.reduce(0) { $0 + TranscriptSearch.ranges(of: context.query, in: $1.searchText).count }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Separator().padding(.bottom, 4)
            ForEach(Array(group.entries.enumerated()), id: \.element.id) { i, e in
                TranscriptEntryRow(entry: e, context: context)
                    .padding(.horizontal, 10)
                    .staggeredAppear(index: i, isVisible: isOpen)
            }
        }
        .padding(.bottom, 6)
    }
}

/// TranscriptGroupSummary is the trigger row of a folded tool group.
struct TranscriptGroupSummary: View {
    var group: TranscriptToolGroup
    var hits: Int
    var isOpen: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.mutedForeground)
                .frame(width: 14)
            Text("\(group.calls.count) tool calls")
                .font(.ui(.xs, .medium))
                .foregroundStyle(theme.foreground)
            Text(detail)
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground)
                .lineLimit(1)
            if hits > 0 {
                Badge("\(hits) \(hits == 1 ? "match" : "matches")", variant: .outline)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
            Spacer(minLength: 8)
            if group.added + group.removed > 0 {
                TranscriptDiffStat(added: group.added, removed: group.removed)
            }
            Chevron(isOpen: isOpen, size: 10)
                .foregroundStyle(theme.mutedForeground)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .contentShape(Rectangle())
    }

    private var detail: String {
        var parts: [String] = []
        let f = group.filesEdited
        if f > 0 { parts.append("\(f) \(f == 1 ? "file" : "files") edited") }
        if group.failed > 0 { parts.append("\(group.failed) failed") }
        return parts.isEmpty ? "" : "· " + parts.joined(separator: " · ")
    }
}

// MARK: - Streaming

/// TranscriptStreamingText reveals text at a steady rate after start: the
/// newest characters fade up from faint, and a caret trails the text,
/// blinking once it is done.
struct TranscriptStreamingText: View {
    var text: String
    var start: Date
    static let charsPerSecond: Double = 140

    static func duration(_ text: String) -> Double { Double(text.count) / charsPerSecond }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
            let t = max(0, tl.date.timeIntervalSince(start))
            TranscriptStreamFrame(text: text, shown: Int(t * Self.charsPerSecond),
                                  caretOn: t < Self.duration(text) || t.truncatingRemainder(dividingBy: 1) < 0.55)
        }
    }
}

/// TranscriptStreamFrame is one frame of streaming text.
struct TranscriptStreamFrame: View {
    var text: String
    var shown: Int
    var caretOn: Bool
    static let fade = 18
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        let chars = Array(text)
        let n = min(max(shown, 0), chars.count)
        let fade = reduceMotion ? 0 : min(Self.fade, n)
        var out = AttributedString(String(chars[0..<(n - fade)]))
        for i in (n - fade)..<n {
            var c = AttributedString(String(chars[i]))
            c.foregroundColor = theme.foreground.opacity(0.15 + 0.85 * Double(n - i) / Double(Self.fade))
            out += c
        }
        var caret = AttributedString("\u{258D}")
        caret.foregroundColor = theme.foreground.opacity(caretOn ? 0.7 : 0)
        out += caret
        return out
    }
}

// MARK: - Chrome

/// TranscriptBottomFade fades the last rows into the background behind
/// the jump pill.
struct TranscriptBottomFade: View {
    @Environment(\.theme) private var theme

    var body: some View {
        LinearGradient(colors: [theme.background.opacity(0), theme.background.opacity(0.92)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: 64)
            .allowsHitTesting(false)
    }
}

/// TranscriptHeader is the title, live entry counts and the Find button.
struct TranscriptHeader: View {
    var title: String
    var entries: Int
    var toolCalls: Int
    var searchOpen: Bool
    var onFind: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(.sm, .semibold))
                HStack(spacing: 4) {
                    Text("\(entries) entries").numericRoll(entries)
                    Text("·")
                    Text("\(toolCalls) tool calls").numericRoll(toolCalls)
                }
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground)
            }
            Spacer()
            Button(action: onFind) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text("Find")
                    KbdGroup { Kbd("⌘"); Kbd("F") }.padding(.trailing, -4)
                }
            }
            .buttonStyle(.shadcn(.outline, size: .sm))
            .keyboardShortcut("f", modifiers: .command)
            .opacity(searchOpen ? 0 : 1)
            .animation(Motion.hover, value: searchOpen)
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
    }
}

/// TranscriptSearchBar is the find bar: field, "2 of 14", previous,
/// next and close. Return and ⌘G step forward, ⇧Return and ⇧⌘G back,
/// Esc closes.
struct TranscriptSearchBar: View {
    @Binding var query: String
    var current: Int
    var total: Int
    var onNext: () -> Void
    var onPrevious: () -> Void
    var onClose: () -> Void
    @FocusState private var focused: Bool
    @State private var autoFocused = true
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.mutedForeground)
            field
            TranscriptMatchCounter(current: current, total: total, empty: query.isEmpty)
            Separator(vertical: true).frame(height: 16).padding(.horizontal, 2)
            controls
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(width: 360, height: 34)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.popover))
        .hairline(radius: Theme.radius, color: theme.isDark ? theme.input : theme.border)
        .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.1), radius: 10, y: 4)
        .focusRing(focused || autoFocused)
        .onAppear { focused = true }
        .onChange(of: focused) { _, f in if !f { autoFocused = false } }
    }

    private var field: some View {
        TextField("Find in transcript", text: $query)
            .textFieldStyle(.plain)
            .font(.ui(.sm))
            .focused($focused)
            .onSubmit(onNext)
            .onKeyPress(.return, phases: .down) { press in
                guard press.modifiers.contains(.shift) else { return .ignored }
                onPrevious()
                return .handled
            }
            .onKeyPress(.escape) {
                onClose()
                return .handled
            }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button(action: onPrevious) { Image(systemName: "chevron.up") }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .help("Previous match")
                .disabled(total == 0)
            Button(action: onNext) { Image(systemName: "chevron.down") }
                .keyboardShortcut("g", modifiers: .command)
                .help("Next match")
                .disabled(total == 0)
            Button(action: onClose) { Image(systemName: "xmark") }
                .help("Close")
        }
        .buttonStyle(.shadcn(.ghost, size: .iconXs))
        .font(.system(size: 11, weight: .semibold))
    }
}

/// TranscriptMatchCounter is "2 of 14", rolling as the hit or the total
/// changes, and "No results" in destructive when nothing matches.
struct TranscriptMatchCounter: View {
    var current: Int
    var total: Int
    var empty: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Group {
            if total > 0 {
                Text("\(current + 1) of \(total)")
                    .numericRoll(current * 10_000 + total)
                    .foregroundStyle(theme.mutedForeground)
            } else if !empty {
                Text("No results").foregroundStyle(theme.destructive)
            }
        }
        .font(.ui(.xs, .medium))
        .lineLimit(1)
        .fixedSize()
        .transition(.opacity)
        .animation(Motion.tween, value: total == 0)
    }
}

/// TranscriptJumpPill floats over the bottom of a scrolled-up transcript
/// and returns to the latest row. A count of rows that arrived while
/// reading rolls up beside it.
struct TranscriptJumpPill: View {
    var newCount: Int
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                Text("Jump to latest")
                if newCount > 0 {
                    count.transition(Motion.swap(reduceMotion: reduceMotion))
                }
            }
            .font(.ui(.xs, .medium))
            .foregroundStyle(theme.foreground)
            .padding(.leading, 12)
            .padding(.trailing, newCount > 0 ? 5 : 12)
            .frame(height: 30)
            .background(Capsule().fill(hovering ? theme.accent : theme.popover))
            .overlay(Capsule().strokeBorder(theme.isDark ? theme.input : theme.border, lineWidth: 1))
            .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.12), radius: 8, y: 3)
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.snappy, value: newCount > 0)
    }

    private var count: some View {
        Text("\(newCount) new")
            .numericRoll(newCount)
            .font(.ui(.xs, .semibold))
            .foregroundStyle(theme.primaryForeground)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Capsule().fill(theme.primary))
    }
}

// MARK: - Sample session

/// TranscriptSample builds a deterministic long session in the
/// swiftpreview repository.
enum TranscriptSample {
    static let files = [
        "ctl.go", "gallery.go", "main.go", "mcpserver/gallery_client.go",
        "mcpserver/server.go", "render.go", "ctl_test.go", "examples/agentui/Primitives.swift",
    ]

    static let commands = [
        "go test ./...", "go vet ./...", "git diff --stat",
        "swiftpreview list -dep Primitives.swift Chat.swift", "go test -run TestCtl ./...",
    ]

    static let patterns = ["socket", "tileUpsert", "func render", "agent_id", "ghostCursor"]

    static let prompts = [
        "The gallery drops tiles when two agents publish at once. Can you find out why?",
        "Make ctl retry once when the control socket is busy instead of failing.",
        "Add a cursor subcommand so agents can show what they are doing.",
        "Why does render hang when the socket path is longer than 104 bytes?",
        "Write a test for tile-upsert replacing an existing tile.",
        "Ghost cursors should fade out after a few seconds of no updates.",
        "Clean up the gallery client: the reconnect loop is hard to follow.",
        "Can the MCP server auto-publish renders to the gallery when it is running?",
        "Rename agentId to agent_id in the JSON so it matches the CLI.",
        "go vet complains about a copied mutex in gallery.go, fix it.",
        "Show the socket path in swiftpreview ctl -h output.",
        "Run the whole test suite and summarize what is still failing.",
    ]

    static let replies = [
        "Tiles were keyed by file path, so two agents rendering the same file overwrote each other. Keys now include the agent id, and the gallery test covers both publishing at once.",
        "ctl now retries the dial once after 200 ms when the socket returns EAGAIN, then gives up with a wrapped error naming the socket path.",
        "Added swiftpreview ctl cursor AGENT TILE X Y STATE MESSAGE. The gallery draws one ghost cursor per agent and replaces it on every update.",
        "Unix socket paths are limited to 104 bytes on macOS. The socket now lives under TMPDIR with a short name, and ctl reports a clear error if the path is still too long.",
        "TestTileUpsertReplace publishes the same tile twice and checks the gallery holds one tile with the second PNG. It passes with -count=20.",
        "Cursors now carry a last-seen time; the gallery fades a cursor out after 4 s without an update and removes it after 10 s.",
        "The reconnect loop is now a single function with exponential backoff capped at 2 s, and the socket is reopened only after a write fails.",
        "When the gallery socket exists, render_preview and edit_and_render upsert a tile after each successful render. Pass gallery_tile none to opt out.",
        "The JSON field is agent_id everywhere now; the old agentId spelling is gone and the gallery reads only the new name.",
        "The gallery struct was copied by value into the handler. It is a pointer now, and go vet is clean.",
        "ctl -h prints the default socket path and notes that -socket overrides it.",
        "All packages pass except examples/agentui, where two previews time out on the loaded machine. Rerunning them alone passes.",
    ]

    /// session returns about eleven entries per turn, ending with a
    /// prompt that has no reply yet when awaitingReply is set.
    static func session(turns: Int = 26, awaitingReply: Bool = false) -> [TranscriptEntry] {
        var out: [TranscriptEntry] = []
        func add(_ k: TranscriptEntryKind) { out.append(TranscriptEntry(id: out.count, kind: k)) }
        for t in 0..<turns {
            add(.user(prompts[t % prompts.count]))
            let n = 4 + (t * 7) % 11
            for i in 0..<n { add(.tool(call(turn: t, step: i))) }
            add(.assistant(replies[t % replies.count]))
        }
        if awaitingReply { add(.user(prompts[10])) }
        return out
    }

    static func call(turn t: Int, step i: Int) -> TranscriptToolCall {
        let file = files[(t + i * 3) % files.count]
        switch (t * 3 + i) % 6 {
        case 0, 3: return TranscriptToolCall(tool: .read, target: file)
        case 1: return TranscriptToolCall(tool: .grep, target: "\"\(patterns[(t + i) % patterns.count])\" \(file)")
        case 2, 4: return TranscriptToolCall(tool: .edit, target: file, added: 2 + (t * 7 + i * 5) % 38, removed: (t + i * 3) % 11)
        default:
            let failed = (t * i) % 13 == 5
            return TranscriptToolCall(tool: .bash, target: commands[(t + i) % commands.count],
                                      status: failed ? .error : .success)
        }
    }

    /// live is the next few rows of a turn: tool calls that start running
    /// and an assistant reply that streams, with IDs from next.
    static func live(from next: Int) -> [TranscriptEntry] {
        let kinds: [TranscriptEntryKind] = [
            .tool(TranscriptToolCall(tool: .grep, target: "\"socket\" ctl.go", status: .running)),
            .tool(TranscriptToolCall(tool: .read, target: "ctl.go", status: .running)),
            .tool(TranscriptToolCall(tool: .edit, target: "ctl.go", status: .running, added: 14, removed: 3)),
            .assistant("ctl -h now prints the resolved socket path on its own line, under the usage summary, and says that -socket overrides it. The flag test checks both lines."),
        ]
        return kinds.enumerated().map { TranscriptEntry(id: next + $0.offset, kind: $0.element) }
    }

    /// userIDs lists the IDs of the person's messages, oldest first.
    static func userIDs(_ entries: [TranscriptEntry]) -> [Int] {
        entries.compactMap { if case .user = $0.kind { $0.id } else { nil } }
    }
}

let transcriptSampleSession = TranscriptSample.session()
let transcriptSampleAwaiting = TranscriptSample.session(awaitingReply: true)

// MARK: - Previews

#Preview("Transcript") {
    TranscriptView(entries: transcriptSampleSession)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Transcript · Search") {
    TranscriptView(entries: transcriptSampleSession, query: "socket", demo: .advanceSearch)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Transcript · Jump to latest") {
    let rows = transcriptSampleAwaiting
    let ids = TranscriptSample.userIDs(rows)
    TranscriptView(entries: rows, start: .item(ids[ids.count - 4]),
                   live: TranscriptSample.live(from: rows.count))
        .previewSurface(height: 520, padding: 0)
}

#Preview("Transcript · Collapsed history") {
    TranscriptView(entries: transcriptSampleSession, start: .top, demo: .collapseHistory)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Transcript · Streaming") {
    let rows = transcriptSampleAwaiting
    TranscriptView(entries: rows, live: TranscriptSample.live(from: rows.count))
        .previewSurface(height: 520, padding: 0)
}
