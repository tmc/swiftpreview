// Confirmation ports shadcn/ui AI Elements Confirmation
// (https://ui.shadcn.com/docs/ai-elements/base/confirmation): asks for
// approval before a tool runs. The question is an outline Item with Deny
// and Approve; once answered, the call becomes a Tool line.
//
// Built from Primitives.swift: Button, Trace and TraceLine. Render with:
//
//	swiftpreview render -dep Primitives.swift -name Confirmation Confirmation.swift

import SwiftUI

// MARK: - Item

/// ConfirmationItem is shadcn's Item with variant="outline" size="sm":
/// icon media, a title and optional description, and trailing actions.
struct ConfirmationItem<Actions: View>: View {
    var systemImage: String
    var title: String
    var description: String?
    let actions: Actions
    @Environment(\.theme) private var theme

    init(systemImage: String = "terminal", title: String, description: String? = nil,
         @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.title = title
        self.description = description
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: description == nil ? .center : .top, spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13))
                .frame(width: 16, height: 16)
                .padding(.top, description == nil ? 0 : 2)
            ConfirmationText(title: title, description: description)
            HStack(spacing: 8) { actions }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .hairline(radius: Theme.radius)
    }
}

/// ConfirmationText is the Item's content column: title and description.
struct ConfirmationText: View {
    var title: String
    var description: String?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AttributedString.inlineMarkdown(title))
                .font(.ui(.sm, .medium))
                .lineLimit(1)
            if let description {
                Text(AttributedString.inlineMarkdown(description))
                    .font(.ui(.sm))
                    .foregroundStyle(theme.mutedForeground)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// ConfirmationActions is the Deny / Approve pair.
struct ConfirmationActions: View {
    var onAnswer: (Bool) -> Void

    var body: some View {
        Button("Deny") { onAnswer(false) }
            .buttonStyle(.shadcn(.outline, size: .sm))
        Button("Approve") { onAnswer(true) }
            .buttonStyle(.shadcn(.default, size: .sm))
    }
}

// MARK: - Request

/// ConfirmationPhase is where one approval is: asked, then running and
/// done if approved, or denied.
enum ConfirmationPhase: Equatable { case requested, running, approved, denied }

/// ConfirmationRequest is one tool call that needs approval.
struct ConfirmationRequest: Identifiable {
    var id: String
    var systemImage = "terminal"
    var verb = "Run"
    var past = "Ran"
    var running = "Running"
    var denied = "Denied"
    var target: String
    var description: String?
    var reply: (approved: String, denied: String)
}

/// ConfirmationResult is the Tool line an answered request becomes.
struct ConfirmationResult: View {
    var request: ConfirmationRequest
    var phase: ConfirmationPhase

    var body: some View {
        TraceLine(status: phase == .running ? .running : nil) {
            TraceIcon { ConfirmationResultIcon(systemImage: request.systemImage, phase: phase) }
            TraceTitle("\(verb) `\(request.target)`")
        }
    }

    private var verb: String {
        switch phase {
        case .running: request.running
        case .denied: request.denied
        default: request.past
        }
    }
}

/// ConfirmationResultIcon is the result line's glyph: a spinner while
/// the approved call runs, swapping to the request's icon, which bounces
/// once when the call finishes.
struct ConfirmationResultIcon: View {
    var systemImage: String
    var phase: ConfirmationPhase
    @State private var bounces = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if phase == .running {
                Spinner(size: 13).transition(Motion.swap(reduceMotion: reduceMotion))
            } else {
                Image(systemName: phase == .denied ? "nosign" : systemImage)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: bounces)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.snappy, value: phase)
        .onChange(of: phase) { _, p in
            if p == .approved && !reduceMotion { bounces += 1 }
        }
    }
}

/// ConfirmationBlock shows a request as a question until answered, then
/// as its trace line. The question fades and settles into the line in
/// place rather than stacking above it.
struct ConfirmationBlock: View {
    var request: ConfirmationRequest
    @Binding var phase: ConfirmationPhase
    var showDescription = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if phase == .requested {
                ConfirmationItem(systemImage: request.systemImage,
                                 title: "\(request.verb) `\(request.target)`?",
                                 description: showDescription ? request.description : nil) {
                    ConfirmationActions(onAnswer: answer)
                }
                .transition(question)
            } else {
                Trace { ConfirmationResult(request: request, phase: phase) }
                    .appearTransition(from: .top, distance: 4)
            }
        }
    }

    // question scales down a touch toward its top edge as it goes, so
    // the answered card reads as folding into the line.
    private var question: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
    }

    private func answer(_ approved: Bool) {
        withMotion(Motion.smooth) { phase = approved ? .running : .denied }
        guard approved else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            withMotion(Motion.smooth) { phase = .approved }
        }
    }
}

// MARK: - Chat chrome

/// ConfirmationComposer is the demo's prompt input: a bordered field
/// with a send button.
struct ConfirmationComposer: View {
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Send message", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(.sm))
                .lineLimit(1...4)
                .padding(.vertical, 6)
                .focused($focused)
            Button { withMotion(Motion.snappy) { text = "" } } label: {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.shadcn(.default, size: .iconSm))
            .disabled(text.isEmpty)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL)
            .fill(theme.isDark ? Color.white.opacity(0.045) : theme.background))
        .hairline(radius: Theme.radiusXL, color: focused ? theme.ring : theme.input)
        .animation(Motion.hover, value: focused)
        .focusRing(focused, radius: Theme.radiusXL)
    }
}

/// ConfirmationUserMessage is the right-aligned user turn.
struct ConfirmationUserMessage: View {
    var text: String

    var body: some View {
        MessageRow(align: .end) { MessageBubble(text, variant: .secondary) }
    }
}

/// ConfirmationReply is the assistant's plain-text answer.
struct ConfirmationReply: View {
    var text: String

    var body: some View {
        Text(AttributedString.inlineMarkdown(text))
            .lineSpacing(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Demo

private let cleanBin = ConfirmationRequest(
    id: "bin", target: "rm -rf ./bin",
    description: "The command runs in `~/src/pool`.",
    reply: ("Removed `./bin`. The next `go build -o bin/` recreates it.",
            "Okay, I left `./bin` in place."))

/// ConfirmationDemo is the docs demo: the user asks to clean the build
/// folder, the agent asks before rm -rf, and the answer turns into a
/// Tool line followed by the agent's reply.
struct ConfirmationDemo: View {
    @State var phase: ConfirmationPhase = .requested
    var showDescription = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ConfirmationUserMessage(text: "Clean up the build folder.")
            ConfirmationBlock(request: cleanBin, phase: $phase, showDescription: showDescription)
            if phase == .approved || phase == .denied {
                ConfirmationReply(text: phase == .approved ? cleanBin.reply.approved : cleanBin.reply.denied)
                    .appearTransition()
            }
            Spacer(minLength: 0)
            ConfirmationComposer()
        }
        .frame(maxWidth: 480, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Queue

private let queueRequests: [ConfirmationRequest] = [
    ConfirmationRequest(id: "edit", systemImage: "pencil", verb: "Edit", past: "Edited",
                        running: "Editing", denied: "Skipped edit to",
                        target: "internal/pool/pool.go",
                        description: "Guard `Put` against a nil buffer. +12 −3",
                        reply: ("", "")),
    ConfirmationRequest(id: "test", target: "go test -race ./internal/pool/...",
                        description: "Runs the race detector on the pool package.",
                        reply: ("", "")),
    ConfirmationRequest(id: "push", systemImage: "arrow.up.circle", verb: "Push", past: "Pushed",
                        running: "Pushing", denied: "Did not push",
                        target: "fix/pool-nil-put",
                        description: "Pushes 2 commits to `origin`.",
                        reply: ("", "")),
]

/// ConfirmationQueue stacks several pending approvals, each with a
/// description; answering one turns just that one into a line.
struct ConfirmationQueue: View {
    @State var phases: [ConfirmationPhase]

    init(phases: [ConfirmationPhase] = [.approved, .requested, .requested]) {
        _phases = State(initialValue: phases)
    }

    private var pending: Int { phases.filter { $0 == .requested }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ConfirmationUserMessage(text: "Fix the nil `Put` panic, test it, and push the branch.")
                .padding(.bottom, 6)
            ForEach(queueRequests.indices, id: \.self) { i in
                ConfirmationBlock(request: queueRequests[i], phase: $phases[i], showDescription: true)
                    .staggeredAppear(index: i)
            }
            ConfirmationPendingCount(count: pending)
        }
        .frame(maxWidth: 480, alignment: .topLeading)
        .frame(maxWidth: .infinity)
    }
}

/// ConfirmationPendingCount is the muted tally under a queue; the number
/// rolls as approvals are answered and the line fades out at zero.
struct ConfirmationPendingCount: View {
    var count: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .leading) {
            if count > 0 {
                Text("\(count) awaiting approval")
                    .numericRoll(count)
                    .appearTransition(from: .top, distance: 4)
            }
        }
        .font(.ui(.xs))
        .foregroundStyle(theme.mutedForeground)
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: count == 0)
    }
}

// MARK: - Previews

#Preview("Confirmation") {
    ConfirmationDemo()
        .previewSurface(height: 260)
}

#Preview("Confirmation · Description") {
    ConfirmationDemo(showDescription: true)
        .previewSurface(height: 260)
}

#Preview("Confirmation · Running") {
    ConfirmationDemo(phase: .running)
        .previewSurface(height: 260)
}

#Preview("Confirmation · Approved") {
    ConfirmationDemo(phase: .approved)
        .previewSurface(height: 260)
}

#Preview("Confirmation · Denied") {
    ConfirmationDemo(phase: .denied)
        .previewSurface(height: 260)
}

#Preview("Confirmation · Queue") {
    ConfirmationQueue()
        .previewSurface(height: 360)
}
