// Context ports shadcn/ui AI Elements' Context: an outline button showing
// how much of the model's context window the conversation has used, with
// a hover card that breaks the tokens down behind a progress bar.

import SwiftUI

// MARK: - Usage

/// ContextUsage is token usage against a context window limit.
struct ContextUsage: Equatable {
    var input: Int
    var output: Int
    var reasoning: Int
    var limit: Int

    var used: Int { input + output + reasoning }
    var fraction: Double { min(1, Double(used) / Double(max(1, limit))) }
    var percent: Int { Int((fraction * 100).rounded()) }

    var rows: [(label: String, value: Int)] {
        [("Input", input), ("Output", output), ("Reasoning", reasoning)]
    }

    /// format abbreviates a token count: 980, 1.3k, 128k.
    static func format(_ v: Int) -> String {
        if v < 1000 { return String(v) }
        let s = String(format: "%.1f", Double(v) / 1000)
        return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "k"
    }
}

private let contextDemoUsage = ContextUsage(input: 8420, output: 1260, reasoning: 980, limit: 128_000)
private let contextResearchUsage = ContextUsage(input: 98_400, output: 12_900, reasoning: 6_500, limit: 128_000)

// MARK: - Parts

/// ContextProgress is the 4pt rounded progress track. The fill glides to
/// each new value and its tint crossfades.
struct ContextProgress: View {
    var value: Double
    var tint: Color?
    @State private var filled = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The fill grows from empty when the bar first appears.
    private var shown: Double { filled || reduceMotion ? max(0, min(1, value)) : 0 }

    var body: some View {
        GeometryReader { g in
            Capsule()
                .fill(tint ?? theme.primary)
                .frame(width: g.size.width * shown)
                .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: shown)
                .animation(Motion.tween, value: tint)
        }
        .onAppear { filled = true }
        .frame(height: 4)
        .background(Capsule().fill(theme.muted))
        .clipShape(Capsule())
        .accessibilityLabel("Context used")
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}

/// ContextCard is the hover card body: header with used / limit, the
/// progress bar, and the input, output and reasoning rows.
struct ContextCard: View {
    var usage: ContextUsage
    var tint: Color?
    var streaming = false
    var footer: String?
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("Context").font(.ui(.sm, .medium))
                if streaming {
                    Spinner(size: 12)
                        .foregroundStyle(theme.mutedForeground)
                        .transition(Motion.swap(reduceMotion: reduceMotion))
                }
                Spacer(minLength: 12)
                Text("\(ContextUsage.format(usage.used)) / \(ContextUsage.format(usage.limit))")
                    .numericRoll(usage.used)
                    .foregroundStyle(theme.mutedForeground)
            }
            .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: streaming)
            ContextProgress(value: usage.fraction, tint: tint)
            VStack(spacing: 4) {
                ForEach(Array(usage.rows.enumerated()), id: \.element.label) { i, row in
                    ContextRow(label: row.label, value: row.value)
                        .staggeredAppear(index: i)
                }
            }
            if let footer {
                Separator()
                Text(footer)
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.ui(.sm))
        .frame(width: 232, alignment: .leading)
    }
}

/// ContextRow is one breakdown row; its count rolls as it changes.
struct ContextRow: View {
    var label: String
    var value: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(theme.mutedForeground)
            Spacer(minLength: 12)
            Text(ContextUsage.format(value)).numericRoll(value)
        }
    }
}

/// ContextTrigger is the "8% context" button. Hovering shows the card;
/// clicking pins it open.
struct ContextTrigger: View {
    var usage: ContextUsage
    var variant: ButtonVariant = .outline
    var edge: VerticalEdge = .bottom
    var align: HorizontalAlignment = .center
    var tint: Color?
    var streaming = false
    var footer: String?
    @State var pinned = false

    var body: some View {
        Button { withMotion(Motion.snappy) { pinned.toggle() } } label: {
            ContextTriggerLabel(usage: usage, tint: tint)
        }
        .buttonStyle(.shadcn(variant, size: .sm))
        .modifier(ContextHoverCard(pinned: pinned, edge: edge, align: align) {
            ContextCard(usage: usage, tint: tint, streaming: streaming, footer: footer)
        })
    }
}

/// ContextHoverCard shows a card centered under (or over) its trigger, or
/// aligned to either side, after a 10ms hover delay. It stays open while
/// the pointer is over the card and closes 100ms after it leaves both.
/// The card rises 4pt from its edge, scaling from 96%, as it fades in.
struct ContextHoverCard<Card: View>: ViewModifier {
    var pinned: Bool
    var edge: VerticalEdge
    var align: HorizontalAlignment
    @ViewBuilder var card: Card
    @State private var overTrigger = false
    @State private var overCard = false
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let open = pinned || shown
        let top = edge == .top
        content
            .onHover { overTrigger = $0; update() }
            .overlay(alignment: Alignment(horizontal: align, vertical: top ? .top : .bottom)) {
                Color.clear
                    .frame(height: 0)
                    .overlay(alignment: Alignment(horizontal: align, vertical: top ? .bottom : .top)) {
                        if open {
                            HoverCardContent(width: 256) { card }
                                .onHover { overCard = $0; update() }
                                .padding(top ? .bottom : .top, 6)
                                .fixedSize()
                                .transition(cardTransition(top: top))
                        }
                    }
            }
            .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: pinned)
            .zIndex(open ? 10 : 0)
    }

    private func cardTransition(top: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .opacity
            .combined(with: .offset(y: top ? 4 : -4))
            .combined(with: .scale(scale: 0.96, anchor: top ? .bottom : .top))
    }

    private func update() {
        let want = overTrigger || overCard
        Task {
            try? await Task.sleep(for: .milliseconds(want ? 10 : 100))
            guard want == (overTrigger || overCard) else { return }
            withMotion(want ? Motion.snappy : Motion.hover) { shown = want }
        }
    }
}

/// ContextTriggerLabel is "8% context", with a warning icon near the
/// limit. The percent rolls; the icon scales in and wobbles once.
struct ContextTriggerLabel: View {
    var usage: ContextUsage
    var tint: Color?
    @State private var warned = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            if let tint {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(tint)
                    .symbolEffect(.wiggle, value: warned)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
                    .onAppear { if !reduceMotion { warned += 1 } }
            }
            Text("\(usage.percent)% context").numericRoll(usage.percent)
        }
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: tint == nil)
    }
}

// MARK: - Demos

/// ContextStreamingDemo grows the output count while the agent streams,
/// so the trigger, header and bar advance together.
struct ContextStreamingDemo: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 12)
            let usage = ContextUsage(input: 21_380, output: 1_840 + Int(t * 410),
                                     reasoning: 3_120, limit: 128_000)
            ContextTrigger(usage: usage, streaming: true, pinned: true)
        }
    }
}

/// ContextComposer puts the trigger in a prompt's footer, with the card
/// opening upward, as a research agent session might.
struct ContextComposer: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Compare the KV-cache eviction policies in the three papers.")
                .font(.ui(.base))
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            HStack(spacing: 8) {
                Badge("3 sources", systemImage: "books.vertical", variant: .secondary)
                Spacer(minLength: 0)
                ContextTrigger(usage: ContextUsage(input: 24_150, output: 3_870, reasoning: 2_410, limit: 128_000),
                               variant: .ghost, edge: .top, align: .trailing, pinned: true)
                Button {} label: { Image(systemName: "arrow.up") }
                    .buttonStyle(.shadcn(size: .iconSm))
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .background {
            // The border sits behind the content so the upward card covers it.
            RoundedRectangle(cornerRadius: Theme.radius)
                .fill(theme.isDark ? Color.white.opacity(0.045) : theme.background)
                .strokeBorder(theme.input, lineWidth: 1)
        }
    }
}

/// ContextStage centers its content horizontally, py-12 like the docs demo.
struct ContextStage<Content: View>: View {
    var top: CGFloat = 28
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.top, top)
            .frame(maxWidth: .infinity)
    }
}

struct ContextNearLimit: View {
    @Environment(\.theme) private var theme

    var body: some View {
        ContextTrigger(usage: contextResearchUsage, tint: theme.warning,
                       footer: "Older tool results are summarized at 95%. Claude Sonnet 4.5 · 128k window.",
                       pinned: true)
    }
}

#Preview("Context") {
    ContextStage {
        ContextTrigger(usage: contextDemoUsage, pinned: true)
    }
    .previewSurface(height: 260)
}

#Preview("Context · Closed") {
    ContextStage(top: 40) {
        ContextTrigger(usage: contextDemoUsage)
    }
    .previewSurface(height: 240)
}

#Preview("Context · Near Limit") {
    ContextStage {
        ContextNearLimit()
    }
    .previewSurface(height: 320)
}

#Preview("Context · Streaming") {
    ContextStage {
        ContextStreamingDemo()
    }
    .previewSurface(height: 260)
}

#Preview("Context · In Prompt Input") {
    ContextComposer()
        .frame(width: 512)
        .padding(.top, 196)
        .frame(maxWidth: .infinity)
        .previewSurface(height: 340)
}
