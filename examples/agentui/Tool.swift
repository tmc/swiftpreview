// Tool ports shadcn/ui AI Elements Tool
// (https://ui.shadcn.com/docs/ai-elements/base/tool): a tool call the
// agent makes, followed from input to output on a Trace line.
//
// Built from Primitives.swift: Trace, TraceCollapsible, TraceLine and
// CodeBlock. Render with:
//
//	swiftpreview render -dep Primitives.swift -index 0 Tool.swift

import SwiftUI

// MARK: - Model

/// ToolPartState mirrors the AI SDK tool part states.
enum ToolPartState: Equatable {
    case inputStreaming
    case inputAvailable
    case approvalRequested
    case approvalResponded(approved: Bool)
    case outputAvailable
    case outputError
    case outputDenied
}

/// ToolPart is one runCommand call.
struct ToolPart: Identifiable, Equatable {
    var id: String
    var command: String
    var state: ToolPartState
    var output = ""
    var errorText = ""
    var duration: String?
}

// MARK: - Views

/// ToolLine maps a tool part to a trace line: a plain line while it
/// runs, a collapsible once output arrives, a plain line when denied.
/// An approval request is not a line; see ToolApproval. When the state
/// changes the old line crossfades into the new one in place.
struct ToolLine: View {
    var part: ToolPart
    var streaming: Bool
    var defaultOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            line.transition(.opacity)
        }
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: part.state)
    }

    @ViewBuilder
    private var line: some View {
        switch part.state {
        case .outputDenied, .approvalResponded(approved: false):
            TraceLine(status: nil) {
                TraceIcon { ToolTerminalIcon(systemImage: "nosign") }
                TraceTitle("Denied `\(part.command)`")
            }
        case .outputAvailable, .outputError:
            ToolOutputLine(part: part, defaultOpen: defaultOpen)
        case .approvalRequested:
            EmptyView()
        default:
            ToolPendingLine(command: part.command, streaming: streaming)
        }
    }
}

/// ToolPendingLine is a call without output: Running while the chat
/// streams, Failed to run once it stops.
struct ToolPendingLine: View {
    var command: String
    var streaming: Bool

    var body: some View {
        TraceLine(status: streaming ? .running : .error) {
            TraceIcon { ToolTerminalIcon(running: streaming) }
            TraceTitle("\(streaming ? "Running" : "Failed to run") `\(command)`")
        }
    }
}

/// ToolTerminalIcon is the line's glyph. It pulses while the command
/// runs and swaps symbols with a replace effect.
struct ToolTerminalIcon: View {
    var systemImage = "terminal"
    var running = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: systemImage)
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.pulse, options: .repeating, isActive: running && !reduceMotion)
    }
}

/// ToolOutputLine is a finished call whose output folds open under it.
struct ToolOutputLine: View {
    var part: ToolPart
    var defaultOpen = false

    private var failed: Bool { part.state == .outputError }

    var body: some View {
        TraceCollapsible(defaultOpen: defaultOpen) {
            TraceLine(status: failed ? .error : nil) {
                TraceIcon("terminal")
                TraceTitle("\(failed ? "Failed to run" : "Ran") `\(part.command)`")
                if let d = part.duration { TraceDescription(d) }
            }
        } content: {
            CodeBlock(failed ? part.errorText : part.output, size: .sm, wrap: true)
        }
    }
}

/// ToolApproval is the pending question for an approval-requested part:
/// an outline Item with Deny and Approve.
struct ToolApproval: View {
    var command: String
    var onAnswer: (Bool) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "terminal")
                .font(.system(size: 13))
                .frame(width: 16, height: 16)
            Text(AttributedString.inlineMarkdown("Run `\(command)`?"))
                .font(.ui(.sm, .medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Deny") { onAnswer(false) }
                .buttonStyle(.shadcn(.outline, size: .sm))
            Button("Approve") { onAnswer(true) }
                .buttonStyle(.shadcn(.default, size: .sm))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .hairline(radius: Theme.radius)
    }
}

/// ToolUserMessage is the right-aligned user turn.
struct ToolUserMessage: View {
    var text: String

    var body: some View {
        MessageRow(align: .end) {
            MessageBubble(text, variant: .secondary)
        }
    }
}

/// ToolAssistantText is the assistant's plain reply under the trace.
/// While streaming, each new word fades in and a caret blinks after it.
struct ToolAssistantText: View {
    var text: String
    var streaming = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !streaming)) { tl in
            label(caret: caretOpacity(tl.date))
        }
        .font(.ui(.sm))
        .lineSpacing(3)
        .foregroundStyle(theme.foreground)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .contentTransition(.opacity)
        .animation(Motion.hover, value: text)
    }

    private func label(caret: Double) -> Text {
        let body = Text(AttributedString.inlineMarkdown(text))
        guard streaming else { return body }
        let mark = Text(verbatim: " ▍").foregroundStyle(theme.foreground.opacity(caret))
        return Text("\(body)\(mark)")
    }

    // caretOpacity blinks once a second, easing rather than ticking;
    // with Reduce Motion the caret holds still.
    private func caretOpacity(_ date: Date) -> Double {
        if reduceMotion { return 0.7 }
        let t = date.timeIntervalSinceReferenceDate
        return 0.35 + 0.45 * (1 + cos(t * 2 * .pi)) / 2
    }
}

/// ToolReplayButton is the demo frame's top-right Replay control.
struct ToolReplayButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Replay", systemImage: "arrow.counterclockwise")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.shadcn(.ghost, size: .xs))
    }
}

// MARK: - Demo

private let toolDemoQuestion = "Which package managers are installed?"
private let toolDemoAnswer = "Node 24 and npm 11 are installed. pnpm is not."

private let toolDemoFinal: [ToolPart] = [
    ToolPart(id: "node", command: "node --version", state: .outputAvailable, output: "v24.11.1"),
    ToolPart(id: "npm", command: "npm --version", state: .outputAvailable, output: "11.6.2"),
    ToolPart(id: "pnpm", command: "pnpm --version", state: .outputError,
             errorText: "command not found: pnpm"),
]

/// toolDemoParts is the transcript after step steps of the replay:
/// each call runs, then lands, then the answer streams.
private func toolDemoParts(step: Int) -> [ToolPart] {
    var parts: [ToolPart] = []
    for (i, var p) in toolDemoFinal.enumerated() {
        let start = 1 + 2 * i
        if step < start { break }
        if step == start { p.state = .inputAvailable }
        parts.append(p)
    }
    return parts
}

/// ToolDemo replays the docs demo: three version probes, the last one
/// failing open, then the answer streams in word by word.
struct ToolDemo: View {
    static let lastCallStep = 2 * 3
    private static let words = toolDemoAnswer.split(separator: " ").map(String.init)

    @State private var step: Int
    @State private var words: Int
    @State private var run: Int

    /// init starts at the finished transcript, or replays it at once
    /// when autoplay is set.
    init(autoplay: Bool = false) {
        _step = State(initialValue: autoplay ? 0 : Self.lastCallStep)
        _words = State(initialValue: autoplay ? 0 : Self.words.count)
        _run = State(initialValue: autoplay ? 1 : 0)
    }

    private var streaming: Bool { step < Self.lastCallStep || words < Self.words.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ToolUserMessage(text: toolDemoQuestion)
            if step > 0 {
                Trace {
                    ForEach(toolDemoParts(step: step)) { p in
                        ToolLine(part: p, streaming: streaming, defaultOpen: p.state == .outputError)
                            .appearTransition()
                    }
                }
                .appearTransition()
            }
            if step >= Self.lastCallStep, words > 0 {
                ToolAssistantText(text: Self.words.prefix(words).joined(separator: " "),
                                  streaming: words < Self.words.count)
                    .appearTransition()
            }
        }
        .frame(maxWidth: 480, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 36)
        .overlay(alignment: .topTrailing) {
            ToolReplayButton { run += 1 }
        }
        .task(id: run) { await replay() }
    }

    private func replay() async {
        guard run > 0 else { return }
        withMotion(Motion.smooth) {
            step = 0
            words = 0
        }
        for s in 1...Self.lastCallStep {
            try? await Task.sleep(for: .milliseconds(s == 1 ? 300 : 500))
            if Task.isCancelled { return }
            withMotion(Motion.smooth) { step = s }
        }
        for w in 1...Self.words.count {
            try? await Task.sleep(for: .milliseconds(60))
            if Task.isCancelled { return }
            words = w
        }
    }
}

// MARK: - States

private let toolStateParts: [ToolPart] = [
    ToolPart(id: "status", command: "git status --short", state: .outputAvailable,
             output: " M internal/pool/pool.go\n M internal/pool/pool_test.go\n?? internal/pool/bench_test.go"),
    ToolPart(id: "vet", command: "go vet ./...", state: .outputError,
             errorText: "# example.com/pool/internal/pool\ninternal/pool/pool.go:41:2: unreachable code"),
    ToolPart(id: "rm", command: "rm -rf ./bin", state: .outputDenied),
    ToolPart(id: "test", command: "go test -race ./...", state: .inputAvailable),
]

/// ToolStates shows one line per tool part state, as in the docs table.
struct ToolStates: View {
    var openFirst = false

    var body: some View {
        Trace {
            ForEach(Array(toolStateParts.enumerated()), id: \.element.id) { i, p in
                ToolLine(part: p, streaming: true, defaultOpen: openFirst && p.id != "test")
                    .staggeredAppear(index: i)
            }
        }
        .frame(maxWidth: 480, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// ToolStateTable lists every AI SDK state next to the line it renders.
struct ToolStateTable: View {
    @Environment(\.theme) private var theme

    private static let rows: [(String, ToolPart, Bool)] = [
        ("input-available · streaming", ToolPart(id: "a", command: "go build ./...", state: .inputAvailable), true),
        ("input-available · stopped", ToolPart(id: "b", command: "go build ./...", state: .inputAvailable), false),
        ("approval-responded · approved", ToolPart(id: "c", command: "go mod tidy", state: .approvalResponded(approved: true)), true),
        ("approval-responded · denied", ToolPart(id: "d", command: "git push --force", state: .approvalResponded(approved: false)), true),
        ("output-available", ToolPart(id: "e", command: "go test ./internal/pool", state: .outputAvailable, output: "ok  example.com/pool/internal/pool 0.412s"), true),
        ("output-error", ToolPart(id: "f", command: "golangci-lint run", state: .outputError, errorText: "command not found: golangci-lint"), true),
        ("output-denied", ToolPart(id: "g", command: "rm -rf ./bin", state: .outputDenied), true),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.rows.indices, id: \.self) { i in
                row(Self.rows[i])
                    .hoverHighlight(radius: 0)
                    .staggeredAppear(index: i)
                if i < Self.rows.count - 1 { Separator() }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusXL))
        .hairline(radius: Theme.radiusXL)
    }

    private func row(_ r: (String, ToolPart, Bool)) -> some View {
        HStack(spacing: 12) {
            Text(r.0)
                .font(.code(.xs))
                .foregroundStyle(theme.mutedForeground)
                .frame(width: 210, alignment: .leading)
            ToolLine(part: r.1, streaming: r.2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

// MARK: - Approval

/// ToolApprovalDemo asks before running a command. Approve runs it
/// (Running, then Ran with output); Deny turns it into a Denied line.
struct ToolApprovalDemo: View {
    @State private var part = ToolPart(id: "tidy", command: "go mod tidy", state: .approvalRequested,
                                       output: "go: downloading golang.org/x/sync v0.10.0\ngo: removed github.com/pkg/errors v0.9.1")
    @State private var answer: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ToolUserMessage(text: "Drop the unused `pkg/errors` dependency.")
            Trace {
                ToolOutputLine(part: ToolPart(id: "grep", command: "grep -rn \"pkg/errors\" --include=*.go .",
                                              state: .outputAvailable, output: "(no matches)"))
            }
            ZStack(alignment: .topLeading) {
                if part.state == .approvalRequested {
                    ToolApproval(command: part.command, onAnswer: respond)
                        .appearTransition()
                } else {
                    Trace { ToolLine(part: part, streaming: part.state != .outputAvailable) }
                        .appearTransition()
                }
            }
            if let answer { ToolAssistantText(text: answer).appearTransition() }
        }
        .frame(maxWidth: 480, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if part.state != .approvalRequested {
                ToolReplayButton(action: reset).transition(.opacity)
            }
        }
    }

    private func respond(_ approved: Bool) {
        withMotion(Motion.smooth) { part.state = .approvalResponded(approved: approved) }
        Task {
            try? await Task.sleep(for: .milliseconds(approved ? 1400 : 300))
            withMotion(Motion.smooth) {
                part.state = approved ? .outputAvailable : .outputDenied
                answer = approved
                    ? "Removed `github.com/pkg/errors` from `go.mod`. Nothing imported it."
                    : "Okay, I left `go.mod` as it is."
            }
        }
    }

    private func reset() {
        withMotion(Motion.smooth) { part.state = .approvalRequested; answer = nil }
    }
}

// MARK: - Sheet

private let toolSheetOutput = """
=== RUN   TestPoolGet
--- PASS: TestPoolGet (0.00s)
=== RUN   TestPoolPutReset
--- PASS: TestPoolPutReset (0.00s)
=== RUN   TestPoolConcurrent
--- PASS: TestPoolConcurrent (0.21s)
=== RUN   TestPoolDrain
    pool_test.go:88: drained 64 buffers
--- PASS: TestPoolDrain (0.01s)
=== RUN   TestPoolMaxSize
--- PASS: TestPoolMaxSize (0.00s)
PASS
ok   example.com/pool/internal/pool 0.412s
"""

/// ToolSheetDemo puts long output in a side sheet opened from the line.
struct ToolSheetDemo: View {
    @State var open = true
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ToolUserMessage(text: "Run the pool tests verbosely.")
            Trace {
                Button { setOpen(true) } label: {
                    TraceLine(status: nil) {
                        TraceIcon("terminal")
                        TraceTitle("Ran `go test -v ./internal/pool/...`")
                        TraceDescription("0.41s")
                        TraceIcon("arrow.up.right", trailing: true)
                    }
                }
                .buttonStyle(.pressable)
                .traceHoverable()
            }
            ToolAssistantText(text: "All 5 tests in `internal/pool` pass, including `TestPoolConcurrent` under load.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay { sheet }
    }

    // The scrim fades and the panel slides in from the trailing edge
    // (fades, with Reduce Motion); each is inserted on its own so both
    // transitions run.
    private var sheet: some View {
        ZStack(alignment: .trailing) {
            if open {
                Color.black.opacity(theme.isDark ? 0.5 : 0.2)
                    .padding(-20)
                    .onTapGesture { setOpen(false) }
                    .transition(.opacity)
            }
            if open {
                ToolSheetPanel(close: { setOpen(false) })
                    .padding(.trailing, -20)
                    .padding(.vertical, -20)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            }
        }
    }

    private func setOpen(_ v: Bool) {
        withMotion(Motion.smooth) { open = v }
    }
}

/// ToolSheetPanel is the sheet: header, command, and the full output.
struct ToolSheetPanel: View {
    var close: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ran go test").font(.ui(.base, .medium))
                    Text("Exited 0 after 0.41s in ~/src/pool")
                        .foregroundStyle(theme.mutedForeground)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.shadcn(.ghost, size: .iconSm))
            }
            CodeBlock(toolSheetOutput, title: "go test -v ./internal/pool/...", systemImage: "terminal", size: .sm, wrap: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: 384)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.background)
        .overlay(alignment: .leading) { Separator(vertical: true) }
        .shadow(color: .black.opacity(0.25), radius: 16, x: -4)
    }
}

// MARK: - Previews

#Preview("Tool") {
    ToolDemo()
        .previewSurface(height: 300)
}

#Preview("Tool · Streaming") {
    ToolDemo(autoplay: true)
        .previewSurface(height: 300)
}

#Preview("Tool · States") {
    ToolStates()
        .previewSurface(height: 240)
}

#Preview("Tool · Output") {
    ToolStates(openFirst: true)
        .previewSurface(height: 320)
}

#Preview("Tool · State Table") {
    ToolStateTable()
        .previewSurface(height: 360)
}

#Preview("Tool · Approval") {
    ToolApprovalDemo()
        .previewSurface(height: 280)
}

#Preview("Tool · Sheet") {
    ToolSheetDemo()
        .previewSurface(height: 440)
}
