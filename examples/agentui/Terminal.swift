// Terminal is the AI Elements terminal line: a shell command the agent
// runs, as a Trace collapsible whose output streams into a small code
// block underneath while it runs.
//
// https://ui.shadcn.com/docs/ai-elements/base/terminal

import SwiftUI

// MARK: - Model

/// TerminalCommand is one command the agent runs and the lines it prints.
struct TerminalCommand: Identifiable {
    let id: String
    let command: String
    let output: [String]
    var exitCode = 0
}

private let terminalQuestion = "Run vet and the tests, then benchmark the pool."
private let terminalReply = "Vet and the tests pass. Get takes 24.6 ns/op and Put 23.2 ns/op, so the pool is not the bottleneck."

private let terminalCommands: [TerminalCommand] = [
    TerminalCommand(id: "vet", command: "go vet ./...", output: []),
    TerminalCommand(id: "test", command: "go test ./...", output: [
        "ok      example.com/cache                0.214s",
        "ok      example.com/cache/internal/lru   0.388s",
        "ok      example.com/cache/internal/pool  1.204s",
        "?       example.com/cache/cmd/cachectl   [no test files]",
    ]),
    TerminalCommand(id: "bench", command: "go test -bench=. ./internal/pool", output: [
        "goos: darwin",
        "goarch: arm64",
        "pkg: example.com/cache/internal/pool",
        "cpu: Apple M4 Pro",
        "BenchmarkGet-14     48213904     24.61 ns/op",
        "BenchmarkPut-14     51022387     23.18 ns/op",
        "PASS",
        "ok      example.com/cache/internal/pool  4.812s",
    ]),
]

private let terminalVetOutput = """
# example.com/cache/internal/pool
internal/pool/pool.go:42:2: unreachable code
internal/pool/pool_test.go:88:3: (*testing.common).Errorf \
format %d has arg name of wrong type string
"""

/// terminalPlain escapes the markdown that TraceTitle would otherwise
/// read in a command line, such as the * in a Go method name.
func terminalPlain(_ s: String) -> String {
    var out = ""
    for ch in s {
        if "*_`[]".contains(ch) { out.append("\\") }
        out.append(ch)
    }
    return out
}

/// TerminalSchedule maps time since the user's message to how far each
/// command has streamed: 200ms per output line, as in the docs demo.
struct TerminalSchedule {
    static let lineStep = 0.2
    static let thinking = 0.4
    static let replyStep = 0.012

    let commands: [TerminalCommand]
    let reply: String

    func start(_ i: Int) -> Double {
        commands.prefix(i).reduce(Self.thinking) { $0 + duration($1) }
    }

    func duration(_ c: TerminalCommand) -> Double {
        Double(max(c.output.count, 1) + 1) * Self.lineStep
    }

    var toolsEnd: Double { start(commands.count) }
    var end: Double { toolsEnd + Double(reply.count) * Self.replyStep }

    /// lines is how many output lines command i has printed at t.
    func lines(_ i: Int, at t: Double) -> Int {
        let n = Int((t - start(i)) / Self.lineStep)
        return min(max(n, 0), commands[i].output.count)
    }

    func running(_ i: Int, at t: Double) -> Bool {
        t >= start(i) && t < start(i) + duration(commands[i])
    }

    func started(at t: Double) -> [Int] {
        commands.indices.filter { t >= start($0) }
    }

    func replyText(at t: Double) -> String {
        let n = Int((t - toolsEnd) / Self.replyStep)
        return String(reply.prefix(max(n, 0)))
    }
}

// MARK: - Views

/// TerminalLine is one command: a terminal TraceLine that opens into the
/// command's output. It opens by itself once output arrives while the
/// command runs, unless the user has opened or closed it.
struct TerminalLine: View {
    let command: TerminalCommand
    var visibleLines: Int
    var running = false
    @State private var open: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ command: TerminalCommand, visibleLines: Int? = nil, running: Bool = false,
         defaultOpen: Bool? = nil) {
        self.command = command
        self.visibleLines = visibleLines ?? command.output.count
        self.running = running
        _open = State(initialValue: defaultOpen)
    }

    private var failed: Bool { !running && command.exitCode != 0 }

    private var title: String {
        if running { return "Running \(command.command)" }
        if failed { return "\(command.command) exited with code \(command.exitCode)" }
        return "Ran \(command.command)"
    }

    var body: some View {
        let output = command.output.prefix(visibleLines).joined(separator: "\n")
        let autoOpen = running && visibleLines > 0
        TraceCollapsible(isOpen: Binding(get: { open ?? autoOpen }, set: { open = $0 })) {
            TraceLine(status: running ? .running : (failed ? .error : nil)) {
                TraceIcon { TerminalStatusIcon(running: running, failed: failed) }
                TraceTitle(terminalPlain(title))
            }
            .animation(Motion.tween, value: running)
        } content: {
            // Each new line grows the block on the smooth spring rather
            // than jumping a line height at a time.
            CodeBlock(output, size: .sm, wrap: true)
                .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: visibleLines)
        }
    }
}

/// TerminalStatusIcon is the terminal glyph: it pulses while the command
/// runs and morphs to a warning when the command exits non-zero.
struct TerminalStatusIcon: View {
    var running: Bool
    var failed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: failed ? "exclamationmark.triangle" : "terminal")
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.pulse, options: .repeating, isActive: running && !reduceMotion)
            .animation(Motion.snappy, value: failed)
    }
}

/// TerminalDemo is the docs demo: the user asks for checks, the agent runs
/// three commands whose output streams in, then replies. Replay restarts it.
/// A nil startOffset shows the finished transcript.
struct TerminalDemo: View {
    @State private var start: Date
    @State private var run = 0

    init(startOffset: Double? = nil) {
        _start = State(initialValue: startOffset.map { Date().addingTimeInterval(-$0) } ?? .distantPast)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { ctx in
            TerminalTranscript(elapsed: ctx.date.timeIntervalSince(start)) {
                start = Date()
                run += 1
            }
            .id(run)
        }
    }
}

/// TerminalTranscript is the demo at a point in time. The TimelineView
/// above it carries no animation, so each discrete step (the reply
/// starting, a command starting, the run finishing) animates here.
struct TerminalTranscript: View {
    let elapsed: Double
    let replay: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let schedule = TerminalSchedule(commands: terminalCommands, reply: terminalReply)

    var body: some View {
        let busy = elapsed < schedule.end
        let thinking = elapsed < TerminalSchedule.thinking
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) {
                MessageBubble(terminalQuestion, variant: .muted)
            }
            if !thinking {
                assistant(busy: busy).appearTransition()
            }
            Spacer(minLength: 0)
            if !busy {
                Button("Replay", action: replay)
                    .buttonStyle(.shadcn(.outline, size: .sm))
                    .transition(.opacity)
            }
        }
        .frame(width: 400, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: thinking)
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: busy)
    }

    private func assistant(busy: Bool) -> some View {
        let last = schedule.commands.count - 1
        let started = schedule.started(at: elapsed)
        let text = schedule.replyText(at: elapsed)
        return VStack(alignment: .leading, spacing: 16) {
            Trace {
                ForEach(started, id: \.self) { i in
                    TerminalLine(schedule.commands[i],
                                 visibleLines: schedule.lines(i, at: elapsed),
                                 running: schedule.running(i, at: elapsed),
                                 defaultOpen: busy ? nil : i == last)
                        .appearTransition()
                }
            }
            .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: started.count)
            if !text.isEmpty {
                StreamingReply(text: text, streaming: busy).appearTransition()
            }
        }
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: text.isEmpty)
    }
}

/// TerminalExitCode is the docs "Exit Code" example: a command that exits
/// non-zero is an error line, open to its output.
struct TerminalExitCode: View {
    private let vet = TerminalCommand(id: "vet", command: "go vet ./...",
                                      output: terminalVetOutput.components(separatedBy: "\n"),
                                      exitCode: 1)

    var body: some View {
        Trace {
            TraceLine("Ran go mod download", systemImage: "terminal")
            TerminalLine(vet, defaultOpen: true)
        }
        .frame(width: 400, alignment: .leading)
    }
}

/// StreamingReply is the agent's reply as it streams: plain text with a
/// caret that breathes after the last character until streaming stops.
/// With Reduce Motion the caret holds still.
private struct StreamingReply: View {
    var text: String
    var streaming: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !streaming)) { tl in
            label(caret: caretOpacity(tl.date))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func label(caret: Double) -> Text {
        guard streaming else { return Text(verbatim: text) }
        let mark = Text(verbatim: " ▍").foregroundStyle(theme.foreground.opacity(caret))
        return Text("\(Text(verbatim: text))\(mark)")
    }

    private func caretOpacity(_ date: Date) -> Double {
        if reduceMotion { return 0.7 }
        let t = date.timeIntervalSinceReferenceDate
        return 0.35 + 0.45 * (1 + cos(t * 2 * .pi)) / 2
    }
}

// MARK: - Previews

#Preview("Terminal") {
    TerminalDemo()
        .previewSurface(height: 480)
}

#Preview("Terminal · Running") {
    TerminalDemo(startOffset: 1.3)
        .previewSurface(height: 480)
}

#Preview("Terminal · Exit Code") {
    TerminalExitCode()
        .previewSurface(height: 240)
}
