// Chat is the thread of a conversation with a coding agent: each turn is
// the person's bubble and the agent's reply, which streams its reasoning,
// a command and then markdown under it. The field below sends the next
// scripted message.
//
//	swiftpreview render -dep Primitives.swift Chat.swift

import AppKit
import SwiftUI

// MARK: - Script

/// ChatScriptTurn is one scripted exchange: the person's message and the
/// agent's reasoning, command, command output and reply.
struct ChatScriptTurn {
    var user: String
    var reasoning: String?
    var command: String?
    var output = ""
    var failed = false
    var reply: String
}

/// ChatTiming is how long each phase of a streamed reply takes.
enum ChatTiming {
    static let thinking: Double = 2.6
    static let command: Double = 1.6
    static let charsPerSecond: Double = 160

    static func total(_ t: ChatScriptTurn) -> Double {
        (t.reasoning == nil ? 0 : thinking) + (t.command == nil ? 0 : command) + Double(t.reply.count) / charsPerSecond
    }
}

/// ChatProgress is where a streaming reply is at a moment.
struct ChatProgress {
    var thinking: Bool
    var commandRunning: Bool
    var shownChars: Int
    var showReasoning: Bool
    var showCommand: Bool

    static let done = ChatProgress(thinking: false, commandRunning: false, shownChars: .max,
                                   showReasoning: true, showCommand: true)

    /// at returns the progress of turn t, elapsed seconds after it started.
    static func at(_ elapsed: Double, of t: ChatScriptTurn) -> ChatProgress {
        let think = t.reasoning == nil ? 0 : ChatTiming.thinking
        let cmdEnd = think + (t.command == nil ? 0 : ChatTiming.command)
        let chars = elapsed < cmdEnd ? 0 : Int((elapsed - cmdEnd) * ChatTiming.charsPerSecond)
        return ChatProgress(thinking: elapsed < think,
                            commandRunning: elapsed >= think && elapsed < cmdEnd,
                            shownChars: chars,
                            showReasoning: true,
                            showCommand: elapsed >= think)
    }
}

let chatScript: [ChatScriptTurn] = [
    ChatScriptTurn(
        user: "Add a -timeout flag to cmd/fetch.",
        reasoning: "I need to see how cmd/fetch parses its flags and builds the request before I add a timeout. If it already passes a context, the flag only has to wrap it in context.WithTimeout.",
        command: #"rg -n "flag\.|http\.Get" cmd/fetch"#,
        output: "cmd/fetch/main.go:21:\turl := flag.String(\"url\", \"\", \"URL to fetch\")\ncmd/fetch/main.go:34:\tresp, err := http.Get(*url)",
        reply: """
        `cmd/fetch` called `http.Get` with no deadline, so a stalled server hung it forever.

        **Changes**

        - Added a `-timeout` flag of type `time.Duration` in `cmd/fetch/main.go`.
        - Built the request with `http.NewRequestWithContext` under a timeout.

        ```go
        ctx, cancel := context.WithTimeout(context.Background(), *timeout)
        defer cancel()
        ```
        """),
    ChatScriptTurn(
        user: "Make it default to 30 seconds.",
        reasoning: "The default is the second argument to flag.Duration. I should check what it is set to now.",
        command: "rg -n flag.Duration cmd/fetch/main.go",
        output: "22:\ttimeout := flag.Duration(\"timeout\", 0, \"request timeout\")",
        reply: """
        It was `0`, which `context.WithTimeout` treats as already expired. I set it to 30 seconds:

        ```go
        timeout := flag.Duration("timeout", 30*time.Second, "request timeout")
        ```

        Slow mirrors can still pass `-timeout=2m`.
        """),
    ChatScriptTurn(
        user: "Run the tests before I ship it.",
        command: "go test ./...",
        output: "ok  \texample.com/fetch/cmd/fetch\t0.412s\nok  \texample.com/fetch/internal/httpx\t1.087s\n?   \texample.com/fetch/internal/version\t[no test files]",
        reply: """
        The tests pass, so it is ready to ship.

        - `cmd/fetch` passed in **0.4s**, including the new timeout test.
        - `internal/httpx` passed in **1.1s**.
        - `internal/version` has no tests.
        """),
]

let chatFailedTurn = ChatScriptTurn(
    user: "Run the tests before I ship it.",
    command: "go test ./...",
    output: "--- FAIL: TestFetchTimeout (30.01s)\n    main_test.go:48: got context deadline exceeded after 30s, want 50ms\nFAIL\texample.com/fetch/cmd/fetch\t30.415s\nFAIL",
    failed: true,
    reply: """
    `TestFetchTimeout` fails: it waits the full 30 seconds because the test never sets `-timeout`.

    I can pass `-timeout=50ms` in the test's `os.Args` so it finishes in well under a second. Want me to?
    """)

/// chatFallback answers anything typed once the script runs out.
func chatFallback(_ text: String) -> ChatScriptTurn {
    ChatScriptTurn(user: text, reply: "This demo only knows the scripted turns. Press reset to start over.")
}

// MARK: - Markdown

/// ChatMarkdownBlock is a paragraph, bullet list or fenced code block.
enum ChatMarkdownBlock: Hashable {
    case paragraph(String)
    case bullets([String])
    case code(String, language: String)

    /// parse splits markdown into blocks; an unclosed fence runs to the end.
    static func parse(_ md: String) -> [ChatMarkdownBlock] {
        var out: [ChatMarkdownBlock] = []
        var para: [String] = []
        var items: [String] = []
        var fence: (lang: String, lines: [String])?

        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
            if !items.isEmpty { out.append(.bullets(items)); items = [] }
        }
        for line in md.components(separatedBy: "\n") {
            if var f = fence {
                if line.hasPrefix("```") {
                    out.append(.code(f.lines.joined(separator: "\n"), language: f.lang))
                    fence = nil
                } else {
                    f.lines.append(line)
                    fence = f
                }
            } else if line.hasPrefix("```") {
                flush()
                fence = (String(line.dropFirst(3)), [])
            } else if line.hasPrefix("- ") {
                if !para.isEmpty { flush() }
                items.append(String(line.dropFirst(2)))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                if !items.isEmpty { flush() }
                para.append(line)
            }
        }
        flush()
        if let f = fence, !f.lines.isEmpty {
            out.append(.code(f.lines.joined(separator: "\n"), language: f.lang))
        }
        return out
    }
}

/// chatInlineText parses inline markdown and tints `code` spans.
func chatInlineText(_ markdown: String, theme: Theme) -> AttributedString {
    var a = AttributedString.inlineMarkdown(markdown)
    for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
        a[run.range].backgroundColor = theme.muted
    }
    return a
}

/// ChatMarkdown renders a reply's blocks. While streaming, new blocks and
/// bullets lift in and the last line ends in a soft caret.
struct ChatMarkdown: View {
    var blocks: [ChatMarkdownBlock]
    var streaming: Bool
    @Environment(\.theme) private var theme

    init(_ markdown: String, streaming: Bool = false) {
        blocks = ChatMarkdownBlock.parse(markdown)
        self.streaming = streaming
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks.indices, id: \.self) { i in
                block(blocks[i], last: streaming && i == blocks.count - 1)
                    .appearTransition()
            }
        }
        .lineSpacing(3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.gentle, value: blocks.count)
    }

    @ViewBuilder private func block(_ b: ChatMarkdownBlock, last: Bool) -> some View {
        switch b {
        case .paragraph(let s):
            ChatStreamingText(markdown: s, streaming: last).fixedSize(horizontal: false, vertical: true)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items.indices, id: \.self) { j in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(theme.mutedForeground)
                        ChatStreamingText(markdown: items[j], streaming: last && j == items.count - 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .appearTransition()
                }
            }
            .animation(Motion.gentle, value: items.count)
            .padding(.leading, 4)
        case .code(let code, let lang):
            CodeBlock(code, language: CodeLanguage(name: lang), title: lang.isEmpty ? nil : lang, size: .sm)
        }
    }
}

/// ChatStreamingText is a paragraph of reply markdown, with `code` spans
/// tinted. While streaming, its last word is drawn faded and it ends in a
/// softly pulsing caret, so new words seem to fade in. Under Reduce Motion
/// the caret holds still.
struct ChatStreamingText: View {
    var markdown: String
    var streaming: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The branches swap without a transition, so a finished paragraph
    // never crossfades with a stale streaming copy of itself. A paused
    // TimelineView can hold stale content, so Reduce Motion skips it.
    var body: some View {
        if streaming && !reduceMotion {
            TimelineView(.animation) { tl in text(caret: caretOpacity(tl.date)) }
                .transition(.identity)
        } else if streaming {
            text(caret: 1).transition(.identity)
        } else {
            Text(chatInlineText(markdown, theme: theme)).transition(.identity)
        }
    }

    private func text(caret: Double) -> Text {
        let md = balanced(markdown)
        let split = md.lastIndex(of: " ")
        let head = split.map { String(md[...$0]) } ?? ""
        let tail = split.map { String(md[md.index(after: $0)...]) } ?? md
        let fresh = Text(chatInlineText(tail, theme: theme)).foregroundStyle(.secondary)
        let mark = Text("\u{258F}").foregroundStyle(theme.mutedForeground.opacity(caret))
        return Text("\(Text(chatInlineText(head, theme: theme)))\(fresh)\(mark)")
    }

    // balanced drops the backtick of a half-streamed `code span so it
    // does not flash as a literal character.
    private func balanced(_ s: String) -> String {
        guard s.filter({ $0 == "`" }).count % 2 == 1, let i = s.lastIndex(of: "`") else { return s }
        var t = s
        t.remove(at: i)
        return t
    }

    private func caretOpacity(_ d: Date) -> Double {
        let t = d.timeIntervalSinceReferenceDate
        return 0.35 + 0.65 * (0.5 + 0.5 * cos(t * 2 * .pi / 1.1))
    }
}

// MARK: - Steps

/// ChatStepIcon swaps a spinner for the done symbol (scale and fade) and
/// bounces the symbol once when the step succeeds.
struct ChatStepIcon: View {
    var running: Bool
    var systemImage: String
    var failed = false
    @State private var finished = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if running {
                Spinner(size: 14).transition(Motion.swap(reduceMotion: reduceMotion))
            } else {
                Image(systemName: systemImage)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, options: .speed(1.2), value: finished)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: running)
        .onChange(of: running) { _, r in
            if !r && !failed && !reduceMotion { finished += 1 }
        }
    }
}

/// ChatReasoningRow is "Thinking" (open, shimmering) while it runs and a
/// collapsed "Thought" after, unless the person toggled it. The spinner
/// turns into a check and the body folds away as thinking ends.
struct ChatReasoningRow: View {
    var text: String
    var running: Bool
    @State private var open: Bool?

    var body: some View {
        TraceCollapsible(isOpen: Binding(get: { open ?? running }, set: { open = $0 })) {
            TraceLine(status: running ? .running : nil) {
                TraceIcon { ChatStepIcon(running: running, systemImage: "checkmark.circle") }
                TraceTitle(running ? "Thinking" : "Thought")
                    .contentTransition(.opacity)
            }
        } content: {
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .animation(Motion.smooth, value: running)
    }
}

/// ChatCommandRow is "Running" while the command runs, then a collapsible
/// "Ran" (or destructive "Failed to run") with the output in a code block.
/// It keeps one structure throughout, so when the command ends the title
/// crossfades, the color tweens, and a failure's output grows open.
struct ChatCommandRow: View {
    var command: String
    var output: String
    var running: Bool
    var failed: Bool
    @State private var open: Bool?

    var body: some View {
        TraceCollapsible(isOpen: Binding(get: { !running && (open ?? failed) }, set: { open = $0 })) {
            TraceLine(status: running ? .running : failed ? .error : nil) {
                TraceIcon {
                    ChatStepIcon(running: running, systemImage: "terminal", failed: failed)
                }
                TraceTitle(title)
                    .contentTransition(.opacity)
            }
        } content: {
            CodeBlock(output, size: .sm, variant: failed ? .destructive : .default, wrap: true)
        }
        .animation(Motion.smooth, value: running)
    }

    private var title: String {
        if running { return "Running `\(command)`" }
        return "\(failed ? "Failed to run" : "Ran") `\(command)`"
    }
}

// MARK: - Turns

/// ChatAssistantTurn is the agent's reply: a Trace of steps, then markdown.
struct ChatAssistantTurn: View {
    var turn: ChatScriptTurn
    var progress: ChatProgress

    var body: some View {
        let streaming = progress.shownChars < turn.reply.count
        VStack(alignment: .leading, spacing: 12) {
            if turn.reasoning != nil || turn.command != nil {
                Trace {
                    if let r = turn.reasoning {
                        ChatReasoningRow(text: r, running: progress.thinking)
                    }
                    if progress.showCommand, let command = turn.command {
                        ChatCommandRow(command: command, output: turn.output,
                                       running: progress.commandRunning, failed: turn.failed)
                            .appearTransition()
                    }
                }
                .animation(Motion.gentle, value: progress.showCommand)
            }
            if progress.shownChars > 0 {
                ChatMarkdown(streaming ? String(turn.reply.prefix(progress.shownChars)) : turn.reply,
                             streaming: streaming)
                    .appearTransition()
            }
        }
        .animation(Motion.gentle, value: progress.shownChars > 0)
    }
}

/// ChatTurnView is one exchange. A turn with a start date streams.
struct ChatTurnView: View {
    var turn: ChatScriptTurn
    var started: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            EndAligned { MessageBubble(turn.user, variant: .muted) }
                .staggeredAppear(index: 0)
            if let started {
                TimelineView(.animation) { tl in
                    ChatAssistantTurn(turn: turn,
                                      progress: .at(tl.date.timeIntervalSince(started), of: turn))
                }
            } else {
                ChatAssistantTurn(turn: turn, progress: .done)
            }
        }
    }
}

// MARK: - Chrome

/// ChatHeader is the title, subtitle and reset button, whose arrow turns
/// once per reset.
struct ChatHeader: View {
    var busy: Bool
    var onReset: () -> Void
    @State private var resets = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New Thread").font(.ui(.base, .medium))
                Text("Ask the agent to change your code.").foregroundStyle(theme.mutedForeground)
            }
            Spacer()
            Button {
                if !reduceMotion { resets += 1 }
                onReset()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .symbolEffect(.rotate.clockwise, options: .speed(2), value: resets)
            }
                .buttonStyle(.shadcn(.outline, size: .icon))
                .disabled(busy)
                .help("Reset")
        }
    }
}

/// ChatEmptyState is shown before the first message. Its icon, title and
/// hint lift in one after another.
struct ChatEmptyState: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left")
                .font(.system(size: 15))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted))
                .padding(.bottom, 4)
                .staggeredAppear(index: 0)
            Text("What should we build?").font(.ui(.base, .medium))
                .staggeredAppear(index: 2)
            Text("The agent can read your code, run commands and make changes. Press send to start.")
                .foregroundStyle(theme.mutedForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
                .staggeredAppear(index: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// ChatAddMenu is the "+" button and its popover of context sources. The
/// plus turns into an x while the popover is open.
struct ChatAddMenu: View {
    @State private var shown = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button { withMotion(Motion.snappy) { shown.toggle() } } label: {
            Image(systemName: "plus")
                .rotationEffect(.degrees(shown ? 45 : 0))
                .animation(Motion.snappy, value: shown)
        }
            .buttonStyle(.shadcn(.outline, size: .icon))
            .help("Add context")
            .popover(isPresented: $shown, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    ChatMenuItem(title: "Add Photos & Files", systemImage: "paperclip")
                        .staggeredAppear(index: 0)
                    Separator().padding(.vertical, 4)
                    ChatMenuItem(title: "Deep Research", systemImage: "binoculars")
                        .staggeredAppear(index: 1)
                    ChatMenuItem(title: "Web Search", systemImage: "globe")
                        .staggeredAppear(index: 2)
                }
                .padding(4)
                .frame(width: 176)
            }
    }
}

/// ChatMenuItem is one row of the add menu; its highlight fades in under
/// the pointer and it presses in when clicked.
struct ChatMenuItem: View {
    var title: String
    var systemImage: String
    var action: () -> Void = {}
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.ui(.sm))
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(theme.accent.opacity(hovering ? 1 : 0)))
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
    }
}

/// ChatPromptField is the InputGroup: a textarea, "+" and send. The border
/// tweens to the ring color and a focus ring grows in while focused; send
/// turns into a spinner while the agent replies.
struct ChatPromptField: View {
    @Binding var text: String
    var canSend: Bool
    var busy = false
    var onSend: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Ask the agent...", text: $text,
                      prompt: Text("Ask the agent...").foregroundStyle(theme.mutedForeground), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(.sm))
                .lineLimit(2...4)
                .focused($focused)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .onSubmit { if canSend { onSend() } }
            HStack {
                ChatAddMenu()
                Spacer()
                Button(action: onSend) { sendIcon }
                    .buttonStyle(.shadcn(size: .icon))
                    .disabled(!canSend)
                    .help(busy ? "Working" : "Send")
            }
            .padding(8)
        }
        .background(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(theme.isDark ? theme.input.opacity(0.3) : theme.background))
        .hairline(radius: Theme.radius, color: focused ? theme.ring : theme.input)
        .focusRing(focused)
        .animation(Motion.hover, value: focused)
    }

    private var sendIcon: some View {
        ZStack {
            if busy {
                Spinner(size: 15).transition(Motion.swap(reduceMotion: reduceMotion))
            } else {
                Image(systemName: "arrow.up").transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: busy)
    }
}

/// ChatScrollButton is the round outline arrow that jumps back to the live
/// edge. Its fill fades on hover and it presses in.
struct ChatScrollButton: View {
    var action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.down")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 32, height: 32)
                .background(Circle().fill(theme.isDark ? theme.muted.opacity(hovering ? 1 : 0.85) : (hovering ? theme.muted : theme.background)))
                .overlay(Circle().strokeBorder(theme.input, lineWidth: 1))
                .shadow(color: .black.opacity(theme.isDark ? 0.3 : 0.08), radius: 3, y: 1)
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.92))
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .help("Scroll to bottom")
    }
}

// MARK: - Thread

/// ChatThread is the docs demo: header, the scrolling thread (or the
/// empty state) and the field, prefilled with the next scripted message.
/// A typed message gets the next scripted reply, then a fallback.
struct ChatThread: View {
    var script: [ChatScriptTurn]
    var scrolledUp: Bool
    @State private var turns: [ChatScriptTurn]
    @State private var active: Date?
    @State private var draft: String?
    @State private var atBottom = true
    @State private var atTop = true
    @State private var position: ScrollPosition

    init(script: [ChatScriptTurn] = chatScript, completed: Int = 0, streaming: Bool = false,
         scrolledUp: Bool = false) {
        self.script = script
        self.scrolledUp = scrolledUp
        let n = completed + (streaming ? 1 : 0)
        _turns = State(initialValue: Array(script.prefix(n)))
        _active = State(initialValue: streaming ? Date() : nil)
        _position = State(initialValue: ScrollPosition(edge: scrolledUp ? .top : .bottom))
    }

    private var busy: Bool { active != nil }
    private var next: String { turns.count < script.count ? script[turns.count].user : "" }
    private var text: Binding<String> { Binding(get: { draft ?? next }, set: { draft = $0 }) }
    private var canSend: Bool { !busy && !text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ChatHeader(busy: busy, onReset: reset).padding([.horizontal, .top], 24)
            ZStack {
                if turns.isEmpty {
                    ChatEmptyState().transition(.opacity)
                } else {
                    thread.transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            ChatPromptField(text: text, canSend: canSend, busy: busy, onSend: send)
                .padding([.horizontal, .bottom], 24)
        }
        .animation(Motion.smooth, value: turns.isEmpty)
        .task(id: active) { await finishActive() }
    }

    private var thread: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(turns.indices, id: \.self) { i in
                    ChatTurnView(turn: turns[i], started: i == turns.count - 1 ? active : nil)
                        .appearTransition()
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.top, for: .alignment)
        .defaultScrollAnchor(scrolledUp ? .top : .bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .mask { ChatFadeMask(top: !atTop) }
        .onScrollGeometryChange(for: ChatScrollEdges.self) { g in
            ChatScrollEdges(top: g.contentOffset.y <= 1,
                            bottom: g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 12)
        } action: { _, e in
            withMotion(Motion.hover) {
                atTop = e.top
                atBottom = e.bottom
            }
        }
        .overlay(alignment: .bottom) {
            if !atBottom {
                ChatScrollButton { withMotion(Motion.smooth) { position.scrollTo(edge: .bottom) } }
                    .padding(.bottom, 8)
                    .toastTransition(edge: .bottom)
            }
        }
    }

    private func send() {
        guard canSend else { return }
        let typed = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var turn = turns.count < script.count ? script[turns.count] : chatFallback(typed)
        turn.user = typed
        draft = nil
        withMotion(Motion.gentle) {
            turns.append(turn)
            active = Date()
        }
    }

    private func reset() {
        draft = nil
        withMotion(Motion.smooth) {
            active = nil
            turns = []
        }
    }

    private func finishActive() async {
        guard let start = active, let last = turns.last else { return }
        let left = ChatTiming.total(last) - Date().timeIntervalSince(start)
        try? await Task.sleep(for: .seconds(max(0, left)))
        guard !Task.isCancelled else { return }
        withMotion(Motion.snappy) { active = nil }
    }
}

struct ChatScrollEdges: Equatable {
    var top: Bool
    var bottom: Bool
}

/// ChatFadeMask fades the top 20pt of the thread once it has scrolled.
struct ChatFadeMask: View {
    var top: Bool

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [top ? .clear : .black, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: 20)
            Color.black
        }
    }
}

// MARK: - Previews

#Preview("Chat") {
    ChatThread()
        .previewSurface(height: 520, padding: 0)
}

#Preview("Chat · Streaming") {
    ChatThread(completed: 1, streaming: true)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Chat · Thread") {
    ChatThread(completed: 3)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Chat · Failed command") {
    ChatThread(script: [chatScript[0], chatScript[1], chatFailedTurn], completed: 3)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Chat · First reply") {
    ChatThread(streaming: true)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Chat · Scrolled up") {
    ChatThread(completed: 3, scrolledUp: true)
        .previewSurface(height: 520, padding: 0)
}
