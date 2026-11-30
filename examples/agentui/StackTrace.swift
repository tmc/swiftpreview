// StackTrace is the AI Elements failed tool call: an error Trace line
// titled with the error, opening into the full error, the frames in your
// own code as links, and the standard library and runtime frames folded
// into a collapsible line of their own.
//
// https://ui.shadcn.com/docs/ai-elements/base/stack-trace

import SwiftUI

// MARK: - Model

/// StackTraceFrame is one Go traceback frame: the function line and the
/// file:line under it.
struct StackTraceFrame: Identifiable {
    let function: String
    let file: String
    let line: Int

    var id: String { "\(function) \(file):\(line)" }

    /// isInternal reports whether the frame is in GOROOT: the runtime,
    /// testing or the standard library.
    var isInternal: Bool { file.hasPrefix("/usr/local/go/") }

    /// name is the function without its import path, as in (*User).UnmarshalJSON.
    var name: String {
        let base = function.split(separator: "/").last.map(String.init) ?? function
        guard let dot = base.firstIndex(of: ".") else { return base }
        return String(base[base.index(after: dot)...])
    }

    /// path is the file relative to the module root.
    var path: String {
        file.replacingOccurrences(of: "/Users/dev/src/cache/", with: "")
    }
}

/// StackTraceError is a Go panic: the message and its goroutine's frames.
struct StackTraceError {
    let message: String
    let frames: [StackTraceFrame]
}

private let stackTraceSeed = StackTraceError(
    message: "panic: runtime error: invalid memory address or nil pointer dereference",
    frames: [
        StackTraceFrame(function: "main.(*User).UnmarshalJSON",
                        file: "/Users/dev/src/cache/cmd/cachectl/seed.go", line: 27),
        StackTraceFrame(function: "encoding/json.(*decodeState).object",
                        file: "/usr/local/go/src/encoding/json/decode.go", line: 604),
        StackTraceFrame(function: "encoding/json.(*decodeState).value",
                        file: "/usr/local/go/src/encoding/json/decode.go", line: 374),
        StackTraceFrame(function: "encoding/json.(*decodeState).unmarshal",
                        file: "/usr/local/go/src/encoding/json/decode.go", line: 181),
        StackTraceFrame(function: "encoding/json.Unmarshal",
                        file: "/usr/local/go/src/encoding/json/decode.go", line: 108),
        StackTraceFrame(function: "main.seedUsers",
                        file: "/Users/dev/src/cache/cmd/cachectl/seed.go", line: 51),
    ])

private let stackTraceTest = StackTraceError(
    message: "panic: assignment to entry in nil map [recovered]",
    frames: [
        StackTraceFrame(function: "testing.tRunner.func1.2",
                        file: "/usr/local/go/src/testing/testing.go", line: 1734),
        StackTraceFrame(function: "testing.tRunner.func1",
                        file: "/usr/local/go/src/testing/testing.go", line: 1737),
        StackTraceFrame(function: "panic",
                        file: "/usr/local/go/src/runtime/panic.go", line: 787),
        StackTraceFrame(function: "example.com/cache/internal/lru.(*Cache).Add",
                        file: "/Users/dev/src/cache/internal/lru/lru.go", line: 42),
        StackTraceFrame(function: "example.com/cache/internal/lru.TestCacheAdd",
                        file: "/Users/dev/src/cache/internal/lru/lru_test.go", line: 18),
        StackTraceFrame(function: "testing.tRunner",
                        file: "/usr/local/go/src/testing/testing.go", line: 1792),
    ])

private let stackTraceQuestion = "Reset the dev cache and load the fixtures."
private let stackTraceReply = "The reset ran, but the seed panicked in UnmarshalJSON. One fixture has no profile, so u.Profile is nil when it reads the email."
private let stackTraceResetOutput = """
flushed 1,204 keys from redis://localhost:6379/2
applied migrations:
  0001_init.sql
  0002_add_ttl.sql
"""

/// stackTracePlain escapes markdown that TraceTitle would read in a frame,
/// such as the * in (*User).UnmarshalJSON.
private func stackTracePlain(_ s: String) -> String {
    var out = ""
    for ch in s {
        if "*_`[]".contains(ch) { out.append("\\") }
        out.append(ch)
    }
    return out
}

// MARK: - Views

/// StackTrace is the failed line, titled "Failed: <error>". Open, it
/// repeats the full error, links each frame in your own code, and folds
/// the GOROOT frames into one collapsible line.
struct StackTrace: View {
    let error: StackTraceError
    var title = "Failed"
    var systemImage = "terminal"
    var defaultOpen = true
    var frameworkOpen = false
    @Environment(\.theme) private var theme

    var body: some View {
        TraceCollapsible(defaultOpen: defaultOpen) {
            TraceLine(status: .error) {
                TraceIcon(systemImage)
                TraceTitle(stackTracePlain("\(title): \(error.message)"))
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                Text(error.message)
                    .font(.code(.xs))
                    .foregroundStyle(theme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                Trace {
                    let own = error.frames.filter { !$0.isInternal }
                    ForEach(Array(own.enumerated()), id: \.element.id) { i, frame in
                        StackTraceFrameLink(frame: frame).staggeredAppear(index: i)
                    }
                    StackTraceFrameworkFrames(frames: error.frames.filter(\.isInternal),
                                              defaultOpen: frameworkOpen)
                        .staggeredAppear(index: own.count)
                }
            }
        }
    }
}

/// StackTraceFrameLink is a frame in your own code, as a link to its line.
/// Under the pointer its text brightens and a muted fill fades in behind
/// it; pressing scales it down slightly.
struct StackTraceFrameLink: View {
    let frame: StackTraceFrame

    var body: some View {
        Button {} label: {
            TraceLine {
                TraceIcon("doc.text")
                TraceTitle(stackTracePlain("\(frame.name) in \(frame.path):\(frame.line)"))
                TraceIcon("arrow.up.right", trailing: true)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .hoverHighlight(radius: Theme.radiusSM)
            .padding(.horizontal, -4)
            .padding(.vertical, -2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .traceHoverable()
        .help("Open \(frame.path) at line \(frame.line)")
    }
}

/// StackTraceFrameworkFrames folds GOROOT frames into one line that opens
/// into the raw frames on a muted panel.
struct StackTraceFrameworkFrames: View {
    let frames: [StackTraceFrame]
    var defaultOpen = false

    var body: some View {
        TraceCollapsible(defaultOpen: defaultOpen) {
            TraceLine("\(frames.count) framework frames", systemImage: "square.stack.3d.up")
        } content: {
            StackTraceFramePanel(frames: frames)
        }
    }
}

/// StackTraceFramePanel lists raw frames in mono on a muted panel that
/// scrolls sideways rather than wrapping.
struct StackTraceFramePanel: View {
    let frames: [StackTraceFrame]
    var message: String?
    var highlightOwn = false
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                if let message {
                    Text(message)
                        .foregroundStyle(theme.destructive)
                        .padding(.bottom, 4)
                }
                ForEach(Array(frames.enumerated()), id: \.element.id) { i, frame in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: frame.function + "(...)")
                        Text(verbatim: "    \(frame.file):\(frame.line)")
                    }
                    .foregroundStyle(highlightOwn && !frame.isInternal ? theme.foreground : theme.mutedForeground)
                    .staggeredAppear(index: i)
                }
            }
            .font(.code(.xs))
            .lineSpacing(0)
            .fixedSize()
            .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(theme.muted))
    }
}

/// StackTraceBasic is the docs usage form: the error and every frame on
/// one muted panel, with your own frames in the foreground color.
struct StackTraceBasic: View {
    let error: StackTraceError

    var body: some View {
        TraceCollapsible(defaultOpen: true) {
            TraceLine(status: .error) {
                TraceIcon("xmark.circle")
                TraceTitle(stackTracePlain("Failed: \(error.message)"))
            }
        } content: {
            StackTraceFramePanel(frames: error.frames, message: error.message, highlightOwn: true)
        }
    }
}

// MARK: - Demo

/// StackTraceDemo is the docs demo: the agent resets the cache, then the
/// seed command panics and its stack trace opens. Replay restarts it.
/// A nil startOffset shows the finished transcript.
struct StackTraceDemo: View {
    @State private var start: Date
    @State private var run = 0

    init(startOffset: Double? = nil) {
        _start = State(initialValue: startOffset.map { Date().addingTimeInterval(-$0) } ?? .distantPast)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { ctx in
            StackTraceTranscript(elapsed: ctx.date.timeIntervalSince(start)) {
                start = Date()
                run += 1
            }
            .id(run)
        }
    }
}

/// StackTraceTranscript is the demo at a point in time. The TimelineView
/// above it carries no animation, so the discrete steps animate here:
/// each command appears, its running line crossfades into its result,
/// and the reply streams in with a caret.
struct StackTraceTranscript: View {
    static let thinking = 0.4
    static let resetTime = 0.9
    static let seedTime = 1.2
    static let replyStep = 0.012

    let elapsed: Double
    let replay: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var seedStart: Double { Self.thinking + Self.resetTime }
    private var toolsEnd: Double { seedStart + Self.seedTime }
    private var end: Double { toolsEnd + Double(stackTraceReply.count) * Self.replyStep }

    var body: some View {
        let busy = elapsed < end
        let thinking = elapsed < Self.thinking
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) {
                MessageBubble(stackTraceQuestion, variant: .muted)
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
        .frame(width: 420, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: thinking)
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: busy)
    }

    private func assistant(busy: Bool) -> some View {
        let n = Int((elapsed - toolsEnd) / Self.replyStep)
        let text = String(stackTraceReply.prefix(max(n, 0)))
        let seeding = elapsed >= seedStart
        return VStack(alignment: .leading, spacing: 16) {
            Trace {
                command("go run ./cmd/cachectl reset", done: seeding) {
                    TraceCollapsible {
                        TraceLine("Ran go run ./cmd/cachectl reset", systemImage: "terminal")
                    } content: {
                        CodeBlock(stackTraceResetOutput, size: .sm, wrap: true)
                    }
                }
                if seeding {
                    command("go run ./cmd/cachectl seed", done: elapsed >= toolsEnd) {
                        StackTrace(error: stackTraceSeed)
                    }
                    .appearTransition()
                }
            }
            .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: seeding)
            if !text.isEmpty {
                StreamingReply(text: text, streaming: busy).appearTransition()
            }
        }
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: text.isEmpty)
    }

    // command shows the running line until done, then crossfades it
    // into result in the same slot.
    private func command<Done: View>(_ cmd: String, done: Bool, @ViewBuilder result: () -> Done) -> some View {
        ZStack(alignment: .topLeading) {
            if done {
                result().appearTransition(from: .top, distance: 4)
            } else {
                StackTraceRunningLine(command: cmd).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: done)
    }
}

/// StackTraceRunningLine is a command in flight: a shimmering title and
/// a terminal glyph that pulses until the command returns.
struct StackTraceRunningLine: View {
    let command: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TraceLine(status: .running) {
            TraceIcon {
                Image(systemName: "terminal")
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            }
            TraceTitle("Running \(command)")
        }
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

#Preview("Stack Trace") {
    StackTraceDemo()
        .previewSurface(height: 400)
}

#Preview("Stack Trace · Running") {
    StackTraceDemo(startOffset: 0)
        .previewSurface(height: 240)
}

#Preview("Stack Trace · Frame Links") {
    StackTrace(error: stackTraceTest, systemImage: "xmark.circle", frameworkOpen: true)
        .frame(width: 420, alignment: .leading)
        .previewSurface(height: 360)
}

#Preview("Stack Trace · Usage") {
    StackTraceBasic(error: stackTraceTest)
        .frame(width: 420, alignment: .leading)
        .previewSurface(height: 320)
}
