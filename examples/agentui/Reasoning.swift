import SwiftUI

// Reasoning is a trace line for the agent's thinking. It reads "Thinking"
// and opens while the model thinks, then reads "Thought" and closes when
// it is done. If the person opens or closes it, their choice wins.
//
// It is built from Trace and TraceCollapsible in Primitives.swift.

/// ReasoningLine renders one reasoning part. It is a plain TraceLine until
/// text arrives, then a TraceCollapsible that follows "open ?? running".
struct ReasoningLine: View {
    var text: String
    var running: Bool
    var title: String = "Thought"
    var duration: String? = nil
    var defaultOpen: Bool? = nil
    @State private var open: Bool?

    var body: some View {
        if text.isEmpty {
            line
        } else {
            TraceCollapsible(isOpen: openBinding) {
                line
            } content: {
                ReasoningText(text: text)
            }
        }
    }

    private var openBinding: Binding<Bool> {
        Binding(get: { open ?? defaultOpen ?? running }, set: { open = $0 })
    }

    private var line: some View {
        TraceLine(status: running ? .running : nil) {
            TraceIcon {
                if running {
                    Spinner(size: 14)
                } else {
                    Image(systemName: "checkmark.circle")
                }
            }
            TraceTitle(running ? "Thinking" : title)
            if let duration, !running {
                TraceDescription(duration)
            }
        }
    }
}

/// ReasoningText lays out reasoning paragraphs, like whitespace-pre-wrap.
struct ReasoningText: View {
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, p in
                Text(AttributedString.inlineMarkdown(p))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .textSelection(.enabled)
    }

    private var paragraphs: [String] {
        text.components(separatedBy: "\n\n")
    }
}

/// ReasoningChat is the demo frame: a user prompt, the reasoning trace,
/// and the assistant's answer.
struct ReasoningChat<Steps: View>: View {
    var prompt: String
    var answer: String
    var trace: Steps
    @Environment(\.theme) private var theme

    init(prompt: String, answer: String, @ViewBuilder trace: () -> Steps) {
        self.prompt = prompt
        self.answer = answer
        self.trace = trace()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) {
                MessageBubble(prompt, variant: .secondary)
            }
            trace
            if !answer.isEmpty {
                Text(AttributedString.inlineMarkdown(answer))
                    .lineSpacing(3)
                    .foregroundStyle(theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

// MARK: - Demo content

private let deployPrompt = "Why is the checkout deploy so slow?"

private let deployReasoning = """
The deploy log has three phases. Install takes 38s and `next build` takes 52s, both normal for this repo.

Image optimization takes 3m 50s. It reruns on every deploy because its cache key includes the commit hash, so the cache never hits.
"""

private let deployAnswer = "Image optimization is the bottleneck. Key its cache on the lockfile and the image directory instead of the commit hash, and the deploy should take under two minutes."

private let racePrompt = "Why does `TestPoolGet` fail under `-race`?"

private let raceReasoning = """
`Pool.Get` reads `p.free` without holding `p.mu`, while `Pool.Put` appends to it under the lock. Two goroutines in `TestPoolGet` hit both paths at once.

The race detector flags the slice header read in `pool.go:41`. Taking the lock in `Get` is the smallest fix; an `atomic.Pointer` free list would avoid the lock but changes `Put` too.
"""

private let raceAnswer = "`Get` reads `p.free` without the mutex. Take `p.mu` in `Get` before reading the free list, then rerun `go test -race ./internal/pool`."

private let poolReasoning = """
The encoder grabs a `bytes.Buffer` per request and drops it after `Flush`. `sync.Pool` is safe for concurrent `Get` and `Put`, so sharing it across handlers is fine.

The risk is retention: a 4 MB export response would stay in the pool. Dropping buffers over 64 KB in `Put` keeps the pool small.
"""

/// ReasoningStream plays a reasoning part from the moment it appears:
/// a beat of "Thinking" with no text, streamed text, then "Thought",
/// then the answer streaming in. Replay restarts it.
private struct ReasoningStream: View {
    var prompt: String
    var reasoning: String
    var answer: String
    var seconds: Int
    var loop: Double? = nil
    var autoplay = true
    @State private var start = Date()
    @State private var run = 0
    @State private var played = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TimelineView(.animation) { ctx in
                let raw = ctx.date.timeIntervalSince(start)
                frame(at: elapsed(ctx.date), cycle: loop.map { Int(raw / $0) } ?? 0)
            }
            Spacer(minLength: 12)
            HStack {
                Spacer()
                Button {
                    start = Date()
                    run += 1
                    played = true
                } label: {
                    Label("Replay", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.shadcn(.ghost, size: .sm))
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func elapsed(_ now: Date) -> Double {
        if !autoplay && !played { return .infinity }
        let t = now.timeIntervalSince(start)
        if let loop { return t.truncatingRemainder(dividingBy: loop) }
        return t
    }

    private func frame(at t: Double, cycle: Int) -> some View {
        let think = 3.2
        let thinking = t < 0.5 + think
        let r = clamp((t - 0.5) / think)
        let a = clamp((t - 0.8 - 0.5 - think) / 1.6)
        return ReasoningChat(prompt: prompt, answer: prefix(answer, a)) {
            Trace {
                ReasoningLine(text: prefix(reasoning, r), running: thinking,
                              title: "Thought for \(seconds)s",
                              defaultOpen: settled ? true : nil)
                    .id(run * 1000 + cycle)
            }
            .animation(.easeOut(duration: 0.2), value: thinking)
        }
    }

    // settled is the demo's resting state before the first replay:
    // finished, with the thinking left open to read.
    private var settled: Bool { !autoplay && !played }

    private func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }

    private func prefix(_ s: String, _ f: Double) -> String {
        if f >= 1 { return s }
        let n = Int(Double(s.count) * f)
        // Stream whole words so markdown spans do not flicker open.
        let p = s.prefix(n)
        guard let space = p.lastIndex(where: { $0 == " " || $0 == "\n" }) else { return "" }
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

#Preview("Reasoning") {
    ReasoningStream(prompt: deployPrompt, reasoning: deployReasoning,
                    answer: deployAnswer, seconds: 5, autoplay: false)
        .previewSurface(height: 330)
}

#Preview("Reasoning · Streaming") {
    ReasoningStream(prompt: deployPrompt, reasoning: deployReasoning,
                    answer: deployAnswer, seconds: 5, loop: 9)
        .previewSurface(height: 360)
}

#Preview("Reasoning · Open") {
    ReasoningChat(prompt: racePrompt, answer: raceAnswer) {
        Trace {
            ReasoningLine(text: raceReasoning, running: false,
                          title: "Thought for 8s", defaultOpen: true)
        }
    }
    .previewSurface(height: 340)
}

#Preview("Reasoning · Duration") {
    ReasoningChat(prompt: "Is `sync.Pool` safe to use for the encoder buffers?",
                  answer: "Yes. Reset each buffer in `Put`, and cap it at 64 KB so one large response does not pin memory.") {
        Trace {
            ReasoningLine(text: poolReasoning, running: false, duration: "12s")
        }
    }
    .previewSurface(height: 240)
}

#Preview("Reasoning · Multiple Parts") {
    ReasoningChat(prompt: racePrompt, answer: "") {
        Trace {
            ReasoningLine(text: raceReasoning, running: false, title: "Thought for 6s")
            TraceLine("Read `internal/pool/pool.go`", systemImage: "doc.text", description: "112 lines")
            ReasoningLine(text: "The lock in `Put` already covers the append. Only `Get` needs it, so the fix is two lines.",
                          running: true)
        }
    }
    .previewSurface(height: 260)
}

#Preview("Reasoning · Waiting") {
    ReasoningChat(prompt: racePrompt, answer: "") {
        Trace {
            ReasoningLine(text: "", running: true)
        }
    }
    .previewSurface(height: 240)
}
