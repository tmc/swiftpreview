// TestResults is the AI Elements test run: a Trace collapsible whose
// summary counts what passed and failed, opening into one collapsible
// per suite, with the error under each failed test.
//
// https://ui.shadcn.com/docs/ai-elements/base/test-results

import SwiftUI

// MARK: - Model

enum TestResultsStatus { case passed, failed, skipped }

/// TestResultsCase is one test and, when it failed, its error output.
struct TestResultsCase {
    let name: String
    var status: TestResultsStatus = .passed
    var error: String?
}

/// TestResultsSuite is the tests in one _test.go file.
struct TestResultsSuite {
    let name: String
    let tests: [TestResultsCase]
}

/// TestResultsCounts tallies tests and formats them as "8 tests, 2 failed, 1 skipped".
struct TestResultsCounts {
    let total: Int
    let failed: Int
    let skipped: Int

    var passed: Int { total - failed - skipped }

    init(_ tests: [TestResultsCase]) {
        total = tests.count
        failed = tests.filter { $0.status == .failed }.count
        skipped = tests.filter { $0.status == .skipped }.count
    }

    var text: String {
        var parts = ["\(total) tests"]
        if failed > 0 { parts.append("\(failed) failed") }
        if skipped > 0 { parts.append("\(skipped) skipped") }
        return parts.joined(separator: ", ")
    }
}

private let testResultsQuestion = "Run the pool tests."
private let testResultsReply = "One test failed. Steal never looks past the caller's shard, so a buffer Put on shard 3 is invisible to a Get on shard 1."

private let testResultsDemoSuites: [TestResultsSuite] = [
    TestResultsSuite(name: "pool_test.go", tests: [
        TestResultsCase(name: "TestPoolGet"),
        TestResultsCase(name: "TestPoolPut"),
        TestResultsCase(name: "TestPoolReset"),
    ]),
    TestResultsSuite(name: "shard_test.go", tests: [
        TestResultsCase(name: "TestShardAssign"),
        TestResultsCase(name: "TestShardSteal", status: .failed, error: """
        --- FAIL: TestShardSteal (0.00s)
            shard_test.go:58: Steal(1) = nil, want 3
        """),
    ]),
]

private let testResultsSuites: [TestResultsSuite] = [
    TestResultsSuite(name: "lru_test.go", tests: [
        TestResultsCase(name: "TestLRUEvictsOldest"),
        TestResultsCase(name: "TestLRUPromotesOnGet"),
        TestResultsCase(name: "TestLRUResize"),
    ]),
    TestResultsSuite(name: "cache_test.go", tests: [
        TestResultsCase(name: "TestCacheSetGet"),
        TestResultsCase(name: "TestCacheExpiry", status: .failed, error: """
        --- FAIL: TestCacheExpiry (1.00s)
            cache_test.go:112: Get after TTL = hit
        """),
        TestResultsCase(name: "TestCacheRedis", status: .skipped),
    ]),
    TestResultsSuite(name: "loader_test.go", tests: [
        TestResultsCase(name: "TestLoaderDedup"),
        TestResultsCase(name: "TestLoaderSlowBackend", status: .failed, error: """
        panic: test timed out after 30s
            running tests:
                TestLoaderSlowBackend (30s)
        """),
    ]),
]

/// testResultsPlain escapes markdown that TraceTitle would read in a file
/// or test name, such as the _ in pool_test.go.
private func testResultsPlain(_ s: String) -> String {
    var out = ""
    for ch in s {
        if "*_`[]".contains(ch) { out.append("\\") }
        out.append(ch)
    }
    return out
}

// MARK: - Views

/// TestResults is the run's summary line, open when a test failed, with a
/// collapsible line per suite inside. The summary's tally counts up as
/// the results land, and the suites fade in one after another.
struct TestResults: View {
    let suites: [TestResultsSuite]

    var body: some View {
        let counts = TestResultsCounts(suites.flatMap(\.tests))
        TraceCollapsible(defaultOpen: counts.failed > 0) {
            TraceLine(status: counts.failed > 0 ? .error : nil) {
                TraceIcon("flask")
                TraceTitle("Ran \(counts.total) tests")
                TestResultsTally(counts: counts)
            }
        } content: {
            Trace {
                ForEach(suites.indices, id: \.self) { i in
                    TestResultsSuiteLine(suite: suites[i]).staggeredAppear(index: i)
                }
            }
        }
    }
}

/// TestResultsTally is "4 passed  1 failed  1 skipped" in status colors.
/// The numbers roll up from zero when the tally appears and roll again
/// whenever the counts change.
struct TestResultsTally: View {
    let counts: TestResultsCounts
    @State private var landed = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            part(counts.passed, "passed", theme.success)
            if counts.failed > 0 { part(counts.failed, "failed", theme.destructive) }
            if counts.skipped > 0 { part(counts.skipped, "skipped", theme.mutedForeground.opacity(0.7)) }
        }
        .fixedSize()
        .onAppear { withMotion(Motion.smooth.delay(Motion.quick)) { landed = true } }
    }

    private func part(_ n: Int, _ label: String, _ color: Color) -> some View {
        let shown = landed ? n : 0
        return Text("\(shown) \(label)")
            .foregroundStyle(color)
            .numericRoll(shown, animation: Motion.smooth)
    }
}

/// TestResultsSuiteLine is one file's tests, open when one of them failed.
struct TestResultsSuiteLine: View {
    let suite: TestResultsSuite

    var body: some View {
        let counts = TestResultsCounts(suite.tests)
        TraceCollapsible(defaultOpen: counts.failed > 0) {
            TraceLine(status: counts.failed > 0 ? .error : nil) {
                TraceIcon("doc.text")
                TraceTitle(testResultsPlain("\(suite.name), \(counts.text)"))
            }
        } content: {
            Trace {
                ForEach(suite.tests.indices, id: \.self) { i in
                    TestResultsCaseLine(test: suite.tests[i]).staggeredAppear(index: i)
                }
            }
        }
    }
}

/// TestResultsCaseLine is one test. A failed test opens into its error.
struct TestResultsCaseLine: View {
    let test: TestResultsCase

    var body: some View {
        switch test.status {
        case .failed:
            TraceCollapsible(defaultOpen: true) {
                TraceLine(status: .error) {
                    TraceIcon("xmark")
                    TraceTitle(testResultsPlain(test.name))
                }
            } content: {
                CodeBlock(test.error ?? "", size: .sm, wrap: true)
            }
        case .skipped:
            TraceLine(testResultsPlain("Skipped \(test.name)"), systemImage: "circle.dashed")
        case .passed:
            TraceLine(testResultsPlain(test.name), systemImage: "checkmark")
        }
    }
}

/// TestResultsRunning is the line while the run is in flight; the flask
/// pulses until the results arrive.
struct TestResultsRunning: View {
    let command: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TraceLine(status: .running) {
            TraceIcon {
                Image(systemName: "flask")
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
            }
            TraceTitle("Running \(command)")
        }
    }
}

// MARK: - Demo

/// TestResultsDemo is the docs demo: the user asks for the tests, the run
/// shimmers for 1.5s, then the results open on the failure and the agent
/// explains it. Replay restarts it. A nil startOffset shows it finished.
struct TestResultsDemo: View {
    @State private var start: Date
    @State private var run = 0

    init(startOffset: Double? = nil) {
        _start = State(initialValue: startOffset.map { Date().addingTimeInterval(-$0) } ?? .distantPast)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { ctx in
            TestResultsTranscript(elapsed: ctx.date.timeIntervalSince(start)) {
                start = Date()
                run += 1
            }
            .id(run)
        }
    }
}

/// TestResultsTranscript is the demo at a point in time. The TimelineView
/// above it carries no animation, so the discrete steps animate here: the
/// run line appears, swaps for the results, and the reply streams in.
struct TestResultsTranscript: View {
    static let thinking = 0.4
    static let runTime = 1.5
    static let replyStep = 0.012

    let elapsed: Double
    let replay: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var toolsEnd: Double { Self.thinking + Self.runTime }
    private var end: Double { toolsEnd + Double(testResultsReply.count) * Self.replyStep }

    var body: some View {
        let busy = elapsed < end
        let thinking = elapsed < Self.thinking
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) {
                MessageBubble(testResultsQuestion, variant: .muted)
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
        let text = String(testResultsReply.prefix(max(n, 0)))
        let running = elapsed < toolsEnd
        return VStack(alignment: .leading, spacing: 16) {
            // The running line and the results share a slot, so one
            // crossfades into the other instead of stacking.
            ZStack(alignment: .topLeading) {
                if running {
                    TestResultsRunning(command: "go test ./internal/pool").transition(.opacity)
                } else {
                    TestResults(suites: testResultsDemoSuites).appearTransition()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: running)
            if !text.isEmpty {
                StreamingReply(text: text, streaming: busy).appearTransition()
            }
        }
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: text.isEmpty)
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

#Preview("Test Results") {
    TestResultsDemo()
        .previewSurface(height: 400)
}

#Preview("Test Results · Running") {
    TestResultsDemo(startOffset: 0)
        .previewSurface(height: 240)
}

#Preview("Test Results · Suites") {
    TestResults(suites: testResultsSuites)
        .frame(width: 420, alignment: .leading)
        .previewSurface(height: 440)
}
