// Message is one turn of a thread: the person's text as a muted bubble on
// the end side, and the agent's markdown reply with actions under it.
//
//	swiftpreview render -dep Primitives.swift Message.swift

import AppKit
import SwiftUI

// MARK: - Markdown

/// MessageMarkdownBlock is one block of a reply: a paragraph, a bullet
/// list or a fenced code block.
enum MessageMarkdownBlock: Hashable {
    case paragraph(String)
    case bullets([String])
    case code(String, language: String)

    /// parse splits markdown into blocks. An unclosed fence (a reply still
    /// streaming) runs to the end.
    static func parse(_ md: String) -> [MessageMarkdownBlock] {
        var out: [MessageMarkdownBlock] = []
        var para: [String] = []
        var items: [String] = []
        var fence: (lang: String, lines: [String])?

        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
            if !items.isEmpty { out.append(.bullets(items)); items = [] }
        }
        for line in md.components(separatedBy: "\n") {
            if var f = fence {
                if line.hasPrefix("```") {
                    out.append(.code(f.lines.joined(separator: "\n"), language: f.lang))
                    fence = nil
                } else {
                    f.lines.append(line)
                    fence = f
                }
                continue
            }
            if line.hasPrefix("```") {
                flush()
                fence = (String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), [])
            } else if line.hasPrefix("- ") {
                if !para.isEmpty { flush() }
                items.append(String(line.dropFirst(2)))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                if !items.isEmpty { flush() }
                para.append(line)
            }
        }
        flush()
        if let f = fence, !f.lines.isEmpty {
            out.append(.code(f.lines.joined(separator: "\n"), language: f.lang))
        }
        return out
    }
}

/// messageInlineText parses inline markdown and tints `code` spans.
func messageInlineText(_ markdown: String, theme: Theme) -> AttributedString {
    var a = AttributedString.inlineMarkdown(markdown)
    for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
        a[run.range].backgroundColor = theme.muted
    }
    return a
}

/// MessageMarkdown renders a reply: paragraphs, bullets and code blocks
/// with a language header and copy button.
struct MessageMarkdown: View {
    var blocks: [MessageMarkdownBlock]
    @Environment(\.theme) private var theme

    init(_ markdown: String) { blocks = MessageMarkdownBlock.parse(markdown) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(blocks.indices, id: \.self) { i in block(blocks[i]) }
        }
        .lineSpacing(3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func block(_ b: MessageMarkdownBlock) -> some View {
        switch b {
        case .paragraph(let s):
            Text(messageInlineText(s, theme: theme))
                .fixedSize(horizontal: false, vertical: true)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(theme.mutedForeground)
                        Text(messageInlineText(item, theme: theme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, 4)
        case .code(let code, let lang):
            CodeBlock(code, language: CodeLanguage(name: lang),
                      title: lang.isEmpty ? nil : lang, size: .sm)
        }
    }
}

// MARK: - Actions

/// MessageAction is a ghost icon-sm button with a tooltip. Pressed toggles
/// fill the symbol.
struct MessageAction: View {
    var label: String
    var systemImage: String
    var pressed = false
    var action: () -> Void = {}
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: pressed ? systemImage + ".fill" : systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(pressed || hovering ? theme.foreground : theme.mutedForeground)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.shadcn(.ghost, size: .iconSm))
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(pressed ? .isSelected : [])
    }
}

/// MessageFeedback is the Good / Bad response toggle state.
enum MessageFeedback { case like, dislike }

/// MessageReplyFooter holds Copy (check for 2 s), Good, Bad and Retry.
struct MessageReplyFooter: View {
    var text: String
    @Binding var feedback: MessageFeedback?
    @Binding var copied: Bool
    var onRetry: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            MessageAction(label: copied ? "Copied" : "Copy",
                          systemImage: copied ? "checkmark" : "doc.on.doc", action: copy)
            MessageAction(label: "Good response", systemImage: "hand.thumbsup",
                          pressed: feedback == .like) { toggle(.like) }
            MessageAction(label: "Bad response", systemImage: "hand.thumbsdown",
                          pressed: feedback == .dislike) { toggle(.dislike) }
            MessageAction(label: "Retry", systemImage: "arrow.clockwise", action: onRetry)
        }
        .padding(.leading, -6)
    }

    private func toggle(_ f: MessageFeedback) {
        withAnimation(.easeOut(duration: 0.12)) { feedback = feedback == f ? nil : f }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { copied = false }
        }
    }
}

// MARK: - Turns

/// MessageUserTurn is the person's text in a muted bubble, end aligned,
/// with Copy and Edit under it.
struct MessageUserTurn: View {
    var text: String
    var avatar: Avatar?
    var showActions = true

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .trailing, spacing: 8) {
                EndAligned {
                    MessageBubble(text, variant: .muted)
                }
                if showActions {
                    HStack(spacing: 0) {
                        MessageAction(label: "Copy", systemImage: "doc.on.doc")
                        MessageAction(label: "Edit", systemImage: "pencil")
                    }
                    .padding(.trailing, 6)
                }
            }
            if let avatar { avatar.offset(y: showActions ? -36 : 0) }
        }
    }
}

/// MessageReplyTurn is the agent's markdown reply. While streaming it
/// reveals the text over time and hides the footer; Retry streams it again.
struct MessageReplyTurn: View {
    var markdown: String
    var avatar: Avatar?
    var header: String?
    var streams = false
    var charsPerSecond: Double = 70
    @State var feedback: MessageFeedback?
    @State var copied = false
    @State private var start = Date()
    @Environment(\.theme) private var theme

    var body: some View {
        if streams {
            TimelineView(.animation) { tl in
                let n = Int(tl.date.timeIntervalSince(start) * charsPerSecond)
                content(shown: n)
            }
        } else {
            content(shown: markdown.count)
        }
    }

    private func content(shown n: Int) -> some View {
        let done = n >= markdown.count
        return HStack(alignment: .bottom, spacing: 8) {
            if let avatar { avatar.offset(y: done ? -36 : 0) }
            VStack(alignment: .leading, spacing: 8) {
                if let header {
                    Text(header)
                        .font(.ui(.xs, .medium))
                        .foregroundStyle(theme.mutedForeground)
                }
                MessageMarkdown(done ? markdown : String(markdown.prefix(n)))
                if done {
                    MessageReplyFooter(text: markdown, feedback: $feedback, copied: $copied, onRetry: retry)
                        .transition(.opacity)
                } else {
                    MessageStreamingDots()
                }
            }
        }
    }

    private func retry() {
        feedback = nil
        start = Date()
    }
}

/// MessageStreamingDots is three muted dots that pulse in turn while the reply streams.
struct MessageStreamingDots: View {
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(theme.mutedForeground)
                        .frame(width: 5, height: 5)
                        .opacity(0.3 + 0.7 * max(0, sin((t * 4) - Double(i) * 0.8)))
                }
            }
        }
        .frame(height: 28, alignment: .center)
    }
}

// MARK: - Demo content

let messageQuestion = "How do I stop `TestPoolGet` from flaking? It fails about one run in twenty with `-race`."

let messageReply = """
The race is on `p.free` in `internal/pool/pool.go`. Store it in an `atomic.Pointer`, then run the test under the race detector until it stops failing:

```bash
go test -race -count=50 -run TestPoolGet ./internal/pool
```

If all 50 runs pass, the flake is gone. `-count` also skips the test cache, so every run really executes.
"""

let messageStreamingReply = """
Three goroutines touch `p.free` without a lock:

- `Get` loads it on every call.
- `Put` stores into it after `Reset`.
- The janitor in `drain.go` clears it every 30s.

Swap the field for an `atomic.Pointer[bytes.Buffer]`:

```go
type Pool struct {
\tfree atomic.Pointer[bytes.Buffer]
}
```
"""

let messageResearchQuestion = "Does sync.Pool actually help a JSON encoder?"

let messageResearchReply = """
Usually, yes. Four of the five write-ups I found measure a **1.3x to 4x** drop in allocations when the encoder reuses its `bytes.Buffer` through a `sync.Pool`.

- The gains vanish below about 1 KB per message.
- A pool can hold memory after a burst, until the next two GC cycles clear it.
"""

/// MessageDemo is the docs demo: a question and a reply, 448pt wide, centred.
struct MessageDemo: View {
    var question = messageQuestion
    var reply = messageReply
    var streams = false
    var feedback: MessageFeedback?
    var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            MessageUserTurn(text: question)
            MessageReplyTurn(markdown: reply, streams: streams, feedback: feedback, copied: copied)
        }
        .frame(width: 448)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

/// MessageResearchDemo shows avatars and a header on a research agent's turn.
struct MessageResearchDemo: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            MessageUserTurn(text: messageResearchQuestion, avatar: Avatar("RC", size: .sm), showActions: false)
            MessageReplyTurn(markdown: messageResearchReply,
                             avatar: Avatar(systemImage: "sparkles", size: .sm),
                             header: "Research agent · 5 sources")
        }
        .frame(width: 520)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

// MARK: - Previews

#Preview("Message") {
    MessageDemo()
        .previewSurface(height: 380)
}

#Preview("Message · Feedback") {
    MessageDemo(feedback: .like, copied: true)
        .previewSurface(height: 380)
}

#Preview("Message · Streaming") {
    MessageDemo(question: "Why is `p.free` racy?", reply: messageStreamingReply, streams: true)
        .previewSurface(height: 400)
}

#Preview("Message · Avatar and header") {
    MessageResearchDemo()
        .previewSurface(height: 360)
}
