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

/// ChatMarkdown renders a reply's blocks.
struct ChatMarkdown: View {
    var blocks: [ChatMarkdownBlock]
    @Environment(\.theme) private var theme

    init(_ markdown: String) { blocks = ChatMarkdownBlock.parse(markdown) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks.indices, id: \.self) { i in block(blocks[i]) }
        }
        .lineSpacing(3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func block(_ b: ChatMarkdownBlock) -> some View {
        switch b {
        case .paragraph(let s):
            Text(chatInlineText(s, theme: theme)).fixedSize(horizontal: false, vertical: true)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(theme.mutedForeground)
                        Text(chatInlineText(item, theme: theme)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 4)
        case .code(let code, let lang):
            CodeBlock(code, language: CodeLanguage(name: lang), title: lang.isEmpty ? nil : lang, size: .sm)
        }
    }
}

// MARK: - Steps

/// ChatReasoningRow is "Thinking" (open, shimmering) while it runs and a
/// collapsed "Thought" after, unless the person toggled it.
struct ChatReasoningRow: View {
    var text: String
    var running: Bool
    @State private var open: Bool?

    var body: some View {
        TraceCollapsible(isOpen: Binding(get: { open ?? running }, set: { open = $0 })) {
            TraceLine(status: running ? .running : nil) {
                TraceIcon { if running { Spinner(size: 14) } else { Image(systemName: "checkmark.circle") } }
                TraceTitle(running ? "Thinking" : "Thought")
            }
        } content: {
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// ChatCommandRow is "Running" while the command runs, then a collapsible
/// "Ran" (or destructive "Failed to run") with the output in a code block.
struct ChatCommandRow: View {
    var command: String
    var output: String
    var running: Bool
    var failed: Bool

    var body: some View {
        if running {
            TraceLine(status: .running) {
                TraceIcon("terminal")
                TraceTitle("Running `\(command)`")
            }
        } else {
            TraceCollapsible(defaultOpen: failed) {
                TraceLine(status: failed ? .error : nil) {
                    TraceIcon("terminal")
                    TraceTitle("\(failed ? "Failed to run" : "Ran") `\(command)`")
                }
            } content: {
                CodeBlock(output, size: .sm, variant: failed ? .destructive : .default, wrap: true)
            }
        }
    }
}

// MARK: - Turns

/// ChatAssistantTurn is the agent's reply: a Trace of steps, then markdown.
struct ChatAssistantTurn: View {
    var turn: ChatScriptTurn
    var progress: ChatProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if turn.reasoning != nil || turn.command != nil {
                Trace {
                if let r = turn.reasoning {
                    ChatReasoningRow(text: r, running: progress.thinking)
                }
                if progress.showCommand, let command = turn.command {
                    ChatCommandRow(command: command, output: turn.output,
                                   running: progress.commandRunning, failed: turn.failed)
                }
                }
            }
            if progress.shownChars > 0 {
                ChatMarkdown(progress.shownChars >= turn.reply.count
                             ? turn.reply : String(turn.reply.prefix(progress.shownChars)))
            }
        }
    }
}

/// ChatTurnView is one exchange. A turn with a start date streams.
struct ChatTurnView: View {
    var turn: ChatScriptTurn
    var started: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            EndAligned { MessageBubble(turn.user, variant: .muted) }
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

/// ChatHeader is the title, subtitle and reset button.
struct ChatHeader: View {
    var busy: Bool
    var onReset: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("New Thread").font(.ui(.base, .medium))
                Text("Ask the agent to change your code.").foregroundStyle(theme.mutedForeground)
            }
            Spacer()
            Button(action: onReset) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.shadcn(.outline, size: .icon))
                .disabled(busy)
                .help("Reset")
        }
    }
}

/// ChatEmptyState is shown before the first message.
struct ChatEmptyState: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left")
                .font(.system(size: 15))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted))
                .padding(.bottom, 4)
            Text("What should we build?").font(.ui(.base, .medium))
            Text("The agent can read your code, run commands and make changes. Press send to start.")
                .foregroundStyle(theme.mutedForeground)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// ChatAddMenu is the "+" button and its popover of context sources.
struct ChatAddMenu: View {
    @State private var shown = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button { shown.toggle() } label: { Image(systemName: "plus") }
            .buttonStyle(.shadcn(.outline, size: .icon))
            .help("Add context")
            .popover(isPresented: $shown, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    ChatMenuItem(title: "Add Photos & Files", systemImage: "paperclip")
                    Separator().padding(.vertical, 4)
                    ChatMenuItem(title: "Deep Research", systemImage: "binoculars")
                    ChatMenuItem(title: "Web Search", systemImage: "globe")
                }
                .padding(4)
                .frame(width: 176)
            }
    }
}

struct ChatMenuItem: View {
    var title: String
    var systemImage: String
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.ui(.sm))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(hovering ? theme.accent : .clear))
            .onHover { hovering = $0 }
    }
}

/// ChatPromptField is the InputGroup: a textarea, "+" and send.
struct ChatPromptField: View {
    @Binding var text: String
    var canSend: Bool
    var onSend: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Ask the agent...", text: $text,
                      prompt: Text("Ask the agent...").foregroundStyle(theme.mutedForeground), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(.sm))
                .lineLimit(2...4)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .onSubmit { if canSend { onSend() } }
            HStack {
                ChatAddMenu()
                Spacer()
                Button(action: onSend) { Image(systemName: "arrow.up") }
                    .buttonStyle(.shadcn(size: .icon))
                    .disabled(!canSend)
                    .help("Send")
            }
            .padding(8)
        }
        .background(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(theme.isDark ? theme.input.opacity(0.3) : theme.background))
        .hairline(radius: Theme.radius, color: theme.input)
    }
}

/// ChatScrollButton is the round outline arrow that jumps back to the live edge.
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
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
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
            if turns.isEmpty {
                ChatEmptyState()
            } else {
                thread
            }
            ChatPromptField(text: text, canSend: canSend, onSend: send)
                .padding([.horizontal, .bottom], 24)
        }
        .task(id: active) { await finishActive() }
    }

    private var thread: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(turns.indices, id: \.self) { i in
                    ChatTurnView(turn: turns[i], started: i == turns.count - 1 ? active : nil)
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
            withAnimation(.easeOut(duration: 0.15)) {
                atTop = e.top
                atBottom = e.bottom
            }
        }
        .overlay(alignment: .bottom) {
            if !atBottom {
                ChatScrollButton { withAnimation { position.scrollTo(edge: .bottom) } }
                    .padding(.bottom, 8)
                    .transition(.opacity)
            }
        }
    }

    private func send() {
        guard canSend else { return }
        let typed = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var turn = turns.count < script.count ? script[turns.count] : chatFallback(typed)
        turn.user = typed
        draft = nil
        withAnimation(.easeOut(duration: 0.2)) {
            turns.append(turn)
            active = Date()
        }
    }

    private func reset() {
        draft = nil
        active = nil
        withAnimation { turns = [] }
    }

    private func finishActive() async {
        guard let start = active, let last = turns.last else { return }
        let left = ChatTiming.total(last) - Date().timeIntervalSince(start)
        try? await Task.sleep(for: .seconds(max(0, left)))
        guard !Task.isCancelled else { return }
        active = nil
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
