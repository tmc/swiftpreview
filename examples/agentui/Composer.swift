// Composer is the coding agent's message field, beyond PromptInput:
// @-mention autocomplete with fuzzy file matches that become inline
// chips, a slash-command menu, pasted and dropped file chips with upload
// progress, and a send button that morphs into Stop, with Queue beside
// it, while the agent runs.
//
// Keys: ↑↓ move the menu selection, ↵ or ⇥ accept it, esc closes the
// menu, ⌫ on an empty field removes the last chip, and ↵ sends (or
// queues, while the agent runs).
//
// ComposerModel holds the draft; the app shell can own one and pass it
// to ComposerView(model:), or use the plain-data initializer.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Data

/// ComposerFileRef is a repository file that can be mentioned.
struct ComposerFileRef: Identifiable, Hashable {
    let path: String
    var id: String { path }

    init(_ path: String) { self.path = path }

    var name: String { path.split(separator: "/").last.map(String.init) ?? path }

    var directory: String {
        guard let i = path.lastIndex(of: "/") else { return "" }
        return String(path[..<i])
    }

    var ext: String {
        guard let i = name.lastIndex(of: ".") else { return "" }
        return String(name[name.index(after: i)...]).lowercased()
    }
}

/// ComposerSlashCommand is one entry in the slash menu.
struct ComposerSlashCommand: Identifiable, Hashable {
    let name: String
    var summary: String
    var systemImage: String
    var keys: [String] = []
    var id: String { name }

    static let defaults = [
        ComposerSlashCommand(name: "review", summary: "Review the working tree diff",
                             systemImage: "eye", keys: ["⌘", "⇧", "R"]),
        ComposerSlashCommand(name: "test", summary: "Run tests for changed packages",
                             systemImage: "checkmark.seal", keys: ["⌘", "⇧", "T"]),
        ComposerSlashCommand(name: "commit", summary: "Stage and write a commit message",
                             systemImage: "arrow.triangle.branch", keys: ["⌘", "⇧", "C"]),
        ComposerSlashCommand(name: "compact", summary: "Summarize the thread to free context",
                             systemImage: "rectangle.compress.vertical", keys: ["⌘", "⇧", "K"]),
        ComposerSlashCommand(name: "plan", summary: "Draft a plan before editing any files",
                             systemImage: "list.bullet.rectangle", keys: ["⇧", "⇥"]),
    ]
}

/// ComposerToken is a committed piece of the draft: text, a file
/// mention or a slash command.
struct ComposerToken: Identifiable, Hashable {
    enum Kind: Hashable {
        case text(String)
        case mention(ComposerFileRef)
        case command(ComposerSlashCommand)
    }

    let id = UUID()
    var kind: Kind

    static func text(_ s: String) -> ComposerToken { ComposerToken(kind: .text(s)) }
    static func mention(_ path: String) -> ComposerToken { ComposerToken(kind: .mention(ComposerFileRef(path))) }
    static func command(_ c: ComposerSlashCommand) -> ComposerToken { ComposerToken(kind: .command(c)) }

    /// plain is the token as sent to the agent.
    var plain: String {
        switch kind {
        case .text(let s): s
        case .mention(let f): "@" + f.path
        case .command(let c): "/" + c.name + " "
        }
    }
}

/// ComposerUpload is a pasted image or dropped file on its way up.
struct ComposerUpload: Identifiable, Hashable {
    enum Kind: Hashable { case image, file }

    let id = UUID()
    var name: String
    var kind: Kind = .file
    var size: String = ""
    var progress: Double = 0
    var state: AttachmentState = .uploading

    var percent: Int { Int((progress * 100).rounded()) }
}

/// ComposerFileMatch is a fuzzy match: the file, its score, and the
/// indices of the matched characters in its path.
struct ComposerFileMatch: Identifiable, Hashable {
    let file: ComposerFileRef
    let score: Int
    let indices: Set<Int>
    var id: String { file.id }
}

/// ComposerMenu is the open popover, if any.
enum ComposerMenu: Equatable {
    case mention(query: String)
    case slash(query: String)
}

// MARK: - Fuzzy matching

/// ComposerFuzzy matches a query against paths as a subsequence,
/// preferring matches in the file name, at word starts and in runs.
enum ComposerFuzzy {
    static func match(_ query: String, _ file: ComposerFileRef) -> ComposerFileMatch? {
        let q = Array(query.lowercased())
        let path = Array(file.path.lowercased())
        if q.isEmpty { return ComposerFileMatch(file: file, score: 0, indices: []) }
        let base = path.count - file.name.count
        if let (s, idx) = scan(q, path, from: base) {
            return ComposerFileMatch(file: file, score: s + 20, indices: idx)
        }
        if let (s, idx) = scan(q, path, from: 0) {
            return ComposerFileMatch(file: file, score: s, indices: idx)
        }
        return nil
    }

    static func rank(_ query: String, _ files: [ComposerFileRef], limit: Int = 6) -> [ComposerFileMatch] {
        let ms = files.compactMap { match(query, $0) }
        return Array(ms.sorted { a, b in
            a.score != b.score ? a.score > b.score : a.file.path.count < b.file.path.count
        }.prefix(limit))
    }

    private static func scan(_ q: [Character], _ s: [Character], from start: Int) -> (Int, Set<Int>)? {
        var qi = 0, score = 0, prev = -2
        var idx = Set<Int>()
        for i in start..<s.count where qi < q.count && s[i] == q[qi] {
            var bonus = 1
            if i == prev + 1 { bonus += 5 }
            if i == 0 || "/._-".contains(s[i - 1]) { bonus += 8 }
            score += bonus
            idx.insert(i)
            prev = i
            qi += 1
        }
        guard qi == q.count else { return nil }
        return (score - s.count / 8, idx)
    }

    /// highlight styles s with the characters at indices (offset by
    /// offset into the full path) in hit, and the rest in base.
    static func highlight(_ s: String, indices: Set<Int>, offset: Int,
                          base: Color, hit: Color, size: TextSize) -> AttributedString {
        var out = AttributedString()
        for (i, ch) in s.enumerated() {
            var a = AttributedString(String(ch))
            let on = indices.contains(i + offset)
            a.foregroundColor = on ? hit : base
            a.font = .ui(size, on ? .semibold : .regular)
            out += a
        }
        return out
    }
}

// MARK: - Model

/// ComposerModel is the draft: committed tokens, the editable tail, the
/// uploads, the queue and the run state. Mutate it inside withMotion so
/// the view animates.
@Observable
final class ComposerModel {
    var tokens: [ComposerToken]
    private(set) var tail: String
    var files: [ComposerFileRef]
    var commands: [ComposerSlashCommand]
    var uploads: [ComposerUpload]
    var queued: [String]
    var running: Bool
    var mode: String
    var selection = 0
    var dismissed = false
    var dropTargeted = false

    init(tokens: [ComposerToken] = [], text: String = "", files: [String] = ComposerSamples.files,
         commands: [ComposerSlashCommand] = ComposerSlashCommand.defaults,
         uploads: [ComposerUpload] = [], queued: [String] = [], running: Bool = false,
         mode: String = "Act") {
        self.tokens = tokens
        self.tail = text
        self.files = files.map(ComposerFileRef.init)
        self.commands = commands
        self.uploads = uploads
        self.queued = queued
        self.running = running
        self.mode = mode
    }

    /// setTail replaces the editable text; a changed query resets the
    /// menu selection and reopens a dismissed menu.
    func setTail(_ s: String) {
        guard s != tail else { return }
        tail = s
        selection = 0
        dismissed = false
    }

    var mentionQuery: String? {
        let word = tail.split(separator: " ", omittingEmptySubsequences: false).last ?? ""
        guard word.hasPrefix("@") else { return nil }
        return String(word.dropFirst())
    }

    var menu: ComposerMenu? {
        if dismissed { return nil }
        if let q = mentionQuery { return .mention(query: q) }
        if tokens.isEmpty, tail.hasPrefix("/"), !tail.contains(" ") {
            return .slash(query: String(tail.dropFirst()))
        }
        return nil
    }

    var fileMatches: [ComposerFileMatch] {
        guard case .mention(let q) = menu else { return [] }
        return ComposerFuzzy.rank(q, files)
    }

    var commandMatches: [ComposerSlashCommand] {
        guard case .slash(let query) = menu else { return [] }
        let q = query.lowercased()
        return q.isEmpty ? commands : commands.filter { $0.name.hasPrefix(q) }
    }

    private var menuCount: Int {
        switch menu {
        case .mention: fileMatches.count
        case .slash: commandMatches.count
        case nil: 0
        }
    }

    func moveSelection(_ delta: Int) {
        let n = menuCount
        guard n > 0 else { return }
        selection = (selection + delta + n) % n
    }

    /// accept inserts the selected file or command.
    func accept() {
        switch menu {
        case .mention:
            let ms = fileMatches
            if ms.indices.contains(selection) { insertMention(ms[selection].file) }
        case .slash:
            let cs = commandMatches
            if cs.indices.contains(selection) { insertCommand(cs[selection]) }
        case nil:
            break
        }
    }

    func insertMention(_ f: ComposerFileRef) {
        var prefix = tail
        if let at = prefix.lastIndex(of: "@") { prefix = String(prefix[..<at]) }
        if !prefix.isEmpty { tokens.append(.text(prefix)) }
        tokens.append(ComposerToken(kind: .mention(f)))
        tail = " "
        selection = 0
    }

    func insertCommand(_ c: ComposerSlashCommand) {
        tokens.append(.command(c))
        tail = ""
        selection = 0
    }

    /// removeLast deletes the last token, for ⌫ on an empty tail.
    func removeLast() {
        guard !tokens.isEmpty else { return }
        tokens.removeLast()
    }

    var plainText: String { (tokens.map(\.plain).joined() + tail).trimmingCharacters(in: .whitespacesAndNewlines) }

    var canSend: Bool { !plainText.isEmpty && !uploads.contains { $0.state == .uploading || $0.state == .processing } }

    /// takeDraft returns the draft text and clears the field.
    func takeDraft() -> String {
        let s = plainText
        tokens = []
        tail = ""
        uploads = []
        selection = 0
        return s
    }

    func attach(_ name: String, kind: ComposerUpload.Kind = .file, size: String = "") {
        uploads.append(ComposerUpload(name: name, kind: kind, size: size))
    }

    func removeUpload(_ id: UUID) { uploads.removeAll { $0.id == id } }

    /// setProgress advances an upload; reaching 1 moves it to processing.
    func setProgress(_ id: UUID, _ p: Double) {
        guard let i = uploads.firstIndex(where: { $0.id == id }) else { return }
        uploads[i].progress = min(max(p, 0), 1)
        if uploads[i].progress >= 1 { uploads[i].state = .processing }
    }

    func setUploadState(_ id: UUID, _ s: AttachmentState) {
        guard let i = uploads.firstIndex(where: { $0.id == id }) else { return }
        uploads[i].state = s
    }
}

enum ComposerSamples {
    static let files = [
        "internal/pool/pool.go",
        "internal/pool/pool_test.go",
        "internal/pool/doc.go",
        "internal/pool/README.md",
        "cmd/poold/main.go",
        "docs/pooling.md",
        "internal/worker/worker.go",
        "internal/worker/worker_test.go",
        "go.mod",
        "Package.swift",
        "web/package.json",
        "assets/logo.png",
        "scripts/bench.sh",
    ]
}

// MARK: - Composer view

/// ComposerView is the agent composer. Use ComposerView(model:) to own
/// the draft, or the plain-data initializer for a self-contained field.
struct ComposerView: View {
    var placeholder: String
    var onSend: (String) -> Void
    var onQueue: (String) -> Void
    var onStop: () -> Void
    @State private var model: ComposerModel
    @State private var importing = false
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    init(model: ComposerModel,
         placeholder: String = "Describe a change. @ to mention files, / for commands",
         onSend: @escaping (String) -> Void = { _ in },
         onQueue: @escaping (String) -> Void = { _ in },
         onStop: @escaping () -> Void = {}) {
        _model = State(initialValue: model)
        self.placeholder = placeholder
        self.onSend = onSend
        self.onQueue = onQueue
        self.onStop = onStop
    }

    init(text: String = "", tokens: [ComposerToken] = [], files: [String] = ComposerSamples.files,
         uploads: [ComposerUpload] = [], queued: [String] = [], running: Bool = false,
         placeholder: String = "Describe a change. @ to mention files, / for commands",
         onSend: @escaping (String) -> Void = { _ in }) {
        self.init(model: ComposerModel(tokens: tokens, text: text, files: files, uploads: uploads,
                                       queued: queued, running: running),
                  placeholder: placeholder, onSend: onSend)
    }

    var body: some View {
        ComposerShell(focused: focused, dropTargeted: model.dropTargeted) {
            if !model.queued.isEmpty { queueStrip }
            if !model.uploads.isEmpty { uploadRow }
            editor
            footer
        }
        .overlay(alignment: .topLeading) { menuAnchor }
        .animation(Motion.smooth, value: model.queued)
        .animation(Motion.smooth, value: model.uploads.map(\.id))
        .onDrop(of: [.fileURL], isTargeted: dropBinding, perform: drop)
        .onPasteCommand(of: [.png, .tiff]) { _ in
            withMotion(Motion.smooth) { model.attach("Pasted image.png", kind: .image) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            withMotion(Motion.smooth) { for u in urls { model.attach(u.lastPathComponent) } }
        }
    }

    // MARK: Sections

    private var queueStrip: some View {
        ComposerQueueStrip(items: model.queued) { i in
            withMotion(Motion.smooth) { _ = model.queued.remove(at: i) }
        }
        .transition(Motion.insertion(edge: .bottom))
    }

    private var uploadRow: some View {
        ComposerUploadRow(uploads: model.uploads) { id in
            withMotion(Motion.smooth) { model.removeUpload(id) }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .transition(Motion.insertion(edge: .bottom))
    }

    private var editor: some View {
        ComposerTokenLayout {
            ForEach(model.tokens) { ComposerTokenView(token: $0) }
            ComposerTailField(text: tailBinding, focused: $focused, onKey: handleKey)
        }
        .overlay(alignment: .topLeading) { placeholderText }
        .animation(Motion.snappy, value: model.tokens.map(\.id))
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
    }

    // placeholderText is pinned to the start of the editor, so it
    // crossfades in place with a draft that is being sent.
    @ViewBuilder private var placeholderText: some View {
        if model.tokens.isEmpty && model.tail.isEmpty {
            Text(model.running ? "Queue a follow-up. ↵ to queue, esc to stop" : placeholder)
                .font(.ui(.base))
                .foregroundStyle(theme.mutedForeground)
                .frame(height: 22)
                .allowsHitTesting(false)
                .transition(.asymmetric(insertion: .opacity.animation(Motion.tween.delay(0.15)),
                                        removal: .opacity.animation(.easeOut(duration: Motion.quick / 2))))
                .id(model.running)
        }
    }

    private var footer: some View {
        ComposerFooter(model: model, attach: { importing = true },
                       mention: insertMention,
                       send: submit, queue: queue, stop: stop)
    }

    /// insertMention focuses the field, then appends "@" on the next
    /// runloop turn: gaining focus selects the field's text, so an "@"
    /// set in the same turn would be selected and replaced by typing.
    private func insertMention() {
        focused = true
        DispatchQueue.main.async { model.setTail(model.tail + "@") }
    }

    @ViewBuilder private var menuAnchor: some View {
        Color.clear.frame(height: 0).overlay(alignment: .bottomLeading) {
            ComposerMenuHost(model: model) { i in
                withMotion(Motion.snappy) { model.selection = i }
            } pick: { i in
                withMotion(Motion.smooth) { model.selection = i; model.accept() }
                focused = true
            }
            .padding(.bottom, 8)
            .padding(.leading, 8)
        }
    }

    // MARK: Actions

    private var tailBinding: Binding<String> {
        Binding(get: { model.tail }, set: { s in withMotion(Motion.snappy) { model.setTail(s) } })
    }

    private var dropBinding: Binding<Bool> {
        Binding(get: { model.dropTargeted }, set: { t in withMotion(Motion.hover) { model.dropTargeted = t } })
    }

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        if model.menu != nil {
            switch press.key {
            case .upArrow: withMotion(Motion.snappy) { model.moveSelection(-1) }
            case .downArrow: withMotion(Motion.snappy) { model.moveSelection(1) }
            case .return, .tab: withMotion(Motion.smooth) { model.accept() }
            case .escape: withMotion(Motion.snappy) { model.dismissed = true }
            default: return .ignored
            }
            return .handled
        }
        switch press.key {
        case .delete where model.tail.isEmpty && !model.tokens.isEmpty:
            withMotion(Motion.snappy) { model.removeLast() }
        case .return where !press.modifiers.contains(.shift):
            model.running ? queue() : submit()
        case .escape where model.running:
            stop()
        default:
            return .ignored
        }
        return .handled
    }

    private func submit() {
        guard model.canSend, !model.running else { return }
        withMotion(Motion.smooth) {
            onSend(model.takeDraft())
            model.running = true
        }
    }

    private func queue() {
        guard model.canSend else { return }
        withMotion(Motion.smooth) {
            let s = model.takeDraft()
            model.queued.append(s)
            onQueue(s)
        }
    }

    private func stop() {
        withMotion(Motion.smooth) { model.running = false }
        onStop()
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let name = url?.lastPathComponent else { return }
                DispatchQueue.main.async {
                    withMotion(Motion.smooth) { model.attach(name) }
                }
            }
        }
        return !providers.isEmpty
    }
}

// MARK: - Shell

/// ComposerShell is the 12pt rounded container. Its border tweens to the
/// ring color with an animated focus ring, and a dashed drop target
/// fades in while files hover over it.
struct ComposerShell<Content: View>: View {
    var focused: Bool
    var dropTargeted: Bool
    let content: Content
    @Environment(\.theme) private var theme

    init(focused: Bool, dropTargeted: Bool = false, @ViewBuilder content: () -> Content) {
        self.focused = focused
        self.dropTargeted = dropTargeted
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radiusXL)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(shape)
            .background {
                shape.fill(theme.isDark ? theme.card : theme.background)
                    .strokeBorder(focused ? theme.ring : theme.input, lineWidth: 1)
                    .shadow(color: .black.opacity(theme.isDark ? 0.3 : 0.06), radius: 8, y: 2)
            }
            .overlay { dropOverlay(shape) }
            .focusRing(focused, radius: Theme.radiusXL)
            .animation(Motion.hover, value: focused)
            .animation(Motion.hover, value: dropTargeted)
    }

    private func dropOverlay(_ shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(theme.background.opacity(0.85))
            shape.strokeBorder(theme.ring, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            Label("Drop files to attach", systemImage: "arrow.down.doc")
                .font(.ui(.sm, .medium))
                .foregroundStyle(theme.foreground)
                .scaleEffect(dropTargeted ? 1 : 0.96)
        }
        .opacity(dropTargeted ? 1 : 0)
        .allowsHitTesting(false)
    }
}

// MARK: - Tokens

/// ComposerTokenLayout flows tokens like text on 22pt lines and gives the
/// last subview, the text field, the rest of its line (or a new line
/// when less than minTail is left).
struct ComposerTokenLayout: Layout {
    var lineHeight: CGFloat = 22
    var lineSpacing: CGFloat = 4
    var minTail: CGFloat = 140

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 480
        let frames = arrange(width: width, subviews: subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, f) in arrange(width: bounds.width, subviews: subviews).enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.midY),
                              anchor: .leading, proposal: ProposedViewSize(f.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0
        for i in subviews.indices {
            let last = i == subviews.count - 1
            var w = last ? width - x : subviews[i].sizeThatFits(.unspecified).width
            if x > 0 && (last ? w < minTail : x + w > width) {
                x = 0
                y += lineHeight + lineSpacing
                if last { w = width }
            }
            frames.append(CGRect(x: x, y: y, width: min(w, width), height: lineHeight))
            x += w
        }
        return frames
    }
}

/// ComposerTokenView draws one committed token: text words that wrap,
/// a mention chip, or a command chip.
struct ComposerTokenView: View {
    var token: ComposerToken
    @Environment(\.theme) private var theme

    var body: some View {
        switch token.kind {
        case .text(let s):
            ForEach(Array(ComposerTokenView.words(s).enumerated()), id: \.offset) { _, w in
                Text(w).font(.ui(.base)).foregroundStyle(theme.foreground).fixedSize()
                    .modifier(ComposerChipTransition())
            }
        case .mention(let f):
            ComposerMentionChip(file: f).padding(.trailing, 2).modifier(ComposerChipTransition())
        case .command(let c):
            ComposerCommandChip(command: c).padding(.trailing, 4).modifier(ComposerChipTransition())
        }
    }

    /// words splits s after each space so text wraps between words.
    static func words(_ s: String) -> [String] {
        var out: [String] = [], cur = ""
        for ch in s {
            cur.append(ch)
            if ch == " " { out.append(cur); cur = "" }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

/// ComposerChipTransition pops a token in with a scale and fade, and
/// lifts it out upward, toward the conversation, when the draft is sent.
struct ComposerChipTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.85)),
            removal: .opacity.combined(with: .offset(y: -8))))
    }
}

/// ComposerMentionChip is an inline file mention: icon and file name,
/// with the full path as its tooltip.
struct ComposerMentionChip: View {
    var file: ComposerFileRef
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ComposerFileIcon(file: file, size: 14)
            Text(file.name).font(.ui(.sm, .medium))
        }
        .foregroundStyle(theme.foreground)
        .padding(.leading, 3)
        .padding(.trailing, 6)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: Theme.radiusSM).fill(theme.accent))
        .hairline(radius: Theme.radiusSM, color: theme.border)
        .fixedSize()
        .help(file.path)
    }
}

/// ComposerCommandChip is an inserted slash command.
struct ComposerCommandChip: View {
    var command: ComposerSlashCommand
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: command.systemImage).font(.system(size: 10, weight: .semibold))
            Text("/" + command.name).font(.code(.sm, .medium))
        }
        .foregroundStyle(theme.primaryForeground)
        .padding(.horizontal, 6)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: Theme.radiusSM).fill(theme.primary))
        .fixedSize()
    }
}

/// ComposerTailField is the editable end of the draft.
struct ComposerTailField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var onKey: (KeyPress) -> KeyPress.Result
    @Environment(\.theme) private var theme

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(.ui(.base))
            .foregroundStyle(theme.foreground)
            .focused(focused)
            .onKeyPress(keys: [.upArrow, .downArrow, .return, .tab, .escape, .delete], phases: .down, action: onKey)
    }
}

/// ComposerFileIcon is a small tinted tile with a glyph for the file type.
struct ComposerFileIcon: View {
    var file: ComposerFileRef
    var size: CGFloat = 16
    @Environment(\.theme) private var theme

    var body: some View {
        let (symbol, tint) = style
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.25).fill(tint.opacity(0.14)))
    }

    private var style: (String, Color) {
        switch file.ext {
        case "go": ("chevron.left.forwardslash.chevron.right", Color(hex: 0x00ADD8))
        case "swift": ("swift", Color(hex: 0xF05138))
        case "md": ("text.alignleft", Color(hex: 0x60A5FA))
        case "json": ("curlybraces", Color(hex: theme.isDark ? 0xFBBF24 : 0xCA8A04))
        case "mod", "sum": ("shippingbox", Color(hex: 0x00ADD8))
        case "png", "jpg", "jpeg", "gif": ("photo", Color(hex: 0xA78BFA))
        case "sh": ("terminal", theme.success)
        default: ("doc", theme.mutedForeground)
        }
    }
}

// MARK: - Menus

/// ComposerMenuHost shows the mention or slash popover for the model's
/// open menu, sliding between them.
struct ComposerMenuHost: View {
    var model: ComposerModel
    var hover: (Int) -> Void
    var pick: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            switch model.menu {
            case .mention(let q):
                ComposerMentionMenu(query: q, matches: model.fileMatches, selection: model.selection,
                                    hover: hover, pick: pick)
                    .transition(ComposerMenuHost.transition(reduceMotion))
            case .slash:
                ComposerSlashMenu(commands: model.commandMatches, selection: model.selection,
                                  hover: hover, pick: pick)
                    .transition(ComposerMenuHost.transition(reduceMotion))
            case nil:
                EmptyView()
            }
        }
        .animation(Motion.gentle, value: model.menu)
    }

    /// transition rises 4pt and scales from 97% at the bottom-leading
    /// corner, toward the caret; it fades out.
    static func transition(_ reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 4)).combined(with: .scale(scale: 0.97, anchor: .bottomLeading)),
            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .bottomLeading)))
    }
}

/// ComposerMenuPanel is the popover chrome: a header, the rows and a
/// footer of key hints.
struct ComposerMenuPanel<Rows: View>: View {
    var title: String
    var count: Int
    var width: CGFloat
    let rows: Rows
    @Environment(\.theme) private var theme

    init(title: String, count: Int, width: CGFloat, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.count = count
        self.width = width
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 0) { rows }
                .padding(4)
                .animation(Motion.smooth, value: count)
            Separator()
            ComposerKeyHints()
        }
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL - 2).fill(theme.popover))
        .hairline(radius: Theme.radiusXL - 2, color: theme.foreground.opacity(0.1))
        .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.12), radius: 12, y: 4)
    }

    private var header: some View {
        HStack {
            Text(title)
            Spacer()
            Text(count == 1 ? "1 match" : "\(count) matches").numericRoll(count)
        }
        .font(.ui(.xs, .medium))
        .foregroundStyle(theme.mutedForeground)
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 3)
    }
}

/// ComposerKeyHints is the menu footer: navigate, select, close.
struct ComposerKeyHints: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            hint(["↑", "↓"], "Navigate")
            hint(["↵"], "Select")
            hint(["esc"], "Close")
        }
        .font(.ui(.xs))
        .foregroundStyle(theme.mutedForeground)
        .padding(.horizontal, 12)
        .frame(height: 32)
    }

    private func hint(_ keys: [String], _ label: String) -> some View {
        HStack(spacing: 5) {
            KbdGroup { ForEach(keys, id: \.self) { Kbd($0) } }
            Text(label)
        }
    }
}

/// ComposerSelectionHighlight is the row highlight that slides between
/// rows sharing a namespace.
struct ComposerSelectionHighlight: ViewModifier {
    var selected: Bool
    var namespace: Namespace.ID
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.background {
            if selected {
                RoundedRectangle(cornerRadius: Theme.radiusMD)
                    .fill(theme.accent)
                    .matchedGeometryEffect(id: "composer-selection", in: namespace)
            }
        }
    }
}

/// ComposerMentionMenu lists fuzzy file matches with the matched
/// characters highlighted.
struct ComposerMentionMenu: View {
    var query: String
    var matches: [ComposerFileMatch]
    var selection: Int
    var hover: (Int) -> Void
    var pick: (Int) -> Void
    @Namespace private var ns

    var body: some View {
        ComposerMenuPanel(title: query.isEmpty ? "Files" : "Files matching “\(query)”",
                          count: matches.count, width: 380) {
            if matches.isEmpty {
                ComposerEmptyRow(text: "No files match")
            }
            ForEach(Array(matches.enumerated()), id: \.element.id) { i, m in
                ComposerFileRow(match: m)
                    .modifier(ComposerSelectionHighlight(selected: i == selection, namespace: ns))
                    .modifier(ComposerMenuRowBehavior(index: i, hover: hover, pick: pick))
            }
        }
        .animation(Motion.snappy, value: selection)
    }
}

/// ComposerSlashMenu lists slash commands with descriptions and keys.
struct ComposerSlashMenu: View {
    var commands: [ComposerSlashCommand]
    var selection: Int
    var hover: (Int) -> Void
    var pick: (Int) -> Void
    @Namespace private var ns

    var body: some View {
        ComposerMenuPanel(title: "Commands", count: commands.count, width: 480) {
            if commands.isEmpty {
                ComposerEmptyRow(text: "No matching command")
            }
            ForEach(Array(commands.enumerated()), id: \.element.id) { i, c in
                ComposerCommandRow(command: c, selected: i == selection)
                    .modifier(ComposerSelectionHighlight(selected: i == selection, namespace: ns))
                    .modifier(ComposerMenuRowBehavior(index: i, hover: hover, pick: pick))
            }
        }
        .animation(Motion.snappy, value: selection)
    }
}

/// ComposerMenuRowBehavior makes a row a pressable button that selects
/// on hover, and staggers it in.
struct ComposerMenuRowBehavior: ViewModifier {
    var index: Int
    var hover: (Int) -> Void
    var pick: (Int) -> Void

    func body(content: Content) -> some View {
        Button { pick(index) } label: { content }
            .buttonStyle(PressableButtonStyle(scale: 0.99))
            .onHover { if $0 { hover(index) } }
            .staggeredAppear(index: index)
            .transition(.opacity)
    }
}

struct ComposerEmptyRow: View {
    var text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(.ui(.sm))
            .foregroundStyle(theme.mutedForeground)
            .frame(maxWidth: .infinity, minHeight: 44)
    }
}

/// ComposerFileRow is a file match: icon, highlighted name and directory.
struct ComposerFileRow: View {
    var match: ComposerFileMatch
    @Environment(\.theme) private var theme

    var body: some View {
        let f = match.file
        let nameOffset = f.path.count - f.name.count
        HStack(spacing: 8) {
            ComposerFileIcon(file: f, size: 18)
            Text(ComposerFuzzy.highlight(f.name, indices: match.indices, offset: nameOffset,
                                         base: theme.foreground.opacity(0.6), hit: theme.foreground, size: .sm))
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 12)
            Text(ComposerFuzzy.highlight(f.directory, indices: match.indices, offset: 0,
                                         base: theme.mutedForeground, hit: theme.foreground, size: .xs))
                .lineLimit(1)
                .truncationMode(.head)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
    }
}

/// ComposerCommandRow is a slash command: icon, name, description, keys.
struct ComposerCommandRow: View {
    var command: ComposerSlashCommand
    var selected: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: command.systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? theme.foreground : theme.mutedForeground)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(theme.muted))
                .hairline(radius: Theme.radiusMD, color: theme.border)
            Text("/" + command.name).font(.code(.sm, .medium)).foregroundStyle(theme.foreground)
            Text(command.summary)
                .font(.ui(.sm))
                .foregroundStyle(theme.mutedForeground)
                .lineLimit(1)
            Spacer(minLength: 8)
            KbdGroup { ForEach(command.keys.indices, id: \.self) { Kbd(command.keys[$0]) } }
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .animation(Motion.tween, value: selected)
    }
}

// MARK: - Uploads

/// ComposerUploadRow lays out upload chips.
struct ComposerUploadRow: View {
    var uploads: [ComposerUpload]
    var remove: (UUID) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(Array(uploads.enumerated()), id: \.element.id) { i, u in
                ComposerUploadChip(upload: u) { remove(u.id) }
                    .staggeredAppear(index: i)
                    .modifier(ComposerChipTransition())
            }
        }
    }
}

/// ComposerUploadChip is a pasted image or dropped file: a thumbnail with
/// a progress ring while uploading, a spinner while processing, and a
/// single bounce when it lands.
struct ComposerUploadChip: View {
    var upload: ComposerUpload
    var remove: () -> Void
    @Environment(\.theme) private var theme

    private var failed: Bool { upload.state == .error }

    var body: some View {
        HStack(spacing: 8) {
            ComposerUploadThumb(upload: upload)
            VStack(alignment: .leading, spacing: 1) {
                Text(upload.name)
                    .font(.ui(.xs, .medium))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ComposerUploadDetail(upload: upload)
            }
            .frame(maxWidth: 120, alignment: .leading)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.shadcn(.ghost, size: .iconXs))
                .foregroundStyle(theme.mutedForeground)
                .help("Remove")
        }
        .padding(4)
        .padding(.trailing, 2)
        .background(RoundedRectangle(cornerRadius: Theme.radius + 2).fill(theme.isDark ? theme.muted.opacity(0.5) : theme.background))
        .hairline(radius: Theme.radius + 2, color: failed ? theme.destructive.opacity(0.4) : theme.border)
        .fixedSize()
        .animation(Motion.tween, value: upload.state)
    }
}

/// ComposerUploadDetail is the chip's second line: a rolling percentage,
/// a shimmering "Processing", the size, or an error.
struct ComposerUploadDetail: View {
    var upload: ComposerUpload
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .leading) {
            switch upload.state {
            case .uploading, .idle:
                Text("Uploading \(upload.percent)%").numericRoll(upload.percent)
            case .processing:
                Text("Processing").shimmer(true).transition(.opacity)
            case .done:
                Text(upload.size.isEmpty ? "Attached" : upload.size).transition(.opacity)
            case .error:
                Text("Upload failed").foregroundStyle(theme.destructive).transition(.opacity)
            }
        }
        .font(.ui(.xs))
        .foregroundStyle(theme.mutedForeground)
        .lineLimit(1)
        .animation(Motion.tween, value: upload.state)
    }
}

/// ComposerUploadThumb is the 32pt thumbnail: a faux screenshot for
/// images, a file icon otherwise, under a progress ring or spinner.
struct ComposerUploadThumb: View {
    var upload: ComposerUpload
    @State private var landed = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var busy: Bool { upload.state == .uploading || upload.state == .processing || upload.state == .idle }

    var body: some View {
        ZStack {
            base
            Color.black.opacity(busy ? 0.45 : 0)
            if upload.state == .uploading || upload.state == .idle {
                ComposerProgressRing(progress: upload.progress)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            } else if upload.state == .processing {
                Spinner(size: 14).foregroundStyle(.white)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            } else if upload.state == .error {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.destructive)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .frame(width: 32, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
        .keyframeAnimator(initialValue: 1.0, trigger: landed) { v, s in v.scaleEffect(s) } keyframes: { _ in
            SpringKeyframe(1.12, duration: 0.15)
            SpringKeyframe(1.0, duration: 0.3, spring: .bouncy)
        }
        .animation(Motion.tween, value: upload.state)
        .onChange(of: upload.state) { old, new in
            if old == .processing && new == .done && !reduceMotion { landed += 1 }
        }
    }

    @ViewBuilder private var base: some View {
        if upload.kind == .image {
            ComposerScreenshotThumb()
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.radiusMD).fill(theme.muted)
                ComposerFileIcon(file: ComposerFileRef(upload.name), size: 20)
            }
        }
    }
}

/// ComposerProgressRing is a determinate ring that tweens its trim.
struct ComposerProgressRing: View {
    var progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.3), lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(0.02, progress))
                .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
        .animation(Motion.smooth, value: progress)
    }
}

/// ComposerScreenshotThumb is a faux screenshot: a gradient window with
/// a few text bars.
struct ComposerScreenshotThumb: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(hex: 0x6366F1), Color(hex: 0x0EA5E9)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(.white.opacity(0.9)).frame(width: 16, height: 3)
                Capsule().fill(.white.opacity(0.6)).frame(width: 22, height: 3)
                Capsule().fill(.white.opacity(0.6)).frame(width: 12, height: 3)
            }
            .padding(6)
        }
    }
}

// MARK: - Queue

/// ComposerQueueStrip lists messages queued while the agent runs.
struct ComposerQueueStrip: View {
    var items: [String]
    var remove: (Int) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                row(i, s).appearTransition(from: .bottom)
            }
            Separator()
        }
        .background(theme.muted.opacity(theme.isDark ? 0.35 : 0.6))
    }

    private func row(_ i: Int, _ s: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.mutedForeground)
            Text(s).font(.ui(.sm)).foregroundStyle(theme.foreground).lineLimit(1)
            Spacer(minLength: 8)
            Text("Queued").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            Button { remove(i) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                .buttonStyle(.shadcn(.ghost, size: .iconXs))
                .foregroundStyle(theme.mutedForeground)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 34)
    }
}

// MARK: - Footer and actions

/// ComposerFooter is the bottom bar: attach, mention, mode, run status
/// and the action group.
struct ComposerFooter: View {
    var model: ComposerModel
    var attach: () -> Void
    var mention: () -> Void
    var send: () -> Void
    var queue: () -> Void
    var stop: () -> Void

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 4) {
            ComposerIconButton(systemImage: "plus", help: "Attach files", action: attach)
            ComposerIconButton(systemImage: "at", help: "Mention a file", action: mention)
            PillTabs(selection: $model.mode, options: ["Ask", "Plan", "Act"])
                .padding(.leading, 4)
            Spacer(minLength: 8)
            ComposerRunStatus(running: model.running)
            ComposerActionGroup(running: model.running, canSend: model.canSend,
                                queued: model.queued.count, send: send, queue: queue, stop: stop)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .padding(.top, 2)
    }
}

struct ComposerIconButton: View {
    var systemImage: String
    var help: String
    var action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage).font(.system(size: 13, weight: .medium))
        }
        .buttonStyle(.shadcn(.ghost, size: .iconSm))
        .foregroundStyle(theme.mutedForeground)
        .help(help)
    }
}

/// ComposerRunStatus is the "Working" spinner that slides in while the
/// agent runs.
struct ComposerRunStatus: View {
    var running: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if running {
                HStack(spacing: 6) {
                    Spinner(size: 12)
                    Text("Working").shimmer(true)
                }
                .font(.ui(.xs, .medium))
                .foregroundStyle(theme.mutedForeground)
                .padding(.trailing, 6)
                .transition(Motion.insertion(edge: .trailing, reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.smooth, value: running)
    }
}

/// ComposerActionGroup is Send while idle. While the agent runs, Send
/// morphs into a Stop pill and a Queue button slides in beside it.
struct ComposerActionGroup: View {
    var running: Bool
    var canSend: Bool
    var queued: Int
    var send: () -> Void
    var queue: () -> Void
    var stop: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            if running {
                ComposerQueueButton(queued: queued, enabled: canSend, action: queue)
                    .transition(Motion.insertion(edge: .trailing, distance: 10, reduceMotion: reduceMotion))
            }
            ComposerPrimaryButton(running: running, enabled: running || canSend,
                                  action: running ? stop : send)
        }
        .animation(Motion.smooth, value: running)
    }
}

struct ComposerQueueButton: View {
    var queued: Int
    var enabled: Bool
    var action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 11, weight: .medium))
                Text("Queue")
                if queued > 0 {
                    Text("\(queued)")
                        .font(.ui(.xs, .semibold))
                        .numericRoll(queued)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(theme.muted))
                        .transition(Motion.swap(reduceMotion: reduceMotion))
                }
            }
            .fixedSize()
            .animation(Motion.snappy, value: queued)
        }
        .buttonStyle(.shadcn(.outline, size: .sm))
        .disabled(!enabled)
        .help("Queue this message (↵)")
    }
}

/// ComposerPrimaryButton is a 28pt circle with an arrow that widens into
/// a "Stop" pill, swapping its symbol, while the agent runs.
struct ComposerPrimaryButton: View {
    var running: Bool
    var enabled: Bool
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: running ? "stop.fill" : "arrow.up")
                    .font(.system(size: running ? 9 : 13, weight: .bold))
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                if running {
                    Text("Stop").font(.ui(.sm, .medium))
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8, anchor: .leading)))
                }
            }
            .padding(.horizontal, running ? 11 : 0)
        }
        .buttonStyle(ComposerPrimaryButtonStyle(enabled: enabled))
        .disabled(!enabled)
        .help(running ? "Stop (esc)" : "Send (↵)")
        .animation(Motion.smooth, value: running)
    }
}

struct ComposerPrimaryButtonStyle: ButtonStyle {
    var enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        ComposerPrimaryButtonBody(label: configuration.label, pressed: configuration.isPressed, enabled: enabled)
    }
}

private struct ComposerPrimaryButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let enabled: Bool
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        label
            .frame(minWidth: 28, minHeight: 28)
            .foregroundStyle(enabled ? theme.primaryForeground : theme.mutedForeground)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
            .fixedSize()
            .pressScale(pressed && enabled)
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .animation(Motion.tween, value: enabled)
    }

    private var fill: Color {
        enabled ? theme.primary.opacity(hovering ? 0.85 : 1) : theme.muted
    }
}

// MARK: - Previews

/// ComposerStage pins a composer to the bottom of the preview, the way
/// it sits under a conversation.
private struct ComposerStage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ComposerMentionsDemo: View {
    @State private var model = ComposerModel(tokens: [
        .text("Fix the data race in "), .mention("internal/pool/pool.go"),
        .text(" and cover it in "),
    ], text: "@pool")

    var body: some View {
        ComposerStage { ComposerView(model: model) }
            .task {
                try? await Task.sleep(for: .seconds(0.5))
                withMotion(Motion.snappy) { model.setTail("@poolgo") }
                try? await Task.sleep(for: .seconds(0.4))
                withMotion(Motion.snappy) { model.moveSelection(1) }
            }
    }
}

private struct ComposerSlashDemo: View {
    @State private var model = ComposerModel(text: "/")

    var body: some View {
        ComposerStage { ComposerView(model: model) }
            .task {
                for _ in 0..<2 {
                    try? await Task.sleep(for: .seconds(0.4))
                    withMotion(Motion.snappy) { model.moveSelection(1) }
                }
            }
    }
}

private struct ComposerAttachmentsDemo: View {
    @State private var model = ComposerModel(tokens: [
        .text("Why does "), .mention("internal/pool/pool.go"),
        .text(" stall under load? The screenshot shows the trace."),
    ], uploads: [
        ComposerUpload(name: "Pasted image.png", kind: .image, size: "412 KB", progress: 0.35),
        ComposerUpload(name: "trace.json", size: "2.1 MB", progress: 0.05),
        ComposerUpload(name: "bench.txt", size: "8 KB", progress: 1, state: .done),
    ])

    var body: some View {
        ComposerStage { ComposerView(model: model) }
            .task { await run() }
    }

    private func run() async {
        let image = model.uploads[0].id, trace = model.uploads[1].id
        for step in 1...10 {
            try? await Task.sleep(for: .seconds(0.08))
            withMotion(Motion.smooth) {
                if step <= 7 { model.setProgress(image, 0.35 + Double(step) * 0.1) }
                model.setProgress(trace, 0.05 + Double(step) * 0.06)
            }
        }
        withMotion(Motion.tween) { model.setUploadState(image, .done) }
    }
}

private struct ComposerRunningDemo: View {
    @State private var model = ComposerModel(tokens: [
        .text("Add a regression test for the race in "), .mention("internal/pool/pool.go"),
    ])

    var body: some View {
        ComposerStage { ComposerView(model: model) }
            .task { await run() }
    }

    private func run() async {
        try? await Task.sleep(for: .seconds(0.3))
        withMotion(Motion.smooth) {
            _ = model.takeDraft()
            model.running = true
        }
        try? await Task.sleep(for: .seconds(0.3))
        withMotion(Motion.snappy) { model.setTail("Then run the whole suite with -race") }
        try? await Task.sleep(for: .seconds(0.3))
        withMotion(Motion.smooth) { model.queued.append(model.takeDraft()) }
        try? await Task.sleep(for: .seconds(0.3))
        withMotion(Motion.snappy) { model.setTail("and bump the pool size to 64") }
    }
}

#Preview("Composer") {
    ComposerStage { ComposerView() }
        .previewSurface(height: 240)
}

#Preview("Composer · Mentions") {
    ComposerMentionsDemo()
        .previewSurface(height: 440)
}

#Preview("Composer · Slash Commands") {
    ComposerSlashDemo()
        .previewSurface(height: 420)
}

#Preview("Composer · Attachments") {
    ComposerAttachmentsDemo()
        .previewSurface(height: 300)
}

#Preview("Composer · Running") {
    ComposerRunningDemo()
        .previewSurface(height: 300)
}
