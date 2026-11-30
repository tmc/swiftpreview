// Subagent is the AI Elements Subagent: one line for work the agent hands
// to a subagent, like "Ran the research agent". It opens to show the tool
// calls the subagent made, in a nested Trace, and what it found.
//
// See https://ui.shadcn.com/docs/ai-elements/base/subagent.

import SwiftUI

/// SubagentCall is one tool call the subagent made.
struct SubagentCall: Identifiable {
    var id: String { command }
    var command: String
    var status: TraceStatus?
    var duration: String?
    var error: String?

    var title: String {
        switch status {
        case .running: "Running `\(command)`"
        case .error: "Failed to run `\(command)`"
        default: "Ran `\(command)`"
        }
    }
}

/// SubagentRun is one subagent run and what it has done so far.
struct SubagentRun {
    var name: String
    var status: TraceStatus?
    var calls: [SubagentCall]
    var result: String?
    var task: String?
    var model: String?
    var tools: [String] = []
    var duration: String?

    var title: String {
        switch status {
        case .running: "Running the \(name)"
        case .error: "Failed to run the \(name)"
        default: "Ran the \(name)"
        }
    }
}

/// SubagentStatusIcon is a check when done, a spinner while running and
/// a cross on error. The spinner swaps for the result with a scale and
/// fade, and the check bounces once when a run finishes.
struct SubagentStatusIcon: View {
    var status: TraceStatus?
    @State private var finishes = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TraceIcon {
            ZStack {
                if status == .running {
                    Spinner(size: 13).transition(Motion.swap(reduceMotion: reduceMotion))
                } else {
                    Image(systemName: status == .error ? "xmark.circle" : "checkmark.circle")
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        .symbolEffect(.bounce, value: finishes)
                        .transition(Motion.swap(reduceMotion: reduceMotion))
                }
            }
            .animation(Motion.snappy, value: status)
        }
        .onChange(of: status) { old, new in
            if old == .running && new == nil && !reduceMotion { finishes += 1 }
        }
    }
}

/// SubagentCallLine is one nested tool call.
struct SubagentCallLine: View {
    var call: SubagentCall
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TraceLine(status: call.status) {
            SubagentStatusIcon(status: call.status)
            TraceTitle(call.title)
            if let d = call.error ?? call.duration { TraceDescription(d).transition(.opacity) }
        }
        .traceHoverable()
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: call.status)
    }
}

/// SubagentView is the run line. It stays open while the subagent runs.
struct SubagentView: View {
    var run: SubagentRun
    var defaultOpen = false
    @State private var open: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme

    var body: some View {
        let running = run.status == .running
        TraceCollapsible(isOpen: Binding(get: { open ?? (running || defaultOpen) }, set: { open = $0 })) {
            TraceLine(status: run.status) {
                SubagentStatusIcon(status: run.status)
                TraceTitle(run.title)
                if let d = run.duration { TraceDescription(d).transition(.opacity) }
            }
            .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: run.status)
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if run.model != nil || !run.tools.isEmpty { badges }
                if let task = run.task {
                    Text(AttributedString.inlineMarkdown(task))
                        .foregroundStyle(theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Trace {
                    ForEach(Array(run.calls.enumerated()), id: \.element.id) { i, call in
                        SubagentCallLine(call: call).staggeredAppear(index: i)
                    }
                }
                if let result = run.result {
                    Text(AttributedString.inlineMarkdown(result))
                        .fixedSize(horizontal: false, vertical: true)
                        .appearTransition()
                }
            }
        }
    }

    private var badges: some View {
        HStack(spacing: 6) {
            if let model = run.model {
                Badge(model, systemImage: "cpu", variant: .secondary).staggeredAppear(index: 0)
            }
            ForEach(Array(run.tools.enumerated()), id: \.element) { i, tool in
                Badge(tool, systemImage: "wrench", variant: .outline).staggeredAppear(index: i + 1)
            }
        }
    }
}

// MARK: - Demo content

private let researchCalls = [
    SubagentCall(command: "go test -count=1 ./...", duration: "3m41s"),
    SubagentCall(command: "grep -rn \"postgres.Run\" --include=*_test.go internal", duration: "0.1s"),
    SubagentCall(command: "sed -n 31,44p internal/store/migrate_test.go", duration: "0.1s"),
]

private let researchResult = "`internal/store` takes 3m12s of it. `TestStoreMigrate` starts a new Postgres container in each of its 38 subtests, and none of them call `t.Parallel()`."

private let researchReply = "CI is slow because `TestStoreMigrate` starts a fresh Postgres container for each of its 38 subtests. Start one container in `TestMain` and give each subtest its own schema; locally that takes `internal/store` from 3m12s to 19s."

private let researchPrompt = "Why does `go test ./...` take almost four minutes in CI?"

/// subagentScript returns the run after n tool calls have finished.
private func subagentScript(_ n: Int) -> SubagentRun {
    var calls = Array(researchCalls.prefix(n))
    if n < researchCalls.count {
        var next = researchCalls[n]
        next.status = .running
        next.duration = nil
        calls.append(next)
    }
    let done = n >= researchCalls.count
    return SubagentRun(name: "research subagent", status: done ? nil : .running, calls: calls,
                       result: done ? researchResult : nil)
}

/// SubagentChat lays out a user prompt, the subagent run and the reply.
struct SubagentChat<Content: View>: View {
    var prompt: String
    var reply: String?
    let content: Content
    @Environment(\.theme) private var theme

    init(prompt: String, reply: String?, @ViewBuilder content: () -> Content) {
        self.prompt = prompt
        self.reply = reply
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) { MessageBubble(prompt, variant: .secondary) }
            content
            if let reply {
                Text(AttributedString.inlineMarkdown(reply))
                    .lineSpacing(3)
                    .foregroundStyle(theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                    .appearTransition()
            }
        }
    }
}

/// SubagentDemo replays the subagent streaming its tool calls.
struct SubagentDemo: View {
    @State private var step = researchCalls.count
    @State private var player: Task<Void, Never>?

    var body: some View {
        let done = step >= researchCalls.count
        VStack(alignment: .leading, spacing: 16) {
            SubagentChat(prompt: researchPrompt, reply: done ? researchReply : nil) {
                Trace { SubagentView(run: subagentScript(step), defaultOpen: true) }
            }
            Spacer(minLength: 0)
            Separator()
            HStack {
                Spacer()
                Button(action: replay) {
                    Label("Replay", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.shadcn(.outline, size: .sm))
            }
        }
    }

    private func replay() {
        player?.cancel()
        withMotion(Motion.smooth) { step = 0 }
        player = Task {
            for i in 1...researchCalls.count {
                try? await Task.sleep(for: .milliseconds(1100))
                if Task.isCancelled { return }
                withMotion(Motion.smooth) { step = i }
            }
        }
    }
}

// MARK: - Previews

private let detailedRun = SubagentRun(
    name: "research subagent", status: nil, calls: Array(researchCalls.prefix(2)),
    result: "The slow package is `internal/store`: one Postgres container per subtest.",
    task: "Find out why `go test ./...` takes almost four minutes in CI.",
    model: "anthropic/claude-sonnet-4.5", tools: ["runCommand", "readFile"], duration: "48s")

private let failedRun = SubagentRun(
    name: "research subagent", status: .error,
    calls: [
        researchCalls[1],
        SubagentCall(command: "go test -count=1 ./internal/store", status: .error,
                     error: "context deadline exceeded"),
    ],
    result: "The subagent hit its 2 minute limit while the store tests were still running.",
    duration: "2m0s")

#Preview("Subagent") {
    SubagentDemo()
        .previewSurface(height: 380)
}

#Preview("Subagent · Running") {
    SubagentChat(prompt: researchPrompt, reply: nil) {
        Trace { SubagentView(run: subagentScript(1)) }
    }
    .previewSurface(height: 240)
}

#Preview("Subagent · Details") {
    Trace { SubagentView(run: detailedRun, defaultOpen: true) }
        .previewSurface(height: 240)
}

#Preview("Subagent · Error") {
    Trace { SubagentView(run: failedRun, defaultOpen: true) }
        .previewSurface(height: 240)
}

#Preview("Subagent · Collapsed") {
    SubagentChat(prompt: researchPrompt, reply: researchReply) {
        Trace { SubagentView(run: subagentScript(researchCalls.count)) }
    }
    .previewSurface(height: 240)
}
