import SwiftUI

// Inline Citation is a source that sits in the sentence it supports:
// a secondary xs button showing the hostname that opens a hover card.
// https://ui.shadcn.com/docs/ai-elements/base/inline-citation

/// InlineCitationSource is a cited page.
struct InlineCitationSource {
    var url: URL
    var title: String
    var description: String

    init(_ url: String, title: String, description: String) {
        self.url = URL(string: url)!
        self.title = title
        self.description = description
    }

    /// host is the hostname without a leading "www.".
    var host: String {
        let h = url.host() ?? url.absoluteString
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}

/// InlineCitationPart is a run of reply text or a citation in it.
enum InlineCitationPart {
    case text(String)
    case cite(InlineCitationSource)
}

/// InlineCitationChip is the trigger and its card: title, description
/// and a link to the page. The card rises in on hover and its lines
/// follow it in, one after another.
struct InlineCitationChip: View {
    var source: InlineCitationSource
    var pinned = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(source.host) { openURL(source.url) }
            .buttonStyle(.shadcn(.secondary, size: .xs))
            .hoverCard(isPresented: pinned) {
                InlineCitationCardBody(source: source)
            }
            .animation(Motion.hover, value: pinned)
            .accessibilityHint("Opens in a new tab")
    }
}

/// InlineCitationCardBody is the hover card content, 4pt apart.
struct InlineCitationCardBody: View {
    var source: InlineCitationSource
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(source.title)
                .font(.ui(.sm, .medium))
                .foregroundStyle(theme.foreground)
                .staggeredAppear(index: 0)
            Text(source.description)
                .foregroundStyle(theme.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
                .staggeredAppear(index: 1)
            Link(destination: source.url) {
                HStack(spacing: 3) {
                    Text(source.host)
                        .font(.ui(.xs))
                        .underline(hovering)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                        .opacity(hovering ? 1 : 0)
                        .offset(x: hovering || reduceMotion ? 0 : -3, y: hovering || reduceMotion ? 0 : 3)
                }
                .foregroundStyle(hovering ? theme.foreground : theme.mutedForeground)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .staggeredAppear(index: 2)
        }
    }
}

/// InlineCitationText lays out reply paragraphs word by word so citation
/// buttons wrap with the text. All paragraphs share one layout so an open
/// card draws over the paragraphs below it.
struct InlineCitationText: View {
    var paragraphs: [[InlineCitationPart]]
    /// pinned is the index of the citation whose card stays open.
    var pinned: Int?

    var body: some View {
        InlineCitationFlow {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                itemView(item)
            }
        }
    }

    @ViewBuilder
    private func itemView(_ item: InlineCitationItem) -> some View {
        switch item {
        case .word(let s):
            Text(AttributedString.inlineMarkdown(s, size: .sm))
                .fixedSize()
        case .cite(let source, let i) where i == pinned:
            // The pinned chip skips the entrance so its card never shows
            // the text through it while fading in.
            InlineCitationChip(source: source, pinned: true)
                .zIndex(1)
        case .cite(let source, let i):
            InlineCitationChip(source: source)
                .staggeredAppear(index: i + 1)
        case .paragraph:
            Color.clear.frame(width: 0, height: 0)
                .layoutValue(key: InlineCitationBreak.self, value: true)
        }
    }

    private var items: [InlineCitationItem] {
        var out: [InlineCitationItem] = []
        var cites = 0
        for (p, parts) in paragraphs.enumerated() {
            if p > 0 { out.append(.paragraph) }
            for part in parts {
                switch part {
                case .text(let s):
                    out += InlineCitationItem.words(s).map { .word($0) }
                case .cite(let source):
                    out.append(.cite(source, cites))
                    cites += 1
                }
            }
        }
        return out
    }
}

/// InlineCitationItem is one box in the flow.
enum InlineCitationItem {
    case word(String)
    case cite(InlineCitationSource, Int)
    case paragraph

    /// words splits s on spaces, keeping `code spans` whole.
    static func words(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inCode = false
        for ch in s {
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
}

struct InlineCitationBreak: LayoutValueKey {
    static let defaultValue = false
}

/// InlineCitationFlow wraps boxes into 24pt lines (text-sm leading-relaxed,
/// tall enough for an xs button), centering each box on its line.
struct InlineCitationFlow: Layout {
    var spacing: CGFloat = 3.5
    var lineHeight: CGFloat = 24
    var paragraphSpacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        let origins = place(width: width, subviews: subviews)
        let bottom = origins.last.map { $0.y + lineHeight } ?? 0
        return CGSize(width: width, height: bottom)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let origins = place(width: bounds.width, subviews: subviews)
        for (i, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            let p = CGPoint(x: bounds.minX + origins[i].x,
                            y: bounds.minY + origins[i].y + (lineHeight - size.height) / 2)
            sub.place(at: p, proposal: .unspecified)
        }
    }

    /// place returns each box's top-left on its line.
    private func place(width: CGFloat, subviews: Subviews) -> [CGPoint] {
        var out: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        for sub in subviews {
            if sub[InlineCitationBreak.self] {
                y += lineHeight + paragraphSpacing
                x = 0
                out.append(CGPoint(x: 0, y: y))
                continue
            }
            let w = sub.sizeThatFits(.unspecified).width
            if x > 0 && x + w > width {
                x = 0
                y += lineHeight
            }
            out.append(CGPoint(x: x, y: y))
            x += w + spacing
        }
        return out
    }
}

/// InlineCitationDemo is the reply from the docs demo, written by a
/// research agent asked about Go's race detector.
enum InlineCitationDemo {
    static let detector = InlineCitationSource(
        "https://go.dev/doc/articles/race_detector",
        title: "Data Race Detector",
        description: "Find data races with go test -race, go run -race and go build -race.")
    static let blog = InlineCitationSource(
        "https://go.dev/blog/race-detector",
        title: "Introducing the Go Race Detector",
        description: "The 2013 post that shipped the detector with Go 1.1.")
    static let tsan = InlineCitationSource(
        "https://github.com/google/sanitizers/wiki/ThreadSanitizerGoManual",
        title: "ThreadSanitizerGoManual",
        description: "How the ThreadSanitizer runtime is used by Go.")
    static let buildFlags = InlineCitationSource(
        "https://pkg.go.dev/cmd/go#hdr-Build_flags",
        title: "Build flags",
        description: "-race enables data race detection on supported platforms.")
    static let overhead = InlineCitationSource(
        "https://go.dev/doc/articles/race_detector#Runtime_Overheads",
        title: "Runtime Overhead",
        description: "Memory use may grow 5–10x and run time 2–20x.")

    static let reply: [[InlineCitationPart]] = [
        [
            .text("Go finds data races while the program runs, so `go test -race` reports only the races your tests reach."),
            .cite(detector),
        ],
        [
            .text("The detector shipped in Go 1.1 and is built on ThreadSanitizer, which instruments every memory access at compile time."),
            .cite(blog),
            .text("The runtime half is the same C++ library that Clang uses."),
            .cite(tsan),
        ],
        [
            .text("Turn it on in CI with `-race` on linux/amd64 or darwin/arm64."),
            .cite(buildFlags),
            .text("Keep it out of release builds: memory can grow 5–10x and run time 2–20x."),
            .cite(overhead),
        ],
    ]
}

#Preview("Inline Citation") {
    InlineCitationText(paragraphs: InlineCitationDemo.reply)
        .frame(width: 400)
        .frame(maxWidth: .infinity)
        .previewSurface(height: 300)
}

#Preview("Inline Citation · Hover card") {
    InlineCitationText(paragraphs: InlineCitationDemo.reply, pinned: 1)
        .frame(width: 400)
        .frame(maxWidth: .infinity)
        .previewSurface(height: 300)
}

#Preview("Inline Citation · In a message") {
    VStack(alignment: .leading, spacing: 16) {
        MessageRow(align: .end) {
            MessageBubble("Should CI run the tests with `-race`?", variant: .muted)
        }
        InlineCitationText(paragraphs: [InlineCitationDemo.reply[0], InlineCitationDemo.reply[2]])
    }
    .frame(width: 400)
    .frame(maxWidth: .infinity)
    .previewSurface(height: 240)
}
