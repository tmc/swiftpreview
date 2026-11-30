// Chat is the center pane of a notebook: the conversation with the
// notebook's sources, its citations, and the composer.

import SwiftUI

/// ChatPane shows the conversation for workspace and the composer.
/// onCitation is called when a citation chip under a reply is clicked.
///
/// The pane draws its state from the workspace: chatState for loading,
/// errors, and quota; the last message's state for streaming and failed
/// replies; sources for the no-sources state; and config.goal for the
/// persona indicator.
struct ChatPane: View {
    var workspace: Workspace
    var onCitation: (Citation) -> Void = { _ in }
    /// draft seeds the composer text.
    var draft = ""

    @State private var text = ""
    @State private var seeded = false

    private var isStreaming: Bool { workspace.messages.last?.state == .streaming }
    private var hasSources: Bool { !workspace.sources.isEmpty }

    private var blockingFailure: Failure? {
        if case .failed(let f) = workspace.chatState { return f }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if blockingFailure == .quota {
                ChatQuotaBanner(failure: .quota)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            ChatComposer(
                text: $text,
                selected: workspace.selectedSources.count,
                total: workspace.sources.count,
                isStreaming: isStreaming,
                disabledReason: composerDisabledReason)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
        .background(.background)
        .onAppear {
            if !seeded { text = draft; seeded = true }
        }
    }

    private var composerDisabledReason: String? {
        if !hasSources { return "Add a source to start" }
        switch workspace.chatState {
        case .loading: return "Loading conversation…"
        case .failed(let f) where f == .quota: return "Chat is paused until your limit resets"
        case .failed: return "Chat is unavailable"
        default: return nil
        }
    }

    private var header: some View {
        PaneHeader(title: "Chat") {
            HStack(spacing: 8) {
                ChatPersonaPill(config: workspace.config)
                Menu {
                    Button("Configure Chat…", systemImage: "slider.horizontal.3") {}
                        .keyboardShortcut(",", modifiers: [.command, .shift])
                    Button("Save Conversation to Note", systemImage: "square.and.pencil") {}
                    Divider()
                    Button("Clear Chat History", systemImage: "trash", role: .destructive) {}
                        .disabled(workspace.messages.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Chat options")
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch workspace.chatState {
        case .loading:
            ChatHistorySkeleton()
        case .failed(let f) where f != .quota:
            FailureView(failure: f)
        default:
            if !hasSources {
                ContentUnavailableView {
                    Label("Add a source to start", systemImage: "doc.badge.plus")
                } description: {
                    Text("Upload PDFs, websites, YouTube videos, audio, or Google Docs. Answers cite the sources you add.")
                } actions: {
                    Button("Add Source", systemImage: "plus") {}
                        .buttonStyle(.borderedProminent)
                }
            } else if workspace.messages.isEmpty || workspace.chatState == .empty {
                ChatWelcome(workspace: workspace)
            } else {
                transcript
            }
        }
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(workspace.messages) { m in
                    switch m.role {
                    case .user:
                        ChatUserBubble(text: m.text)
                    case .model:
                        ChatModelReply(
                            message: m,
                            workspace: workspace,
                            isLast: m.id == workspace.messages.last?.id,
                            onCitation: onCitation)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .alignment)
    }
}

// MARK: - Messages

/// chatAnswerText builds a reply's text with a numbered citation symbol
/// after each cited span, so markers flow inline with the words.
func chatAnswerText(_ m: ChatMessage) -> Text {
    m.spans.reduce(Text(verbatim: "")) { t, span in
        var out = Text("\(t)\(Text(verbatim: span.text))")
        for n in span.citations {
            out = Text("\(out)\u{2009}\(chatMarkerText(n))")
        }
        return out
    }
}

private func chatMarkerText(_ n: Int) -> Text {
    let marker = n <= 50 ? Text(Image(systemName: "\(n).circle.fill")) : Text(verbatim: "[\(n)]")
    return marker.foregroundStyle(Color.accentColor)
}

private struct ChatUserBubble: View {
    var text: String

    var body: some View {
        HStack {
            Spacer(minLength: 80)
            Text(text)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.14), in: .rect(cornerRadius: 14))
                .contextMenu {
                    Button("Copy", systemImage: "doc.on.doc") {}
                    Button("Edit and Resend", systemImage: "pencil") {}
                }
        }
    }
}

private struct ChatModelReply: View {
    var message: ChatMessage
    var workspace: Workspace
    var isLast: Bool
    var onCitation: (Citation) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch message.state {
            case .complete:
                answer
                citationChips
                actions
                if isLast && !message.followUps.isEmpty {
                    followUps
                }
            case .streaming:
                if message.spans.isEmpty {
                    ChatTypingIndicator(label: "Reading \(workspace.selectedSources.count) sources…")
                } else {
                    answer
                    ChatTypingIndicator(label: "Writing…")
                }
            case .failed(let reason):
                if !message.spans.isEmpty { answer.opacity(0.6) }
                ChatReplyError(reason: reason)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var answer: some View {
        chatAnswerText(message)
            .lineSpacing(3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var citationChips: some View {
        if !message.citations.isEmpty {
            HStack(spacing: 6) {
                ForEach(message.citations) { c in
                    Button { onCitation(c) } label: {
                        HStack(spacing: 4) {
                            CitationMarker(number: c.number)
                            Text(workspace.source(c.sourceID)?.title ?? "Removed source")
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                        .padding(.trailing, 8)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.6), in: .capsule)
                        .frame(maxWidth: 190, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .help(citationHelp(c))
                }
            }
        }
    }

    private func citationHelp(_ c: Citation) -> String {
        c.excerpt.map(\.text).joined()
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if message.saved {
                Button("Saved", systemImage: "bookmark.fill") {}
                    .help("Saved to notes")
            } else {
                Button("Save to Note", systemImage: "bookmark") {}
                    .help("Save this reply to notes")
            }
            Divider().frame(height: 14).padding(.horizontal, 4)
            chatIconButton("doc.on.doc", "Copy reply")
            chatIconButton("hand.thumbsup", "Good response")
            chatIconButton("hand.thumbsdown", "Bad response")
            if isLast {
                chatIconButton("arrow.clockwise", "Regenerate")
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .foregroundStyle(.secondary)
    }

    private func chatIconButton(_ symbol: String, _ help: String) -> some View {
        Button(help, systemImage: symbol) {}
            .labelStyle(.iconOnly)
            .frame(width: 24, height: 22)
            .help(help)
    }

    private var followUps: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(message.followUps, id: \.self) { q in
                Button {} label: {
                    Label(q, systemImage: "arrow.turn.down.right")
                        .font(.callout)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.top, 2)
    }
}

/// ChatTypingIndicator is the streaming placeholder: three pulsing dots.
/// The resting frame shows graded dots so a snapshot reads as "typing".
private struct ChatTypingIndicator: View {
    var label: String

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.animation) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                            .opacity(0.35 + 0.65 * abs(sin(t * 3 + Double(i) * 0.9)))
                    }
                }
            }
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}

private struct ChatReplyError: View {
    var reason: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.bubble.fill")
                .foregroundStyle(.red)
                .font(.title3)
            VStack(alignment: .leading, spacing: 6) {
                Text("Couldn't finish this reply").font(.callout.weight(.semibold))
                Text(reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Retry", systemImage: "arrow.clockwise") {}
                        .keyboardShortcut("r", modifiers: .command)
                    Button("Edit Question") {}
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.red.opacity(0.08), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.red.opacity(0.25)))
    }
}

// MARK: - Empty state

private struct ChatWelcome: View {
    var workspace: Workspace

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Card(padding: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            EmojiTile(notebook: workspace.notebook, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(workspace.notebook.title)
                                    .font(.title3.weight(.semibold))
                                Text("\(workspace.sources.count) sources · Created \(shortDate(workspace.notebook.created))")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(chatOverview(workspace))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Save to Note", systemImage: "bookmark") {}
                            Button("Audio Overview", systemImage: "waveform") {}
                            Button("Mind Map", systemImage: ArtifactType.mindMap.symbol) {}
                        }
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !workspace.suggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Try asking")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(workspace.suggestions, id: \.self) { q in
                            Button {} label: {
                                HStack {
                                    Text(q).multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    Image(systemName: "arrow.up.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .contentShape(.rect)
                                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
        }
        .defaultScrollAnchor(.top)
    }
}

/// chatOverview is the notebook guide summary shown before the first
/// question. The sample notebook has a written one; others are built from
/// their source guides.
private func chatOverview(_ ws: Workspace) -> String {
    if ws.notebook.id == "agc" {
        return "These sources trace the Apollo Guidance Computer from hand-woven core rope memory to the software that flew Apollo 11. They explain how the Executive scheduled jobs by priority, why the rendezvous radar's counter interrupts overloaded the computer during powered descent, and how restart protection turned the resulting 1202 alarms into a recoverable event rather than an abort."
    }
    let topics = ws.sources.flatMap(\.topics).prefix(4)
    if topics.isEmpty {
        return "Your sources are still being read. A summary appears here when they finish processing."
    }
    return "These \(ws.sources.count) sources cover " + ListFormatter.localizedString(byJoining: topics.map { $0 }) + "."
}

// MARK: - Loading

private struct ChatHistorySkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(0..<2, id: \.self) { i in
                HStack {
                    Spacer()
                    RoundedRectangle(cornerRadius: 14).frame(width: i == 0 ? 280 : 200, height: 34)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<4, id: \.self) { j in
                        RoundedRectangle(cornerRadius: 4)
                            .frame(height: 10)
                            .frame(maxWidth: j == 3 ? 220 : .infinity)
                    }
                }
            }
            Spacer()
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading conversation…").font(.callout)
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(.secondary)
        }
        .foregroundStyle(.quaternary)
        .padding(20)
    }
}

// MARK: - Persona and quota

private struct ChatPersonaPill: View {
    var config: ChatConfig

    var body: some View {
        if config.goal != .standard || config.length != .standard {
            HStack(spacing: 6) {
                if config.goal != .standard {
                    Pill(text: config.goal == .learningGuide ? "Learning Guide" : "Custom persona",
                         symbol: config.goal == .learningGuide ? "graduationcap" : "person.crop.circle",
                         tint: .purple)
                }
                if config.length != .standard {
                    Pill(text: "\(config.length.label) replies", symbol: "text.alignleft", tint: .secondary)
                }
            }
            .help(config.goal == .custom ? config.customPrompt : config.goal.detail)
        }
    }
}

private struct ChatQuotaBanner: View {
    var failure: Failure

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: failure.symbol)
                .font(.title3)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(failure.title).font(.callout.weight(.semibold))
                Text(failure.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(failure.action) {}
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(12)
        .background(Color.orange.opacity(0.1), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.3)))
    }
}

// MARK: - Composer

private struct ChatComposer: View {
    @Binding var text: String
    var selected: Int
    var total: Int
    var isStreaming: Bool
    var disabledReason: String?

    private var disabled: Bool { disabledReason != nil }
    private var canSend: Bool { !disabled && !isStreaming && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
                TextField(disabledReason ?? "Ask about your sources…", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...6)
                    .disabled(disabled)
                HStack(spacing: 8) {
                    Button {} label: {
                        Label(total == 0 ? "No sources" : selected == total ? "All \(total) sources" : "\(selected) of \(total) sources",
                              systemImage: "checklist")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .disabled(total == 0)
                    .help("Choose which sources this chat uses")
                    Spacer()
                    if isStreaming {
                        Button {} label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 10, weight: .bold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop generating (⌘.)")
                    } else {
                        Button {} label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 12, weight: .bold))
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.circle)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canSend)
                        .help("Send (⌘↩)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(.background, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
            .opacity(disabled ? 0.7 : 1)

            Text("NotebookLM can be inaccurate; double-check its replies.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Previews

private func chatWorkspace(_ configure: (Workspace) -> Void = { _ in }) -> Workspace {
    let ws = Workspace()
    configure(ws)
    return ws
}

private let chatLongHistory: [ChatMessage] = SampleData.messages + [
    .user("m3", "What did Verb 16 Noun 68 display?"),
    ChatMessage(
        id: "m4", role: .model,
        spans: [
            AnswerSpan(text: "Verb 16 Noun 68 monitored the landing approach: "),
            AnswerSpan(text: "range to the landing site, time to ignition, and the velocity change still needed", citations: [1]),
            AnswerSpan(text: ". Aldrin called up this display during powered descent, which is part of why the extra load mattered."),
        ],
        citations: [
            Citation(number: 1, sourceID: "s-manual", passageID: "p-dsky", confidence: 0.93, excerpt: [
                CitationSegment(text: "Verb 16 Noun 68, for example, "),
                CitationSegment(text: "monitored range to the landing site, time to ignition, and velocity change.", emphasized: true),
            ]),
        ],
        followUps: ["How did the DSKY's verb-noun language work?", "Which other nouns were used during descent?"]),
]

#Preview("Chat") {
    ChatPane(workspace: chatWorkspace { $0.messages = chatLongHistory })
        .frame(width: 640, height: 740)
}

#Preview("Chat · Streaming") {
    ChatPane(workspace: chatWorkspace {
        var partial = SampleData.messages[1]
        partial.spans = Array(partial.spans.prefix(3))
        partial.state = .streaming
        partial.followUps = []
        partial.saved = false
        $0.messages = [SampleData.messages[0], partial]
    })
    .frame(width: 640, height: 560)
}

#Preview("Chat · Failed Reply") {
    ChatPane(workspace: chatWorkspace {
        $0.messages = SampleData.messages + [
            .user("m3", "What did Verb 16 Noun 68 display?"),
            ChatMessage(id: "m4", role: .model, spans: [],
                        state: .failed("The connection was interrupted before NotebookLM finished. Your question was kept.")),
        ]
    }, draft: "")
    .frame(width: 640, height: 640)
}

#Preview("Chat · Empty") {
    ChatPane(workspace: chatWorkspace { $0.messages = [] })
        .frame(width: 640, height: 640)
}

#Preview("Chat · No Sources") {
    ChatPane(workspace: .empty)
        .frame(width: 640, height: 520)
}

#Preview("Chat · Quota") {
    ChatPane(workspace: chatWorkspace { $0.chatState = .failed(.quota) })
        .frame(width: 640, height: 640)
}

#Preview("Chat · Loading") {
    ChatPane(workspace: chatWorkspace { $0.chatState = .loading })
        .frame(width: 640, height: 520)
}

#Preview("Chat · Error") {
    ChatPane(workspace: chatWorkspace { $0.chatState = .failed(.offline) })
        .frame(width: 640, height: 520)
}

#Preview("Chat · Learning Guide") {
    ChatPane(
        workspace: chatWorkspace {
            $0.config = ChatConfig(goal: .learningGuide, length: .longer)
            $0.messages = [
                .user("m1", "Explain the 1202 alarm to me."),
                ChatMessage(
                    id: "m2", role: .model,
                    spans: [
                        AnswerSpan(text: "Let's build it up in steps. First, a question for you: what do you think happens when a computer is asked to start more jobs than it has room to track? "),
                        AnswerSpan(text: "The AGC's Executive had a fixed number of core sets, one per job", citations: [1]),
                        AnswerSpan(text: ". Once you have a guess, we'll look at what restart protection did next."),
                    ],
                    citations: [Citation(number: 1, sourceID: "s-manual", passageID: "p-1202", confidence: 0.86, excerpt: SampleData.messages[1].citations[1].excerpt)],
                    followUps: ["It runs out of space and fails?", "Give me a hint"]),
            ]
        },
        draft: "It has to drop some of them")
    .frame(width: 640, height: 560)
}
