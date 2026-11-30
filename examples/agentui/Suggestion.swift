// Suggestion is a short prompt sent to the agent in one click: a row of
// outline buttons above the prompt field that scrolls sideways and fades
// the edge with more to show.
//
//	swiftpreview render -dep Primitives.swift Suggestion.swift

import SwiftUI

// MARK: - Data

/// SuggestionPrompt is one suggestion and the scripted reply it gets.
struct SuggestionPrompt: Identifiable, Hashable {
    var text: String
    var reply: String
    var id: String { text }
}

let suggestionPrompts: [SuggestionPrompt] = [
    .init(text: "Fix the failing build",
          reply: "The build failed on an unused import of `errors` in `internal/cache/lru.go`. I removed it and `go build ./...` passes."),
    .init(text: "Add a -timeout flag",
          reply: "Added `-timeout` to `cmd/fetch` as a `time.Duration` flag. It wraps the request in `context.WithTimeout` and defaults to 30s."),
    .init(text: "Write tests for the parser",
          reply: "Added six table-driven cases to `parse_test.go`. They cover empty input, a trailing comma and a nested quote."),
    .init(text: "Upgrade to Go 1.25",
          reply: "Set `go 1.25` in `go.mod` and ran `go fix ./...`. Two loops now use `range` over an int."),
    .init(text: "Add context cancellation",
          reply: "`Fetch` now takes a `context.Context` and stops reading the body when it is cancelled."),
    .init(text: "Find unused dependencies",
          reply: "Three modules are not imported anywhere: `github.com/pkg/errors`, `golang.org/x/sync` and `gopkg.in/yaml.v2`. Should I run `go mod tidy`?"),
]

let suggestionResearchPrompts: [SuggestionPrompt] = [
    .init(text: "Compare Go and Rust async runtimes",
          reply: "I read 14 sources. Go schedules goroutines on an M:N runtime; Rust leaves the executor to libraries such as Tokio."),
    .init(text: "Summarize the generics proposal",
          reply: "Type parameters landed in Go 1.18 after three drafts. The final design uses constraint interfaces instead of contracts."),
    .init(text: "Find benchmarks for sync.Pool",
          reply: "Four write-ups measure `sync.Pool`. Gains range from 1.3x to 4x on allocation-heavy JSON encoders."),
    .init(text: "Who maintains x/tools?",
          reply: "The Go tools team at Google, with gopls as the largest package by commit count."),
]

// MARK: - Row

/// SuggestionRow is a horizontally scrolling row of outline sm buttons
/// that fades whichever edge has more to show. The buttons cascade in
/// from the leading edge when the row appears.
struct SuggestionRow: View {
    var prompts: [SuggestionPrompt]
    var startOffset: CGFloat = 0
    var onSelect: (SuggestionPrompt) -> Void = { _ in }

    @State private var fadeLeading = false
    @State private var fadeTrailing = true
    @State private var position = ScrollPosition(edge: .leading)

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(prompts.enumerated()), id: \.element.id) { i, p in
                    Button(p.text) { onSelect(p) }
                        .buttonStyle(.shadcn(.outline, size: .sm))
                        .fixedSize()
                        .staggeredAppear(index: i)
                }
            }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: SuggestionEdges.self) { g in
            SuggestionEdges(leading: g.contentOffset.x > 1,
                            trailing: g.contentOffset.x + g.containerSize.width < g.contentSize.width - 1)
        } action: { _, e in
            withMotion(Motion.hover) {
                fadeLeading = e.leading
                fadeTrailing = e.trailing
            }
        }
        .mask(SuggestionFadeMask(leading: fadeLeading, trailing: fadeTrailing))
        .onAppear {
            if startOffset > 0 { position.scrollTo(x: startOffset) }
        }
    }
}

struct SuggestionEdges: Equatable {
    var leading: Bool
    var trailing: Bool
}

/// SuggestionFadeMask fades 40pt at each edge that is set (scroll-fade-x).
struct SuggestionFadeMask: View {
    var leading: Bool
    var trailing: Bool

    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [leading ? .clear : .black, .black],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 40)
            Color.black
            LinearGradient(colors: [.black, trailing ? .clear : .black],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: 40)
        }
    }
}

// MARK: - Prompt field

/// SuggestionCircleButtonStyle is the rounded-full 32pt InputGroupButton.
/// It presses in on the snappy spring and fades its fill on hover.
struct SuggestionCircleButtonStyle: ButtonStyle {
    var filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        SuggestionCircleButton(label: configuration.label, pressed: configuration.isPressed, filled: filled)
    }
}

struct SuggestionCircleButton: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let filled: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        label
            .font(.system(size: 13, weight: .medium))
            .frame(width: 32, height: 32)
            .foregroundStyle(filled ? theme.primaryForeground : theme.foreground)
            .background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(filled ? .clear : theme.input, lineWidth: 1))
            .contentShape(Circle())
            .pressScale(pressed, scale: 0.94)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .animation(Motion.tween, value: isEnabled)
    }

    private var fill: Color {
        if filled { return theme.primary.opacity(hovering ? 0.8 : 1) }
        if theme.isDark { return Color.white.opacity(hovering ? 0.075 : 0.045) }
        return hovering ? theme.muted : theme.background
    }
}

/// SuggestionPromptField is the InputGroup: a textarea with an attach
/// and a send button under it. The border tweens to the ring color and a
/// focus ring grows in while the field is focused.
struct SuggestionPromptField: View {
    @Binding var text: String
    var placeholder = "Ask the agent to change your code..."
    var onSubmit: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField(placeholder, text: $text,
                      prompt: Text(placeholder).foregroundStyle(theme.mutedForeground), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(.sm))
                .lineLimit(2...5)
                .focused($focused)
                .padding(12)
                .onSubmit(onSubmit)
            HStack {
                Button {} label: { Image(systemName: "plus") }
                    .buttonStyle(SuggestionCircleButtonStyle(filled: false))
                    .help("Attach files")
                Spacer()
                Button(action: onSubmit) { Image(systemName: "arrow.up") }
                    .buttonStyle(SuggestionCircleButtonStyle(filled: true))
                    .disabled(!canSend)
                    .help("Send")
            }
            .padding([.horizontal, .bottom], 8)
        }
        .background(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(theme.isDark ? theme.input.opacity(0.3) : theme.background))
        .hairline(radius: Theme.radius, color: focused ? theme.ring : theme.input)
        .focusRing(focused)
        .animation(Motion.hover, value: focused)
    }
}

// MARK: - Turn

/// SuggestionTurn is the sent prompt as a muted bubble and the agent's
/// reply, which follows the bubble in a beat later.
struct SuggestionTurn: View {
    var prompt: SuggestionPrompt
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            EndAligned {
                MessageBubble(prompt.text, variant: .muted)
            }
            .staggeredAppear(index: 0)
            Text(suggestionReplyText(prompt.reply, theme: theme))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .staggeredAppear(index: 4)
        }
    }
}

/// suggestionReplyText parses inline markdown and tints `code` spans with
/// the muted fill, as prose code is in the docs.
func suggestionReplyText(_ markdown: String, theme: Theme) -> AttributedString {
    var a = AttributedString.inlineMarkdown(markdown)
    for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
        a[run.range].backgroundColor = theme.muted
    }
    return a
}

// MARK: - Demo

/// SuggestionDemo is the docs demo: pick a suggestion (or type one) to
/// send it, and the reply appears above the row.
struct SuggestionDemo: View {
    var prompts: [SuggestionPrompt] = suggestionPrompts
    var placeholder = "Ask the agent to change your code..."
    var startOffset: CGFloat = 0
    @State var sent: SuggestionPrompt?
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let sent {
                SuggestionTurn(prompt: sent)
                    .id(sent.id)
                    .appearTransition()
            }
            VStack(alignment: .leading, spacing: 8) {
                SuggestionRow(prompts: prompts, startOffset: startOffset, onSelect: send)
                SuggestionPromptField(text: $text, placeholder: placeholder, onSubmit: submit)
            }
        }
        .frame(width: 512)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.vertical, 4)
    }

    private func send(_ p: SuggestionPrompt) {
        withMotion(Motion.gentle) { sent = p }
        text = ""
    }

    private func submit() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        send(prompts.first { $0.text == t }
            ?? SuggestionPrompt(text: t, reply: "This demo only knows the suggestions. Pick one."))
    }
}

// MARK: - Previews

#Preview("Suggestion") {
    SuggestionDemo()
        .previewSurface(height: 240)
}

#Preview("Suggestion · Sent") {
    SuggestionDemo(sent: suggestionPrompts[5])
        .previewSurface(height: 300)
}

#Preview("Suggestion · Scrolled") {
    SuggestionDemo(startOffset: 260)
        .previewSurface(height: 240)
}

#Preview("Suggestion · Research agent") {
    SuggestionDemo(prompts: suggestionResearchPrompts,
                   placeholder: "Ask the research agent...",
                   sent: suggestionResearchPrompts[2])
        .previewSurface(height: 320)
}
