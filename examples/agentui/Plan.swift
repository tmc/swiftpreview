import SwiftUI

// Plan is the list of steps the agent decides on before it starts. Each
// step is done, running or pending, and the title counts how many are
// done. The summary line shimmers while the plan streams.
//
// It is built from Trace and TraceCollapsible in Primitives.swift.

/// PlanStepState is where a plan step is.
enum PlanStepState { case pending, running, done }

/// PlanStep is one step of the plan.
struct PlanStep: Identifiable {
    var id: String { title }
    var title: String
}

/// PlanStepLine renders one step: a check when done, a dot while running
/// (with a shimmering title), an empty circle while pending. The icon
/// morphs between states and the check bounces once when a step finishes.
struct PlanStepLine: View {
    var step: PlanStep
    var state: PlanStepState

    var body: some View {
        TraceLine(status: status) {
            TraceIcon { PlanStepIcon(state: state) }
            TraceTitle(step.title)
        }
        .animation(Motion.tween, value: state)
    }

    private var status: TraceStatus? {
        switch state {
        case .pending: .pending
        case .running: .running
        case .done: nil
        }
    }

}

/// PlanStepIcon swaps the step's symbol with a replace effect, pulses
/// while running and bounces once when the step is done.
struct PlanStepIcon: View {
    var state: PlanStepState
    @State private var finished = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: symbol)
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.pulse, options: .repeating, isActive: state == .running && !reduceMotion)
            .symbolEffect(.bounce, options: .speed(1.2), value: finished)
            .onChange(of: state) { _, s in
                if s == .done && !reduceMotion { finished += 1 }
            }
    }

    private var symbol: String {
        switch state {
        case .pending: "circle"
        case .running: "smallcircle.filled.circle"
        case .done: "checkmark.circle"
        }
    }
}

/// Plan is the summary line, "Plan: …" with "N of M done", over the steps.
/// An action, such as Approve, sits next to the trigger, not inside it.
struct Plan<Action: View>: View {
    var title: String
    var steps: [PlanStep]
    var states: [PlanStepState]
    var details: String? = nil
    var streaming = false
    var defaultOpen = true
    var action: Action

    init(title: String, steps: [PlanStep], states: [PlanStepState], details: String? = nil,
         streaming: Bool = false, defaultOpen: Bool = true,
         @ViewBuilder action: () -> Action) {
        self.title = title
        self.steps = steps
        self.states = states
        self.details = details
        self.streaming = streaming
        self.defaultOpen = defaultOpen
        self.action = action()
    }

    var body: some View {
        Trace {
            TraceCollapsible(defaultOpen: defaultOpen) {
                TraceLine(status: streaming ? .running : nil) {
                    TraceIcon("point.topleft.down.curvedto.point.bottomright.up")
                    TraceTitle(title)
                    TraceDescription("\(doneCount) of \(steps.count) done")
                        .numericRoll(doneCount)
                }
            } content: {
                VStack(alignment: .leading, spacing: 10) {
                    if let details {
                        Text(AttributedString.inlineMarkdown(details))
                            .fixedSize(horizontal: false, vertical: true)
                            .staggeredAppear(index: 0)
                    }
                    Trace {
                        ForEach(Array(steps.enumerated()), id: \.offset) { item in
                            PlanStepLine(step: item.element, state: state(item.offset))
                                .staggeredAppear(index: item.offset + (details == nil ? 0 : 1))
                        }
                    }
                }
            }
            .overlay(alignment: .topTrailing) { action }
            .animation(Motion.snappy, value: doneCount)
        }
    }

    private var doneCount: Int { states.filter { $0 == .done }.count }

    private func state(_ i: Int) -> PlanStepState {
        i < states.count ? states[i] : .pending
    }
}

extension Plan where Action == EmptyView {
    init(title: String, steps: [PlanStep], states: [PlanStepState], details: String? = nil,
         streaming: Bool = false, defaultOpen: Bool = true) {
        self.init(title: title, steps: steps, states: states, details: details,
                  streaming: streaming, defaultOpen: defaultOpen) { EmptyView() }
    }
}

/// PlanChat frames a plan between a user prompt and the reply.
/// While streaming, the reply's newest word fades in behind a soft caret.
struct PlanChat<Content: View>: View {
    var prompt: String
    var answer: String
    var streaming: Bool
    var plan: Content
    @Environment(\.theme) private var theme

    init(prompt: String, answer: String, streaming: Bool = false, @ViewBuilder plan: () -> Content) {
        self.prompt = prompt
        self.answer = answer
        self.streaming = streaming
        self.plan = plan()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) {
                MessageBubble(prompt, variant: .secondary)
            }
            plan
            if !answer.isEmpty {
                PlanStreamingText(markdown: answer, streaming: streaming)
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

/// PlanStreamingText is inline markdown that, while streaming, draws its
/// last word faded and ends in a softly pulsing caret, so new words seem
/// to fade in. Under Reduce Motion the caret holds still.
struct PlanStreamingText: View {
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
            Text(AttributedString.inlineMarkdown(markdown)).transition(.identity)
        }
    }

    private func text(caret: Double) -> Text {
        let split = markdown.lastIndex(of: " ")
        let head = split.map { String(markdown[...$0]) } ?? ""
        let tail = split.map { String(markdown[markdown.index(after: $0)...]) } ?? markdown
        let fresh = Text(AttributedString.inlineMarkdown(tail)).foregroundStyle(.secondary)
        let mark = Text("\u{258F}").foregroundStyle(theme.mutedForeground.opacity(caret))
        return Text("\(Text(AttributedString.inlineMarkdown(head)))\(fresh)\(mark)")
    }

    private func caretOpacity(_ d: Date) -> Double {
        let t = d.timeIntervalSinceReferenceDate
        return 0.35 + 0.65 * (0.5 + 0.5 * cos(t * 2 * .pi / 1.1))
    }
}

// MARK: - Demo content

private let baseUISteps = [
    PlanStep(title: "Install `@base-ui/react`"),
    PlanStep(title: "Replace the Radix imports"),
    PlanStep(title: "Rename `asChild` to `render`"),
    PlanStep(title: "Run the type checker"),
]

private let darkModeSteps = [
    PlanStep(title: "Add a dark variant to the theme tokens"),
    PlanStep(title: "Read the theme from a cookie on the server"),
    PlanStep(title: "Add a toggle to the settings page"),
    PlanStep(title: "Check contrast on the charts"),
]

private let poolSteps = [
    PlanStep(title: "Reproduce the race with `go test -race -count=50 ./internal/pool`"),
    PlanStep(title: "Replace the `p.free` slice with an `atomic.Pointer` free list"),
    PlanStep(title: "Drop the mutex from `Pool.Get` and `Pool.Put`"),
    PlanStep(title: "Add `BenchmarkPoolGetParallel`"),
    PlanStep(title: "Run `go test -race ./...` and `go vet ./...`"),
]

/// PlanStream plays a plan: the steps run one after another while the
/// summary shimmers, then the reply streams in. Replay restarts it.
struct PlanStream: View {
    var prompt: String
    var title: String
    var steps: [PlanStep]
    var answer: String
    var loop: Double? = nil
    var autoplay = true
    @State private var start = Date()
    @State private var run = 0
    @State private var played = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let stepTime = 0.9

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

    private func elapsed(_ t: Double) -> Double {
        if !autoplay && !played { return .infinity }
        if let loop { return t.truncatingRemainder(dividingBy: loop) }
        return t
    }

    private func frame(at t: Double, cycle: Int) -> some View {
        let end = Double(steps.count) * stepTime
        let a = t.isFinite ? min(max((t - end - 0.3) / 1.2, 0), 1) : 1
        return PlanChat(prompt: prompt, answer: prefix(answer, a), streaming: a > 0 && a < 1) {
            Plan(title: title, steps: steps, states: states(at: t), streaming: t < end)
                .id(run * 1000 + cycle)
                .transition(.opacity)
        }
        .animation(Motion.smooth, value: run * 1000 + cycle)
    }

    private func states(at t: Double) -> [PlanStepState] {
        if !t.isFinite { return steps.map { _ in .done } }
        return steps.indices.map { i in
            let s = Double(i) * stepTime
            return t < s ? .pending : t < s + stepTime ? .running : .done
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

/// PlanApproval shows a proposed plan with Approve and Revise actions next
/// to its trigger. Approving starts the first step.
struct PlanApproval: View {
    @State private var approved = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlanChat(prompt: "Fix the data race in `internal/pool` without a mutex.",
                 answer: approved ? "" : "Here is the plan. Approve it and I will start with the race reproduction.") {
            Plan(title: "Plan: lock-free pool", steps: poolSteps,
                 states: approved ? [.running] : [], streaming: approved) {
                if !approved {
                    HStack(spacing: 6) {
                        Button("Revise") {}
                            .buttonStyle(.shadcn(.outline, size: .xs))
                        Button("Approve") { withMotion(Motion.smooth) { approved = true } }
                            .buttonStyle(.shadcn(.default, size: .xs))
                    }
                    .offset(y: -4)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
                }
            }
        }
    }
}

// MARK: - Previews

#Preview("Plan") {
    PlanStream(prompt: "Migrate the dialog components to Base UI.",
               title: "Plan: migrate to Base UI", steps: baseUISteps,
               answer: "Migrated `Dialog` and `AlertDialog`. The type checker passes.",
               autoplay: false)
        .previewSurface(height: 340)
}

#Preview("Plan · Streaming") {
    PlanStream(prompt: "Fix the data race in `internal/pool` without a mutex.",
               title: "Plan: lock-free pool", steps: poolSteps,
               answer: "The free list is an `atomic.Pointer` now. `go test -race ./...` passes 50 runs, and `BenchmarkPoolGetParallel` is 3.1x faster.",
               loop: 8)
        .previewSurface(height: 360)
}

#Preview("Plan · Details") {
    Plan(title: "Plan: add dark mode", steps: darkModeSteps, states: [.done],
         details: "Store the theme in a cookie so the server renders the right one and the page does not flash on load.")
        .previewSurface(height: 240)
}

#Preview("Plan · Approval") {
    PlanApproval()
        .previewSurface(height: 300)
}

#Preview("Plan · Collapsed") {
    PlanChat(prompt: "Migrate the dialog components to Base UI.",
             answer: "Migrated `Dialog` and `AlertDialog`. The type checker passes.") {
        Plan(title: "Plan: migrate to Base UI", steps: baseUISteps,
             states: [.done, .done, .done, .done], defaultOpen: false)
    }
    .previewSurface(height: 240)
}
