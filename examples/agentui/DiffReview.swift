// DiffReview is the review surface for a multi-file change set an agent
// proposes: a file list with status letters and +/- counts, a unified or
// side-by-side diff per file with syntax highlighting, per-hunk Accept and
// Reject, Accept all / Reject all, and a summary bar that counts reviewed
// files.
//
// Built from Primitives.swift: SyntaxHighlighter, Badge, buttons, PillTabs,
// StatusIcon, HeightCollapse and the Motion helpers. Render with:
//
//	swiftpreview render -dep Primitives.swift -index 0 DiffReview.swift
//
// The app shell can show a fixed change set,
//
//	DiffReview(files: files)
//
// or drive one through a model it keeps:
//
//	let model = DiffReviewModel(files: files, selection: files.first?.id)
//	DiffReview(model: model)
//	model.resolve(hunk: id, in: path, .accepted)

import SwiftUI

// MARK: - Model

/// DiffReviewFileStatus is a file's git status letter.
enum DiffReviewFileStatus: String {
    case modified = "M", added = "A", deleted = "D", renamed = "R"

    var title: String {
        switch self {
        case .modified: "Modified"
        case .added: "Added"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        }
    }
}

/// DiffReviewLineKind is the role of one line in a hunk.
enum DiffReviewLineKind: Hashable { case context, added, removed }

/// DiffReviewLine is one line of a hunk with its old and new line numbers.
struct DiffReviewLine: Hashable {
    var kind: DiffReviewLineKind
    var text: String
    var old: Int?
    var new: Int?
}

/// DiffReviewDecision is the reviewer's verdict on a hunk.
enum DiffReviewDecision: Hashable { case pending, accepted, rejected }

/// DiffReviewHunk is one @@ block of a file diff.
struct DiffReviewHunk: Identifiable, Hashable {
    var id: String
    /// range is the compact "-14,5 +14,6" form of the @@ line.
    var range: String
    /// context is the text after the @@ range, such as a function.
    var context: String
    var lines: [DiffReviewLine]
    var decision: DiffReviewDecision

    /// init parses patch, whose lines start with "+", "-" or " ", and
    /// numbers them from oldStart and newStart. context is the text after
    /// the @@ range, such as the enclosing function.
    init(oldStart: Int, newStart: Int, context: String = "", patch: String,
         decision: DiffReviewDecision = .pending) {
        var lines: [DiffReviewLine] = []
        var o = oldStart, n = newStart
        for raw in patch.components(separatedBy: "\n") {
            let sign = raw.first
            let text = raw.isEmpty ? "" : String(raw.dropFirst())
            switch sign {
            case "+":
                lines.append(DiffReviewLine(kind: .added, text: text, new: n)); n += 1
            case "-":
                lines.append(DiffReviewLine(kind: .removed, text: text, old: o)); o += 1
            default:
                lines.append(DiffReviewLine(kind: .context, text: text, old: o, new: n)); o += 1; n += 1
            }
        }
        let oldCount = lines.filter { $0.kind != .added }.count
        let newCount = lines.filter { $0.kind != .removed }.count
        self.id = "\(oldStart)+\(newStart)"
        self.range = "-\(oldStart),\(oldCount) +\(newStart),\(newCount)"
        self.context = context
        self.lines = lines
        self.decision = decision
    }

    /// header is the full @@ line.
    var header: String { "@@ \(range) @@" + (context.isEmpty ? "" : " " + context) }

    var additions: Int { lines.filter { $0.kind == .added }.count }
    var deletions: Int { lines.filter { $0.kind == .removed }.count }
}

/// DiffReviewFile is one changed file in the set.
struct DiffReviewFile: Identifiable, Hashable {
    var path: String
    var oldPath: String?
    var status: DiffReviewFileStatus
    var language: CodeLanguage
    var hunks: [DiffReviewHunk]

    var id: String { path }

    init(_ path: String, status: DiffReviewFileStatus = .modified, oldPath: String? = nil,
         language: CodeLanguage? = nil, hunks: [DiffReviewHunk]) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.language = language ?? CodeLanguage(name: (path as NSString).pathExtension)
        self.hunks = hunks
    }

    var name: String { (path as NSString).lastPathComponent }
    var directory: String { (path as NSString).deletingLastPathComponent }

    /// isReviewed reports whether every hunk has a decision.
    var isReviewed: Bool { hunks.allSatisfy { $0.decision != .pending } }

    /// additions and deletions count the lines that will land: rejected
    /// hunks drop out.
    var additions: Int { hunks.filter { $0.decision != .rejected }.reduce(0) { $0 + $1.additions } }
    var deletions: Int { hunks.filter { $0.decision != .rejected }.reduce(0) { $0 + $1.deletions } }
}

/// DiffReviewLayout is unified or side-by-side.
enum DiffReviewLayout: String, Hashable, CaseIterable {
    case unified = "Unified", split = "Split"
}

/// DiffReviewModel holds a change set under review. Mutate it inside
/// withMotion to animate the result.
@MainActor @Observable
final class DiffReviewModel {
    var files: [DiffReviewFile]
    var selection: DiffReviewFile.ID?
    var layout: DiffReviewLayout
    var showsFileList: Bool
    /// autoAdvance selects the next unreviewed file once the selected
    /// one is fully reviewed.
    var autoAdvance: Bool

    init(files: [DiffReviewFile], selection: DiffReviewFile.ID? = nil, layout: DiffReviewLayout = .unified,
         showsFileList: Bool = true, autoAdvance: Bool = true) {
        self.files = files
        self.selection = selection ?? files.first(where: { !$0.isReviewed })?.id ?? files.first?.id
        self.layout = layout
        self.showsFileList = showsFileList
        self.autoAdvance = autoAdvance
    }

    var selectedFile: DiffReviewFile? { files.first { $0.id == selection } }
    var reviewedCount: Int { files.filter(\.isReviewed).count }
    var additions: Int { files.reduce(0) { $0 + $1.additions } }
    var deletions: Int { files.reduce(0) { $0 + $1.deletions } }
    var hasPending: Bool { reviewedCount < files.count }

    /// resolve records decision for one hunk.
    func resolve(hunk: DiffReviewHunk.ID, in file: DiffReviewFile.ID, _ decision: DiffReviewDecision) {
        guard let f = files.firstIndex(where: { $0.id == file }),
              let h = files[f].hunks.firstIndex(where: { $0.id == hunk }) else { return }
        files[f].hunks[h].decision = decision
    }

    /// resolveAll records decision for every pending hunk.
    func resolveAll(_ decision: DiffReviewDecision) {
        for f in files.indices {
            for h in files[f].hunks.indices where files[f].hunks[h].decision == .pending {
                files[f].hunks[h].decision = decision
            }
        }
    }

    /// selectNextPending selects the first unreviewed file after the
    /// selection, wrapping around.
    func selectNextPending() {
        let start = files.firstIndex { $0.id == selection } ?? -1
        let order = files.indices.map { (start + 1 + $0) % files.count }
        if let next = order.first(where: { !files[$0].isReviewed }) {
            selection = files[next].id
        }
    }
}

extension Theme {
    /// diffReviewRenamed is the accent for renamed files.
    var diffReviewRenamed: Color { Color(hex: isDark ? 0x60A5FA : 0x2563EB) }

    func diffReviewColor(_ s: DiffReviewFileStatus) -> Color {
        switch s {
        case .modified: warning
        case .added: success
        case .deleted: destructive
        case .renamed: diffReviewRenamed
        }
    }
}

// MARK: - Root

/// DiffReview is the full review surface: summary bar, file list and the
/// selected file's diff. With no files it shows the empty state.
///
/// DiffReview(files:) seeds its own model once; give it a new .id to
/// show a different change set, or use DiffReview(model:).
struct DiffReview: View {
    private let external: DiffReviewModel?
    @State private var owned: DiffReviewModel?
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(files: [DiffReviewFile], selection: DiffReviewFile.ID? = nil, layout: DiffReviewLayout = .unified,
         showsFileList: Bool = true) {
        external = nil
        _owned = State(initialValue: DiffReviewModel(files: files, selection: selection, layout: layout,
                                                     showsFileList: showsFileList))
    }

    /// init(model:) shows a model the caller keeps and mutates.
    init(model: DiffReviewModel) {
        external = model
        _owned = State(initialValue: nil)
    }

    private var model: DiffReviewModel { external ?? owned ?? DiffReviewModel(files: []) }

    var body: some View {
        VStack(spacing: 0) {
            DiffReviewSummaryBar(model: model)
            Separator()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusXL))
        .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
        .onChange(of: model.reviewedCount) { old, new in
            if new > old { advanceSoon() }
        }
    }

    @ViewBuilder private var content: some View {
        if model.files.isEmpty {
            DiffReviewEmptyState()
        } else {
            HStack(spacing: 0) {
                if model.showsFileList {
                    DiffReviewFileList(model: model)
                        .frame(width: 196)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                    Separator(vertical: true)
                }
                DiffReviewFilePane(model: model)
            }
        }
    }

    private func advanceSoon() {
        guard model.autoAdvance, model.selectedFile?.isReviewed == true, model.hasPending else { return }
        let from = model.selection
        Task {
            try? await Task.sleep(for: .seconds(0.7))
            guard model.selection == from else { return }
            withMotion(Motion.smooth) { model.selectNextPending() }
        }
    }
}

// MARK: - Summary bar

/// DiffReviewSummaryBar shows review progress, the net +/- of the
/// accepted change and Accept all / Reject all.
struct DiffReviewSummaryBar: View {
    var model: DiffReviewModel
    @State private var completions = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            sidebarToggle
            progressLabel
            if total > 0 {
                DiffReviewProgress(fraction: fraction).frame(width: 64)
            }
            Spacer(minLength: 8)
            if total > 0 {
                DiffReviewStats(additions: model.additions, deletions: model.deletions)
                    .font(.code(.xs, .medium))
            }
            actions
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .frame(height: 44)
        .onChange(of: allReviewed) { _, done in
            if done && !reduceMotion { completions += 1 }
        }
    }

    private var total: Int { model.files.count }
    private var allReviewed: Bool { total > 0 && model.reviewedCount == total }
    private var fraction: Double { total == 0 ? 0 : Double(model.reviewedCount) / Double(total) }

    private var sidebarToggle: some View {
        Button {
            withMotion(Motion.smooth) { model.showsFileList.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
        }
        .buttonStyle(.shadcn(.ghost, size: .iconSm))
        .foregroundStyle(model.showsFileList ? theme.foreground : theme.mutedForeground)
        .disabled(total == 0)
        .help(model.showsFileList ? "Hide files" : "Show files")
    }

    private var progressLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: allReviewed ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(allReviewed ? theme.success : theme.mutedForeground)
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                .symbolEffect(.bounce, value: completions)
                .animation(Motion.tween, value: allReviewed)
            Text(progressText)
                .font(.ui(.sm, .medium))
                .numericRoll(model.reviewedCount)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var progressText: String {
        if total == 0 { return "0 files changed" }
        if allReviewed { return "All \(total) files reviewed" }
        return "\(model.reviewedCount) of \(total) files reviewed"
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button {
                withMotion(Motion.snappy) { model.resolveAll(.rejected) }
            } label: {
                Text("Reject all")
            }
            .buttonStyle(.shadcn(.ghost, size: .xs))
            Button {
                withMotion(Motion.snappy) { model.resolveAll(.accepted) }
            } label: {
                Label("Accept all", systemImage: "checkmark").labelStyle(DiffReviewTightLabel())
            }
            .buttonStyle(.shadcn(.default, size: .xs))
        }
        .disabled(!model.hasPending)
    }
}

/// DiffReviewProgress is a thin capsule progress bar whose fill eases to
/// fraction and turns green when full.
struct DiffReviewProgress: View {
    var fraction: Double
    @Environment(\.theme) private var theme

    var body: some View {
        Capsule()
            .fill(theme.muted)
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule()
                        .fill(fraction >= 1 ? theme.success : theme.primary)
                        .frame(width: max(fraction > 0 ? 4 : 0, g.size.width * fraction))
                }
            }
            .frame(height: 4)
            .animation(Motion.smooth, value: fraction)
    }
}

/// DiffReviewStats is the "+12 −3" pair; each number rolls as it changes.
struct DiffReviewStats: View {
    var additions: Int
    var deletions: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            Text("+\(additions)").foregroundStyle(theme.success).numericRoll(additions)
            Text("−\(deletions)").foregroundStyle(theme.destructive).numericRoll(deletions)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// DiffReviewTightLabel is a label style with a 4pt icon gap.
struct DiffReviewTightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10, weight: .bold))
            configuration.title
        }
    }
}

// MARK: - File list

/// DiffReviewFileList lists the change set grouped by directory. The
/// selection pill slides between rows.
struct DiffReviewFileList: View {
    var model: DiffReviewModel
    @Namespace private var namespace
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(groups, id: \.0) { dir, files in
                    section(dir, files)
                }
            }
            .padding(8)
        }
    }

    private var groups: [(String, [(Int, DiffReviewFile)])] {
        var order: [String] = []
        var byDir: [String: [(Int, DiffReviewFile)]] = [:]
        for (i, f) in model.files.enumerated() {
            if byDir[f.directory] == nil { order.append(f.directory) }
            byDir[f.directory, default: []].append((i, f))
        }
        return order.map { ($0, byDir[$0] ?? []) }
    }

    private func section(_ dir: String, _ files: [(Int, DiffReviewFile)]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(dir.isEmpty ? "./" : dir)
                .font(.ui(.xs, .medium))
                .foregroundStyle(theme.mutedForeground.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.head)
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 3)
            ForEach(files, id: \.1.id) { i, f in
                row(f).staggeredAppear(index: i)
            }
        }
    }

    private func row(_ f: DiffReviewFile) -> some View {
        Button {
            withMotion(Motion.snappy) { model.selection = f.id }
        } label: {
            DiffReviewFileRow(file: f, isSelected: f.id == model.selection)
                .selectionPill(f.id == model.selection, in: namespace)
        }
        .buttonStyle(.pressable)
    }
}

/// DiffReviewFileRow is one file: status letter, name, a check once
/// reviewed and its rolling +/- counts.
struct DiffReviewFileRow: View {
    var file: DiffReviewFile
    var isSelected = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            DiffReviewStatusMark(status: file.status)
            Text(file.name)
                .font(.ui(.xs, isSelected ? .medium : .regular))
                .foregroundStyle(file.isReviewed && !isSelected ? theme.mutedForeground : theme.foreground)
                .strikethrough(file.status == .deleted, color: theme.mutedForeground)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            ZStack(alignment: .trailing) {
                if file.isReviewed {
                    StatusIcon(rejectedAll ? .error : .success, size: 12)
                        .transition(Motion.swap(reduceMotion: reduceMotion))
                } else {
                    DiffReviewStats(additions: file.additions, deletions: file.deletions)
                        .font(.code(.xs))
                        .transition(Motion.swap(reduceMotion: reduceMotion))
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .hoverHighlight(radius: Theme.radiusMD)
        .animation(Motion.snappy, value: file.isReviewed)
        .animation(Motion.tween, value: isSelected)
        .help(file.path)
    }

    private var rejectedAll: Bool { file.hunks.allSatisfy { $0.decision == .rejected } }
}

/// DiffReviewStatusMark is the tinted M/A/D/R letter square.
struct DiffReviewStatusMark: View {
    var status: DiffReviewFileStatus
    @Environment(\.theme) private var theme

    var body: some View {
        let c = theme.diffReviewColor(status)
        Text(status.rawValue)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(c)
            .frame(width: 16, height: 16)
            .background(RoundedRectangle(cornerRadius: Theme.radiusSM).fill(c.opacity(theme.isDark ? 0.16 : 0.12)))
            .help(status.title)
    }
}

// MARK: - File pane

/// DiffReviewFilePane shows the selected file's header and hunks; it
/// crossfades when the selection or layout changes.
struct DiffReviewFilePane: View {
    var model: DiffReviewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let file = model.selectedFile {
                DiffReviewFileHeader(file: file, layout: layoutBinding)
                Separator()
                hunks(file)
                    .id(file.id)
                    .transition(Motion.insertion(edge: .bottom, distance: 8, reduceMotion: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var layoutBinding: Binding<DiffReviewLayout> {
        Binding { model.layout } set: { v in withMotion(Motion.smooth) { model.layout = v } }
    }

    private func hunks(_ file: DiffReviewFile) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(file.hunks.enumerated()), id: \.1.id) { i, h in
                    DiffReviewHunkView(hunk: h, language: file.language, layout: model.layout) { d in
                        withMotion(Motion.snappy) { model.resolve(hunk: h.id, in: file.id, d) }
                    }
                    .staggeredAppear(index: i)
                }
            }
            .padding(10)
        }
    }
}

/// DiffReviewFileHeader shows the path (and the old path of a rename),
/// the file's counts and the Unified / Split switcher.
struct DiffReviewFileHeader: View {
    var file: DiffReviewFile
    @Binding var layout: DiffReviewLayout
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            DiffReviewStatusMark(status: file.status)
            VStack(alignment: .leading, spacing: 0) {
                pathText
                if let old = file.oldPath {
                    Text("from \(old)")
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 6)
            DiffReviewStats(additions: file.additions, deletions: file.deletions)
                .font(.code(.xs))
            PillTabs(selection: $layout, options: DiffReviewLayout.allCases) { $0.rawValue }
                .scaleEffect(0.92)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 44)
    }

    private var pathText: some View {
        let dir = file.directory.isEmpty ? "" : file.directory + "/"
        return (Text(dir).foregroundStyle(theme.mutedForeground) + Text(file.name).foregroundStyle(theme.foreground))
            .font(.ui(.xs, .medium))
            .lineLimit(1)
            .truncationMode(.head)
    }
}

// MARK: - Hunk

/// DiffReviewHunkView is one hunk with Accept / Reject. Deciding washes
/// the hunk green or red, then folds it to its header; Undo unfolds it.
struct DiffReviewHunkView: View {
    var hunk: DiffReviewHunk
    var language: CodeLanguage
    var layout: DiffReviewLayout
    var onDecide: (DiffReviewDecision) -> Void
    @State private var folded: Bool
    @State private var wash: DiffReviewDecision?
    @Environment(\.theme) private var theme

    init(hunk: DiffReviewHunk, language: CodeLanguage, layout: DiffReviewLayout = .unified,
         onDecide: @escaping (DiffReviewDecision) -> Void) {
        self.hunk = hunk
        self.language = language
        self.layout = layout
        self.onDecide = onDecide
        _folded = State(initialValue: hunk.decision != .pending)
    }

    var body: some View {
        VStack(spacing: 0) {
            DiffReviewHunkHeader(hunk: hunk, onDecide: onDecide)
            HeightCollapse(isOpen: !folded) { lines }
        }
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(fill))
        .overlay { washOverlay }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .hairline(radius: Theme.radius, color: border)
        .animation(Motion.tween, value: hunk.decision)
        .task(id: hunk.decision) { await settle(hunk.decision) }
    }

    @ViewBuilder private var lines: some View {
        VStack(spacing: 0) {
            Separator()
            if layout == .split {
                DiffReviewSplitLines(lines: hunk.lines, language: language)
                    .transition(.opacity)
            } else {
                DiffReviewUnifiedLines(lines: hunk.lines, language: language)
                    .transition(.opacity)
            }
        }
        .padding(.bottom, 4)
    }

    private var washOverlay: some View {
        Rectangle()
            .fill(washColor.opacity(wash == nil ? 0 : (theme.isDark ? 0.22 : 0.16)))
            .allowsHitTesting(false)
    }

    private var washColor: Color { wash == .rejected ? theme.destructive : theme.success }

    private var fill: Color {
        theme.isDark ? Color.white.opacity(0.03) : theme.background
    }

    private var border: Color {
        switch hunk.decision {
        case .pending: theme.input
        case .accepted: theme.success.opacity(0.35)
        case .rejected: theme.destructive.opacity(0.3)
        }
    }

    /// settle runs the decision animation: a 120 ms wash in, a beat, then
    /// fold and fade the wash out together.
    private func settle(_ d: DiffReviewDecision) async {
        if d == .pending {
            if folded { withMotion(Motion.smooth) { folded = false } }
            return
        }
        if folded { return }
        withAnimation(.easeOut(duration: Motion.quick)) { wash = d }
        try? await Task.sleep(for: .seconds(0.32))
        if Task.isCancelled { return }
        withMotion(Motion.smooth) { folded = true }
        withAnimation(.easeInOut(duration: Motion.slow)) { wash = nil }
    }
}

/// DiffReviewHunkHeader is the @@ line with Reject / Accept, which swap
/// for a verdict and Undo once decided.
struct DiffReviewHunkHeader: View {
    var hunk: DiffReviewHunk
    var onDecide: (DiffReviewDecision) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            if hunk.decision != .pending {
                StatusIcon(hunk.decision == .accepted ? .success : .error, size: 12)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
            headerText
            Spacer(minLength: 6)
            ZStack(alignment: .trailing) {
                if hunk.decision == .pending {
                    pendingActions.transition(Motion.swap(reduceMotion: reduceMotion))
                } else {
                    verdict.transition(Motion.swap(reduceMotion: reduceMotion))
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background(theme.muted.opacity(theme.isDark ? 0.35 : 0.6))
    }

    private var headerText: some View {
        HStack(spacing: 8) {
            Text(hunk.range)
                .font(.code(.xs))
                .foregroundStyle(theme.mutedForeground)
                .fixedSize()
            if !hunk.context.isEmpty {
                Text(hunk.context)
                    .font(.code(.xs))
                    .foregroundStyle(hunk.decision == .pending ? theme.foreground.opacity(0.8) : theme.mutedForeground)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .help(hunk.header)
    }

    private var pendingActions: some View {
        HStack(spacing: 4) {
            Button { onDecide(.rejected) } label: {
                Label("Reject", systemImage: "xmark").labelStyle(DiffReviewTightLabel())
            }
            .buttonStyle(.shadcn(.ghost, size: .xs))
            Button { onDecide(.accepted) } label: {
                Label("Accept", systemImage: "checkmark").labelStyle(DiffReviewTightLabel())
            }
            .buttonStyle(.shadcn(.outline, size: .xs))
        }
    }

    private var verdict: some View {
        HStack(spacing: 6) {
            Text(verdictText)
                .font(.ui(.xs, .medium))
                .foregroundStyle(hunk.decision == .accepted ? theme.success : theme.destructive)
                .lineLimit(1)
                .fixedSize()
            Button("Undo") { onDecide(.pending) }
                .buttonStyle(.shadcn(.ghost, size: .xs))
                .foregroundStyle(theme.mutedForeground)
        }
    }

    private var verdictText: String {
        if hunk.decision == .accepted { return "Accepted" }
        let n = hunk.additions + hunk.deletions
        return "Rejected · \(n) line\(n == 1 ? "" : "s")"
    }
}

// MARK: - Lines

/// DiffReviewUnifiedLines draws hunk lines with old and new gutters.
struct DiffReviewUnifiedLines: View {
    var lines: [DiffReviewLine]
    var language: CodeLanguage

    var body: some View {
        VStack(spacing: 0) {
            ForEach(lines.indices, id: \.self) { i in
                DiffReviewUnifiedRow(line: lines[i], language: language)
            }
        }
        .padding(.top, 4)
    }
}

/// DiffReviewUnifiedRow is one unified line: two gutters, sign, code.
struct DiffReviewUnifiedRow: View {
    var line: DiffReviewLine
    var language: CodeLanguage
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            DiffReviewGutter(number: line.old, kind: line.kind)
            DiffReviewGutter(number: line.new, kind: line.kind)
            DiffReviewCode(line: line, language: language)
        }
        .background(DiffReviewTint.row(line.kind, theme))
    }
}

/// DiffReviewSplitLines draws hunk lines side by side: removed lines on
/// the left paired with added lines on the right.
struct DiffReviewSplitLines: View {
    var lines: [DiffReviewLine]
    var language: CodeLanguage

    var body: some View {
        VStack(spacing: 0) {
            ForEach(pairs.indices, id: \.self) { i in
                HStack(spacing: 0) {
                    DiffReviewSplitCell(line: pairs[i].0, side: .old, language: language)
                    Separator(vertical: true)
                    DiffReviewSplitCell(line: pairs[i].1, side: .new, language: language)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
    }

    /// pairs aligns each run of removed lines with the added run after it.
    private var pairs: [(DiffReviewLine?, DiffReviewLine?)] {
        var out: [(DiffReviewLine?, DiffReviewLine?)] = []
        var i = 0
        while i < lines.count {
            if lines[i].kind == .context {
                out.append((lines[i], lines[i]))
                i += 1
                continue
            }
            var removed: [DiffReviewLine] = [], added: [DiffReviewLine] = []
            while i < lines.count, lines[i].kind == .removed { removed.append(lines[i]); i += 1 }
            while i < lines.count, lines[i].kind == .added { added.append(lines[i]); i += 1 }
            for j in 0..<max(removed.count, added.count) {
                out.append((j < removed.count ? removed[j] : nil, j < added.count ? added[j] : nil))
            }
        }
        return out
    }
}

/// DiffReviewSplitSide is the old or new column of a split diff.
enum DiffReviewSplitSide { case old, new }

/// DiffReviewSplitCell is one side of a split row; nil is a filler.
struct DiffReviewSplitCell: View {
    var line: DiffReviewLine?
    var side: DiffReviewSplitSide
    var language: CodeLanguage
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            if let line {
                DiffReviewGutter(number: side == .old ? line.old : line.new, kind: line.kind)
                DiffReviewCode(line: line, language: language)
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(line.map { DiffReviewTint.row($0.kind, theme) } ?? theme.muted.opacity(theme.isDark ? 0.25 : 0.5))
    }
}

/// DiffReviewGutter is a right-aligned line number cell.
struct DiffReviewGutter: View {
    var number: Int?
    var kind: DiffReviewLineKind
    @Environment(\.theme) private var theme

    var body: some View {
        Text(number.map(String.init) ?? "")
            .font(.code(.xs))
            .foregroundStyle(theme.mutedForeground.opacity(kind == .context ? 0.6 : 0.9))
            .frame(width: 30, alignment: .trailing)
            .padding(.trailing, 6)
            .frame(maxHeight: .infinity)
            .background(DiffReviewTint.gutter(kind, theme))
    }
}

/// DiffReviewCode is the sign and highlighted text of one line.
struct DiffReviewCode: View {
    var line: DiffReviewLine
    var language: CodeLanguage
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Text(sign)
                .foregroundStyle(signColor)
                .frame(width: 16)
            Text(highlighted)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .font(.code(.xs))
        .padding(.vertical, 1.5)
    }

    private var highlighted: AttributedString {
        if line.text.isEmpty { return AttributedString(" ") }
        return SyntaxHighlighter.attributed(SyntaxHighlighter.tokenize(line.text, language: language), theme: theme)
    }

    private var sign: String {
        switch line.kind {
        case .context: " "
        case .added: "+"
        case .removed: "−"
        }
    }

    private var signColor: Color {
        switch line.kind {
        case .context: theme.mutedForeground
        case .added: theme.success
        case .removed: theme.destructive
        }
    }
}

/// DiffReviewTint holds the row and gutter tints for added and removed lines.
enum DiffReviewTint {
    static func row(_ k: DiffReviewLineKind, _ t: Theme) -> Color {
        switch k {
        case .context: .clear
        case .added: t.success.opacity(t.isDark ? 0.10 : 0.08)
        case .removed: t.destructive.opacity(t.isDark ? 0.10 : 0.07)
        }
    }

    static func gutter(_ k: DiffReviewLineKind, _ t: Theme) -> Color {
        switch k {
        case .context: .clear
        case .added: t.success.opacity(t.isDark ? 0.12 : 0.10)
        case .removed: t.destructive.opacity(t.isDark ? 0.12 : 0.09)
        }
    }
}

// MARK: - Empty state

/// DiffReviewEmptyState is shown when the change set is empty.
struct DiffReviewEmptyState: View {
    var title = "No changes"
    var message = "The working tree matches HEAD. Edits the agent makes will appear here for review."
    @State private var shown = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            icon
            Text(title)
                .font(.ui(.base, .semibold))
                .foregroundStyle(theme.foreground)
            Text(message)
                .font(.ui(.sm))
                .foregroundStyle(theme.mutedForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { withAnimation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion)) { shown = true } }
    }

    private var icon: some View {
        Image(systemName: "checkmark.seal")
            .font(.system(size: 20, weight: .regular))
            .foregroundStyle(theme.mutedForeground)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted.opacity(theme.isDark ? 0.6 : 1)))
            .hairline(radius: Theme.radius)
            .scaleEffect(shown || reduceMotion ? 1 : 0.9)
            .padding(.bottom, 4)
    }
}

// MARK: - Previews

private enum DiffReviewSamples {
    static func poolGo(_ first: DiffReviewDecision = .pending, _ second: DiffReviewDecision = .pending) -> DiffReviewFile {
        DiffReviewFile("internal/pool/pool.go", hunks: [
            DiffReviewHunk(oldStart: 14, newStart: 14, context: "type Pool struct", patch: """
             // Pool reuses buffers across requests.
             type Pool struct {
                 mu   sync.Mutex
            -    free []*bytes.Buffer
            +    free  []*bytes.Buffer
            +    stats Stats
             }
            """, decision: first),
            DiffReviewHunk(oldStart: 31, newStart: 33, context: "func (p *Pool) Get()", patch: """
             func (p *Pool) Get() *bytes.Buffer {
                 p.mu.Lock()
                 defer p.mu.Unlock()
            -    if len(p.free) == 0 {
            +    if n := len(p.free); n == 0 {
            +        p.stats.Misses++
                     return new(bytes.Buffer)
                 }
            +    p.stats.Hits++
            """, decision: second),
        ])
    }

    static let poolTest = DiffReviewFile("internal/pool/pool_test.go", hunks: [
        DiffReviewHunk(oldStart: 40, newStart: 40, context: "func TestPoolReuse", patch: """
             b := p.Get()
             p.Put(b)
        -    if p.Get() != b {
        -        t.Fatal("buffer not reused")
        +    if got := p.Stats().Hits; got != 1 {
        +        t.Fatalf("Hits = %d, want 1", got)
             }
        """),
    ])

    static func stats(_ d: DiffReviewDecision = .accepted) -> DiffReviewFile {
        DiffReviewFile("internal/pool/stats.go", status: .added, hunks: [
            DiffReviewHunk(oldStart: 0, newStart: 1, patch: """
            +package pool
            +
            +// Stats counts pool hits and misses.
            +type Stats struct {
            +    Hits, Misses int64
            +}
            """, decision: d),
        ])
    }

    static func legacy(_ d: DiffReviewDecision = .accepted) -> DiffReviewFile {
        DiffReviewFile("internal/pool/legacy.go", status: .deleted, hunks: [
            DiffReviewHunk(oldStart: 1, newStart: 0, patch: """
            -package pool
            -
            -// Deprecated: use Pool.
            -var Default = &Pool{}
            """, decision: d),
        ])
    }

    static let bench = DiffReviewFile("cmd/poolbench/main.go", status: .renamed, oldPath: "cmd/bench/main.go", hunks: [
        DiffReviewHunk(oldStart: 18, newStart: 18, context: "func main()", patch: """
             flag.Parse()
        -    log.SetPrefix("bench: ")
        +    log.SetPrefix("poolbench: ")
             run(*n)
        """),
    ])

    static func base(first: DiffReviewDecision = .pending, second: DiffReviewDecision = .pending) -> [DiffReviewFile] {
        [poolGo(first, second), poolTest, stats(), legacy(), bench]
    }

    static func large() -> [DiffReviewFile] {
        let names: [(String, DiffReviewFileStatus)] = [
            ("api/handler.go", .modified), ("api/handler_test.go", .modified), ("api/middleware.go", .added),
            ("internal/cache/lru.go", .modified), ("internal/cache/lru_test.go", .modified),
            ("internal/cache/shard.go", .added), ("internal/pool/pool.go", .modified),
            ("internal/pool/legacy.go", .deleted), ("cmd/server/main.go", .modified),
            ("cmd/server/flags.go", .renamed), ("go.mod", .modified), ("README.md", .modified),
        ]
        return names.enumerated().map { i, n in
            let done = i < 4
            let hunks = (0..<(i % 3 == 0 ? 2 : 1)).map { h in
                DiffReviewHunk(oldStart: 10 + h * 30, newStart: 10 + h * 31 + i, context: "func handle\(i)()", patch: """
                 func handle\(i)(w http.ResponseWriter) {
                -    w.WriteHeader(200)
                +    w.WriteHeader(http.StatusOK)
                +    w.Header().Set("Cache-Control", "no-store")
                 }
                """, decision: done ? (i == 2 && h == 0 ? .rejected : .accepted) : .pending)
            }
            return DiffReviewFile(n.0, status: n.1, oldPath: n.1 == .renamed ? "cmd/server/options.go" : nil,
                                  language: .go, hunks: hunks)
        }
    }
}

/// DiffReviewScript is one scripted decision in a preview.
private struct DiffReviewScript {
    var at: Double
    var file: String
    var hunk: String
    var decision: DiffReviewDecision
}

/// DiffReviewScripted plays decisions on a model from appear time, so
/// frame captures land on known states.
private struct DiffReviewScripted: View {
    @State var model: DiffReviewModel
    var script: [DiffReviewScript]

    var body: some View {
        DiffReview(model: model)
            .task {
                var t = 0.0
                for s in script {
                    try? await Task.sleep(for: .seconds(s.at - t))
                    t = s.at
                    withMotion(Motion.snappy) { model.resolve(hunk: s.hunk, in: s.file, s.decision) }
                }
            }
    }
}

#Preview("Diff Review") {
    DiffReview(files: DiffReviewSamples.base())
        .previewSurface(height: 480)
}

#Preview("Diff Review · Hunk accepted") {
    DiffReviewScripted(
        model: DiffReviewModel(files: DiffReviewSamples.base(first: .accepted), autoAdvance: false),
        script: [DiffReviewScript(at: 0.4, file: "internal/pool/pool.go", hunk: "31+33", decision: .accepted)])
        .previewSurface(height: 480)
}

#Preview("Diff Review · Split view") {
    DiffReviewScripted(
        model: DiffReviewModel(files: DiffReviewSamples.base(), layout: .split, showsFileList: false,
                               autoAdvance: false),
        script: [DiffReviewScript(at: 0.4, file: "internal/pool/pool.go", hunk: "14+14", decision: .rejected)])
        .previewSurface(height: 440)
}

#Preview("Diff Review · Large change set") {
    let files = DiffReviewSamples.large()
    DiffReviewScripted(
        model: DiffReviewModel(files: files, selection: files[4].id),
        script: [
            DiffReviewScript(at: 0.25, file: files[6].id, hunk: files[6].hunks[0].id, decision: .rejected),
            DiffReviewScript(at: 0.4, file: files[4].id, hunk: files[4].hunks[0].id, decision: .accepted),
        ])
        .previewSurface(height: 520)
}

#Preview("Diff Review · Empty") {
    DiffReview(files: [])
        .previewSurface(height: 300)
}
