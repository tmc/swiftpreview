import SwiftUI

// Sources lists the links an agent used for a reply: a "Used 3 sources"
// trace line that opens into one link per source.
// https://ui.shadcn.com/docs/ai-elements/base/sources

/// SourcesLink is a source-url part: a URL and an optional title.
struct SourcesLink: Identifiable {
    var url: URL
    var title: String?

    init(_ url: String, title: String? = nil) {
        self.url = URL(string: url)!
        self.title = title
    }

    var id: String { url.absoluteString }

    /// host is the URL's hostname without a leading "www.".
    var host: String {
        let h = url.host() ?? url.absoluteString
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// label is the title, or the hostname when the part has none.
    var label: String { title ?? host }

    /// unique drops repeated URLs, keeping the first.
    static func unique(_ links: [SourcesLink]) -> [SourcesLink] {
        var seen = Set<String>()
        return links.filter { seen.insert($0.id).inserted }
    }
}

/// SourcesList is the collapsible trace: a globe line with the count,
/// and the links indented under it.
struct SourcesList: View {
    var sources: [SourcesLink]
    var defaultOpen = true
    var status: TraceStatus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Trace {
            TraceCollapsible(defaultOpen: defaultOpen) {
                TraceLine(status: status) {
                    TraceIcon("globe")
                        .symbolEffect(.pulse, options: .repeating, isActive: status == .running && !reduceMotion)
                    TraceTitle(count)
                        .numericRoll(sources.count)
                }
            } content: {
                Trace {
                    ForEach(Array(sources.enumerated()), id: \.element.id) { i, s in
                        SourcesLinkRow(source: s)
                            .staggeredAppear(index: i)
                    }
                }
            }
        }
        .animation(Motion.gentle, value: sources.count)
    }

    private var count: String {
        "Used \(sources.count) source\(sources.count == 1 ? "" : "s")"
    }
}

/// SourcesLinkRow is one source: its title and a trailing arrow,
/// lit on hover (the arrow nudges toward the corner), opening the URL in
/// the browser. It presses in like a button.
struct SourcesLinkRow: View {
    var source: SourcesLink

    var body: some View {
        Link(destination: source.url) {
            TraceLine {
                TraceTitle(source.label)
                TraceIcon(trailing: true) { SourcesArrow() }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .traceHoverable()
        .help(source.url.absoluteString)
        .accessibilityHint("Opens in a new tab")
    }
}

/// SourcesArrow is the outbound arrow; it nudges up and right while its
/// row is hovered.
struct SourcesArrow: View {
    @Environment(\.traceHighlighted) private var highlighted
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "arrow.up.right")
            .offset(x: highlighted && !reduceMotion ? 1.5 : 0, y: highlighted && !reduceMotion ? -1.5 : 0)
            .animation(Motion.snappy, value: highlighted)
    }
}

/// SourcesReply is an assistant reply: streamed text, then its sources.
/// Text is revealed by token so `code` spans never show half-open.
struct SourcesReply: View {
    var tokens: [String]
    var shownTokens: Int
    var sources: [SourcesLink]
    var shownSources: Int
    var defaultOpen = true
    var streaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if shownTokens > 0 {
                SourcesStreamingText(markdown: text, streaming: shownTokens < tokens.count)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if shownSources > 0 {
                SourcesList(sources: Array(sources.prefix(shownSources)),
                            defaultOpen: defaultOpen,
                            status: streaming ? .running : nil)
                    .appearTransition()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Motion.gentle, value: shownSources > 0)
    }

    private var text: String {
        tokens.prefix(shownTokens).joined(separator: " ")
    }
}

/// SourcesStreamingText is inline markdown that, while streaming, draws its
/// last word faded and ends in a softly pulsing caret, so new words seem
/// to fade in. Under Reduce Motion the caret holds still.
struct SourcesStreamingText: View {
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

/// SourcesTranscript is one question and its answer with sources.
struct SourcesTranscript {
    var question: String
    var answer: String
    /// parts are the source-url parts as streamed, repeats included.
    var parts: [SourcesLink]

    var sources: [SourcesLink] { SourcesLink.unique(parts) }

    /// tokens splits the answer on spaces, keeping `code spans` whole.
    var tokens: [String] {
        var out: [String] = []
        var cur = ""
        var inCode = false
        for ch in answer {
            if ch == "`" { inCode.toggle() }
            if ch == " " && !inCode {
                if !cur.isEmpty { out.append(cur) }
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    static let profile = SourcesTranscript(
        question: "How do I profile a slow Go benchmark?",
        answer: "Run `go test -bench=Get -cpuprofile=cpu.out` in the package, then open the profile with `go tool pprof cpu.out`. Its `top` and `list Get` commands show which lines take the time.",
        parts: [
            SourcesLink("https://go.dev/blog/pprof", title: "Profiling Go Programs | go.dev"),
            SourcesLink("https://pkg.go.dev/cmd/go#hdr-Testing_flags", title: "Testing flags | pkg.go.dev"),
            SourcesLink("https://go.dev/blog/pprof", title: "Profiling Go Programs | go.dev"),
            SourcesLink("https://go.dev/doc/diagnostics", title: "Diagnostics | go.dev"),
        ])

    static let research = SourcesTranscript(
        question: "Is sync.Pool still worth using for byte buffers?",
        answer: "Yes, for short-lived buffers on hot paths. Since Go 1.13 the pool keeps a victim cache, so objects survive one GC cycle and a burst after a collection no longer allocates from scratch. Return only small buffers: putting back a 64 MB buffer pins that memory until two GCs later.",
        parts: [
            SourcesLink("https://pkg.go.dev/sync#Pool", title: "sync.Pool | pkg.go.dev"),
            SourcesLink("https://go.dev/doc/go1.13#runtime", title: "Go 1.13 Release Notes | go.dev"),
            SourcesLink("https://github.com/golang/go/issues/23199", title: "sync: Pool example suggests incorrect usage · Issue #23199"),
            SourcesLink("https://go.dev/src/fmt/print.go", title: "fmt/print.go | go.dev"),
            SourcesLink("https://victoriametrics.com/blog/go-sync-pool/", title: "Go sync.Pool and the Mechanics Behind It"),
        ])

    static let untitled = SourcesTranscript(
        question: "Which Go version added range-over-func iterators?",
        answer: "Go 1.23. The `iter` package defines `Seq` and `Seq2`, and `slices` and `maps` gained iterator helpers like `slices.Collect` and `maps.Keys`.",
        parts: [
            SourcesLink("https://go.dev/doc/go1.23"),
            SourcesLink("https://pkg.go.dev/iter"),
            SourcesLink("https://go.dev/doc/go1.23"),
            SourcesLink("https://www.gopherguides.com/articles/range-over-func-iterators"),
        ])
}

/// SourcesDemo is the docs demo: a user question, the streamed answer
/// with its sources, and Replay to stream it again.
struct SourcesDemo: View {
    var transcript: SourcesTranscript = .profile
    var defaultOpen = true
    @State private var shownTokens: Int?
    @State private var shownSources: Int?
    @State private var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tokens = transcript.tokens
        let sources = transcript.sources
        VStack(alignment: .leading, spacing: 16) {
            MessageRow(align: .end) {
                MessageBubble(transcript.question, variant: .muted)
            }
            SourcesReply(tokens: tokens, shownTokens: shownTokens ?? tokens.count,
                         sources: sources, shownSources: shownSources ?? sources.count,
                         defaultOpen: defaultOpen, streaming: busy)
            Spacer(minLength: 0)
            if !busy {
                Button("Replay", action: replay)
                    .buttonStyle(.shadcn(.outline, size: .sm))
                    .transition(Motion.insertion(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion), value: busy)
        .frame(width: 400)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func replay() {
        let tokens = transcript.tokens.count
        let sources = transcript.sources.count
        busy = true
        shownTokens = 0
        shownSources = 0
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            for i in 1...tokens {
                shownTokens = i
                try? await Task.sleep(for: .milliseconds(45))
            }
            for i in 1...sources {
                withMotion(Motion.gentle) { shownSources = i }
                try? await Task.sleep(for: .milliseconds(150))
            }
            withMotion(Motion.gentle) { busy = false }
        }
    }
}

#Preview("Sources") {
    SourcesDemo()
        .previewSurface(height: 320)
}

#Preview("Sources · Collapsed") {
    SourcesDemo(transcript: .research, defaultOpen: false)
        .previewSurface(height: 260)
}

#Preview("Sources · Hostname fallback") {
    SourcesDemo(transcript: .untitled)
        .previewSurface(height: 320)
}

#Preview("Sources · Streaming") {
    let t = SourcesTranscript.research
    VStack(alignment: .leading, spacing: 16) {
        MessageRow(align: .end) {
            MessageBubble(t.question, variant: .muted)
        }
        SourcesReply(tokens: t.tokens, shownTokens: t.tokens.count,
                     sources: t.sources, shownSources: 2, streaming: true)
    }
    .frame(width: 400)
    .frame(maxWidth: .infinity, alignment: .top)
    .previewSurface(height: 260)
}
