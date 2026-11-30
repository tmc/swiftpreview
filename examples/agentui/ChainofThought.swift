import SwiftUI

// Chain of Thought is a summary line, like "Researched in 3 steps", that
// expands into the steps an agent took. Each step is a TraceLine whose
// title is written in the tense of its status.
//
// It is built from Trace, TraceCollapsible, CodeBlock and Badge in
// Primitives.swift.

/// ChainOfThoughtStep is one tool call shown as a step.
struct ChainOfThoughtStep: Identifiable {
    enum Detail {
        case none
        case log(String)
        case sources([String])
        case link
    }

    var id: String { done }
    var running: String
    var done: String
    var failed: String? = nil
    var systemImage: String
    var description: String? = nil
    var detail: Detail = .none
}

/// ChainOfThoughtState is where a step is: not started, running, done, or failed.
enum ChainOfThoughtState { case pending, running, done, error }

/// ChainOfThoughtStepLine renders one step. Steps with output (a log or
/// search results) grow open into it once they are done; the icon, title
/// and color tween as the step moves between states.
struct ChainOfThoughtStepLine: View {
    var step: ChainOfThoughtStep
    var state: ChainOfThoughtState
    var isOpen: Binding<Bool>? = nil
    @State private var localOpen = true

    var body: some View {
        Group {
            if hasContent {
                // One structure for every state, so the output grows in
                // (HeightCollapse) rather than popping when the step ends.
                TraceCollapsible(isOpen: openBinding) {
                    line
                } content: {
                    ChainOfThoughtDetail(detail: step.detail)
                }
            } else if state == .done, case .link = step.detail {
                Button {} label: { line }
                    .buttonStyle(.pressable)
                    .traceHoverable()
            } else {
                line
            }
        }
        .animation(Motion.tween, value: state)
    }

    private var openBinding: Binding<Bool> {
        Binding(get: { state == .done && (isOpen?.wrappedValue ?? localOpen) },
                set: { v in if let isOpen { isOpen.wrappedValue = v } else { localOpen = v } })
    }

    private var hasContent: Bool {
        switch step.detail {
        case .log, .sources: true
        case .none, .link: false
        }
    }

    private var line: some View {
        TraceLine(status: status) {
            TraceIcon {
                ChainOfThoughtIcon(running: state == .running,
                                   systemImage: state == .error ? "exclamationmark.circle" : step.systemImage,
                                   failed: state == .error)
            }
            TraceTitle(title)
                .contentTransition(.opacity)
            if state == .done, let d = step.description {
                TraceDescription(d).transition(.opacity)
            }
            if state == .done, case .link = step.detail {
                TraceIcon("arrow.up.right", trailing: true).transition(.opacity)
            }
        }
    }

    private var status: TraceStatus? {
        switch state {
        case .pending: .pending
        case .running: .running
        case .error: .error
        case .done: nil
        }
    }

    private var title: String {
        switch state {
        case .running, .pending: step.running
        case .error: step.failed ?? step.done
        case .done: step.done
        }
    }
}

/// ChainOfThoughtIcon swaps the spinner for the step's symbol (scale and
/// fade), morphs between symbols, and bounces once when a step succeeds.
struct ChainOfThoughtIcon: View {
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
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: systemImage)
        .onChange(of: running) { _, r in
            if !r && !failed && !reduceMotion { finished += 1 }
        }
    }
}

/// ChainOfThoughtDetail is a step's output: a log or result hostnames.
struct ChainOfThoughtDetail: View {
    var detail: ChainOfThoughtStep.Detail

    var body: some View {
        switch detail {
        case .log(let text):
            CodeBlock(text, size: .sm)
        case .sources(let hosts):
            ChainOfThoughtSources(hosts: hosts)
        case .none, .link:
            EmptyView()
        }
    }
}

/// ChainOfThoughtSources shows one secondary badge per result hostname.
struct ChainOfThoughtSources: View {
    var hosts: [String]

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(hosts.enumerated()), id: \.element) { i, host in
                Badge(host, variant: .secondary)
                    .staggeredAppear(index: i)
            }
        }
    }
}

/// ChainOfThought is the summary line and its steps. The summary opens
/// while steps run and follows the person's choice once they toggle it.
struct ChainOfThought: View {
    var steps: [ChainOfThoughtStep]
    var states: [ChainOfThoughtState]
    var verb = "Researched"
    var runningVerb = "Researching"
    var defaultOpen: Bool? = nil
    /// active overrides whether the agent is still researching. Between
    /// steps no step runs, but the summary should keep running until the
    /// reply starts.
    var active: Bool? = nil
    @State private var open: Bool?
    // stepOpen holds each step's open state here, not in the step, so
    // steps keep it while the summary is closed (keepMounted).
    @State private var stepOpen: [String: Bool] = [:]

    var body: some View {
        Trace {
            TraceCollapsible(isOpen: openBinding) {
                TraceLine(status: summaryStatus) {
                    TraceIcon {
                        ChainOfThoughtIcon(running: running,
                                           systemImage: failed ? "exclamationmark.circle" : "checkmark.circle",
                                           failed: failed)
                    }
                    TraceTitle(running ? runningVerb : "\(verb) in \(visible.count) steps")
                        .numericRoll(visible.count)
                }
            } content: {
                Trace {
                    ForEach(visible, id: \.offset) { item in
                        ChainOfThoughtStepLine(step: item.element, state: states[item.offset],
                                               isOpen: stepBinding(item.element.id))
                            .appearTransition()
                    }
                }
                .animation(Motion.gentle, value: visible.count)
            }
        }
        .animation(Motion.tween, value: running)
    }

    private var visible: [(offset: Int, element: ChainOfThoughtStep)] {
        Array(steps.enumerated()).filter { $0.offset < states.count }
    }

    private var running: Bool { active ?? states.contains(.running) }
    private var failed: Bool { states.contains(.error) }

    private var summaryStatus: TraceStatus? {
        running ? .running : failed ? .error : nil
    }

    private func stepBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { stepOpen[id] ?? true }, set: { stepOpen[id] = $0 })
    }

    private var openBinding: Binding<Bool> {
        Binding(get: { open ?? defaultOpen ?? running }, set: { open = $0 })
    }
}

/// ChainOfThoughtChat frames the steps between a user prompt and the answer.
struct ChainOfThoughtChat<Steps: View>: View {
    var prompt: String
    var answer: String
    var streaming: Bool
    var steps: Steps
    @Environment(\.theme) private var theme

    init(prompt: String, answer: String, streaming: Bool = false, @ViewBuilder steps: () -> Steps) {
        self.prompt = prompt
        self.answer = answer
        self.streaming = streaming
        self.steps = steps()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) {
                MessageBubble(prompt, variant: .secondary)
            }
            steps
            if !answer.isEmpty {
                ChainOfThoughtStreamingText(markdown: answer, streaming: streaming)
                    .lineSpacing(3)
                    .foregroundStyle(theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .appearTransition()
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(Motion.gentle, value: answer.isEmpty)
    }
}

/// ChainOfThoughtStreamingText is inline markdown that, while streaming, draws its
/// last word faded and ends in a softly pulsing caret, so new words seem
/// to fade in. Under Reduce Motion the caret holds still.
struct ChainOfThoughtStreamingText: View {
    var markdown: String
    var streaming: Bool
    var size: TextSize = .sm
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
            Text(AttributedString.inlineMarkdown(markdown, size: size)).transition(.identity)
        }
    }

    private func text(caret: Double) -> Text {
        let split = markdown.lastIndex(where: { $0 == " " || $0 == "\n" })
        let head = split.map { String(markdown[...$0]) } ?? ""
        let tail = split.map { String(markdown[markdown.index(after: $0)...]) } ?? markdown
        let fresh = Text(AttributedString.inlineMarkdown(tail, size: size)).foregroundStyle(.secondary)
        let mark = Text("\u{258F}").foregroundStyle(theme.mutedForeground.opacity(caret))
        return Text("\(Text(AttributedString.inlineMarkdown(head, size: size)))\(fresh)\(mark)")
    }

    private func caretOpacity(_ d: Date) -> Double {
        let t = d.timeIntervalSinceReferenceDate
        return 0.35 + 0.65 * (0.5 + 0.5 * cos(t * 2 * .pi / 1.1))
    }
}

// MARK: - Demo content

private let deployPrompt = "Why is the checkout deploy so slow?"

private let deployLog = """
install    41s
compile    38s
images   3m 52s
"""

private let deploySteps: [ChainOfThoughtStep] = [
    ChainOfThoughtStep(running: "Reading the build log for `dpl_8Kx2`",
                       done: "Read the build log for `dpl_8Kx2`",
                       systemImage: "doc.text", detail: .log(deployLog)),
    ChainOfThoughtStep(running: "Searching the web for next.js image cache key",
                       done: "Searched the web for next.js image cache key",
                       systemImage: "globe",
                       detail: .sources(["nextjs.org", "github.com", "vercel.com"])),
    ChainOfThoughtStep(running: "Searching the code for `cacheKey`",
                       done: "Searched the code for `cacheKey`",
                       systemImage: "magnifyingglass", description: "3 results"),
]

private let deployAnswer = "Image optimization takes almost four minutes because its cache key includes the commit hash. Key it on the image directory instead."

private let raceSteps: [ChainOfThoughtStep] = [
    ChainOfThoughtStep(running: "Searching for `p.free`", done: "Searched for `p.free`",
                       systemImage: "magnifyingglass", description: "8 results"),
    ChainOfThoughtStep(running: "Reading the `sync/atomic` docs", done: "Read the `sync/atomic` docs",
                       systemImage: "book", detail: .link),
    ChainOfThoughtStep(running: "Running `go vet ./...`", done: "Ran `go vet ./...`",
                       failed: "Failed to run `go vet ./...`", systemImage: "terminal"),
    ChainOfThoughtStep(running: "Running `go test -race ./internal/pool`",
                       done: "Ran `go test -race ./internal/pool`", systemImage: "terminal"),
    ChainOfThoughtStep(running: "Editing `internal/pool/pool.go`", done: "Edited `internal/pool/pool.go`",
                       systemImage: "pencil", description: "+4 −1"),
]

/// ChainOfThoughtStream plays the demo: steps start one at a time, each
/// running then done, then the summary closes into "Researched in N steps"
/// and the answer streams in. Replay restarts it.
struct ChainOfThoughtStream: View {
    var prompt: String
    var steps: [ChainOfThoughtStep]
    var answer: String
    var loop: Double? = nil
    var autoplay = true
    @State private var start = Date()
    @State private var run = 0
    @State private var played = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let stepTime = 1.2

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.animation) { ctx in
                let raw = ctx.date.timeIntervalSince(start)
                frame(at: elapsed(raw), cycle: loop.map { Int(raw / $0) } ?? 0)
            }
            Spacer(minLength: 12)
            HStack {
                Spacer()
                Button {
                    withMotion(Motion.smooth) {
                        start = Date()
                        run += 1
                        played = true
                    }
                } label: {
                    Label {
                        Text("Replay")
                    } icon: {
                        Image(systemName: "arrow.counterclockwise")
                            .symbolEffect(.rotate.counterClockwise, options: .speed(2), value: reduceMotion ? 0 : run)
                    }
                }
                .buttonStyle(.shadcn(.ghost, size: .sm))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var settled: Bool { !autoplay && !played }

    private func elapsed(_ t: Double) -> Double {
        if settled { return .infinity }
        if let loop { return t.truncatingRemainder(dividingBy: loop) }
        return t
    }

    private func frame(at t: Double, cycle: Int) -> some View {
        let done = Double(steps.count) * stepTime
        let a = min(max((t - done - 0.3) / 1.4, 0), 1)
        return ChainOfThoughtChat(prompt: prompt, answer: prefix(answer, a), streaming: a > 0 && a < 1) {
            ChainOfThought(steps: steps, states: states(at: t),
                           defaultOpen: settled ? true : nil, active: t < done)
                .id(run * 1000 + cycle)
                .transition(.opacity)
        }
        .animation(Motion.smooth, value: run * 1000 + cycle)
    }

    private func states(at t: Double) -> [ChainOfThoughtState] {
        if !t.isFinite { return steps.map { _ in .done } }
        // The first step starts at once, so the summary is running (and
        // open) from the first frame rather than flipping open.
        let t = max(t, 0)
        let started = min(Int(t / stepTime) + 1, steps.count)
        return (0..<started).map { i in
            t < Double(i + 1) * stepTime - 0.3 ? .running : .done
        }
    }

    private func prefix(_ s: String, _ f: Double) -> String {
        if f >= 1 { return s }
        if f <= 0 { return "" }
        let p = s.prefix(Int(Double(s.count) * f))
        guard let space = p.lastIndex(of: " ") else { return "" }
        return balanced(String(p[..<space]))
    }

    // balanced drops an unclosed `code span so a half-streamed span
    // does not show a stray backtick.
    private func balanced(_ s: String) -> String {
        guard s.filter({ $0 == "`" }).count % 2 == 1, let i = s.lastIndex(of: "`") else { return s }
        return String(s[..<i])
    }
}

// MARK: - Previews

#Preview("Chain of Thought") {
    ChainOfThoughtStream(prompt: deployPrompt, steps: deploySteps,
                         answer: deployAnswer, autoplay: false)
        .previewSurface(height: 400)
}

#Preview("Chain of Thought · Researching") {
    ChainOfThoughtStream(prompt: deployPrompt, steps: deploySteps,
                         answer: deployAnswer, loop: 8)
        .previewSurface(height: 400)
}

#Preview("Chain of Thought · Steps") {
    ChainOfThoughtChat(prompt: "Why does `TestPoolGet` fail under `-race`?", answer: "") {
        ChainOfThought(steps: raceSteps, states: [.done, .done, .error, .running, .pending])
    }
    .previewSurface(height: 300)
}

#Preview("Chain of Thought · Error") {
    ChainOfThoughtChat(prompt: "Why does `TestPoolGet` fail under `-race`?",
                       answer: "`go vet` could not load `./internal/pool`: `pool_test.go` imports `example.com/cache/testutil`, which is missing from `go.mod`. Run `go mod tidy`, then I can rerun the race test.") {
        ChainOfThought(steps: Array(raceSteps.prefix(3)), states: [.done, .done, .error],
                       verb: "Investigated", defaultOpen: true)
    }
    .previewSurface(height: 300)
}

#Preview("Chain of Thought · Collapsed") {
    ChainOfThoughtChat(prompt: deployPrompt, answer: deployAnswer) {
        ChainOfThought(steps: deploySteps, states: [.done, .done, .done])
    }
    .previewSurface(height: 240)
}
