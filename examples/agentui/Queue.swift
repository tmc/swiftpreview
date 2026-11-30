// Queue is the AI Elements Queue: the agent's todo list in two
// collapsible sections, To do and Completed. The icon on each todo shows
// its status, and a todo moves to Completed when it is done.
//
// See https://ui.shadcn.com/docs/ai-elements/base/queue.

import SwiftUI

/// QueueTodoStatus is a todo's status as the agent writes it.
enum QueueTodoStatus: Equatable { case pending, inProgress, completed }

/// QueueTodo is one entry in the agent's todo list.
struct QueueTodo: Identifiable {
    var id: String { title }
    var title: String
    var status: QueueTodoStatus = .pending
    var description: String?

    var systemImage: String {
        switch status {
        case .pending: "circle"
        case .inProgress: "smallcircle.filled.circle"
        case .completed: "checkmark.circle"
        }
    }
}

/// QueueTodoLine is one todo. A todo with a description opens to show it.
struct QueueTodoLine: View {
    var todo: QueueTodo
    var streaming: Bool

    var body: some View {
        if let description = todo.description {
            TraceCollapsible {
                line
            } content: {
                Text(AttributedString.inlineMarkdown(description))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            line
        }
    }

    private var line: some View {
        // The in-progress todo shimmers only while the chat streams.
        TraceLine(status: todo.status == .inProgress && streaming ? .running : nil) {
            TraceIcon { QueueTodoIcon(todo: todo, streaming: streaming) }
            TraceTitle(todo.title)
        }
    }
}

/// QueueTodoIcon is a todo's status symbol. It morphs with a replace
/// effect when the status changes, pulses while the todo is in progress
/// and the chat streams, and bounces once when a todo completes in place.
/// QueueList moves a completed todo to its own section, where it fades in
/// as a new row instead.
struct QueueTodoIcon: View {
    var todo: QueueTodo
    var streaming: Bool
    @State private var completions = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: todo.systemImage)
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.pulse, options: .repeating,
                          isActive: todo.status == .inProgress && streaming && !reduceMotion)
            .symbolEffect(.bounce, value: completions)
            .animation(Motion.snappy, value: todo.status)
            .onChange(of: todo.status) { _, s in
                if s == .completed && !reduceMotion { completions += 1 }
            }
    }
}

/// QueueSectionLabel is a section's trigger: an icon and a count whose
/// digits roll as todos move between sections.
struct QueueSectionLabel: View {
    var count: Int
    var noun: String
    var systemImage: String

    var body: some View {
        TraceLine {
            TraceIcon(systemImage)
            Text("\(count) \(noun)").numericRoll(count)
        }
    }
}

/// QueueSection is one collapsible section: a count label over its todos.
/// It follows defaultOpen until the user opens or closes it, so a section
/// that should open (Completed, once nothing is left to do) slides open.
struct QueueSection: View {
    var noun: String
    var systemImage: String
    var todos: [QueueTodo]
    var streaming: Bool
    var defaultOpen: Bool
    @State private var open: Bool?

    var body: some View {
        TraceCollapsible(isOpen: Binding(get: { open ?? defaultOpen }, set: { open = $0 })) {
            QueueSectionLabel(count: todos.count, noun: noun, systemImage: systemImage)
        } content: {
            Trace {
                ForEach(Array(todos.enumerated()), id: \.element.id) { i, todo in
                    QueueTodoLine(todo: todo, streaming: streaming)
                        .staggeredAppear(index: i)
                }
            }
        }
    }
}

/// QueueList splits todos into To do and Completed, hiding an empty section.
/// To do starts open and Completed starts closed.
struct QueueList: View {
    var todos: [QueueTodo]
    var streaming = false
    var completedOpen = false

    var body: some View {
        let open = todos.filter { $0.status != .completed }
        let done = todos.filter { $0.status == .completed }
        Trace {
            if !open.isEmpty {
                QueueSection(noun: "to do", systemImage: "checklist.unchecked",
                             todos: open, streaming: streaming, defaultOpen: true)
                    .appearTransition()
            }
            if !done.isEmpty {
                QueueSection(noun: "completed", systemImage: "checklist.checked",
                             todos: done, streaming: streaming, defaultOpen: completedOpen || open.isEmpty)
                    .appearTransition()
            }
        }
    }
}

// MARK: - Demo content

private let loggingTodos = [
    "Replace `log.Printf` with `slog` in internal/server",
    "Add a request ID middleware",
    "Log the status and duration of each request",
    "Update the handler tests to capture logs",
]

/// queueScript returns the todo list after n todos are done.
private func queueScript(_ n: Int) -> [QueueTodo] {
    loggingTodos.enumerated().map { i, title in
        let status: QueueTodoStatus = i < n ? .completed : (i == n ? .inProgress : .pending)
        return QueueTodo(title: title, status: status)
    }
}

private let queuePrompt = "Switch the server to structured logging."
private let queueReply = "The server logs with `slog` now. Each request gets an `X-Request-ID` and one log line with its status and duration."

/// QueueChat lays out a user prompt, the queue and the agent's reply.
struct QueueChat<Content: View>: View {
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

/// QueueDemo replays the agent working through its todos.
struct QueueDemo: View {
    @State private var done = loggingTodos.count
    @State private var player: Task<Void, Never>?

    var body: some View {
        let finished = done >= loggingTodos.count
        VStack(alignment: .leading, spacing: 16) {
            QueueChat(prompt: queuePrompt, reply: finished ? queueReply : nil) {
                QueueList(todos: queueScript(done), streaming: !finished)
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
        withMotion(Motion.smooth) { done = 0 }
        player = Task {
            for i in 1...loggingTodos.count {
                try? await Task.sleep(for: .milliseconds(1200))
                if Task.isCancelled { return }
                withMotion(Motion.smooth) { done = i }
            }
        }
    }
}

// MARK: - Previews

private let describedTodos = [
    QueueTodo(title: "Fix the flaky `TestServeTimeout`", status: .inProgress,
              description: "It sleeps 50ms and expects the deadline to fire; on a loaded CI runner the handler finishes first."),
    QueueTodo(title: "Add `-race` to the CI test step"),
    QueueTodo(title: "Bump `golang.org/x/net` to v0.31.0",
              description: "Fixes the HTTP/2 rapid reset handling we hit in `internal/proxy`."),
    QueueTodo(title: "Write the release notes for v1.4.0", status: .completed),
    QueueTodo(title: "Tag v1.4.0-rc.1", status: .completed),
]

/// QueueDescriptionsDemo opens the first described todo so its text shows.
struct QueueDescriptionsDemo: View {
    var body: some View {
        let open = describedTodos.filter { $0.status != .completed }
        let done = describedTodos.filter { $0.status == .completed }
        Trace {
            TraceCollapsible(defaultOpen: true) {
                QueueSectionLabel(count: open.count, noun: "to do", systemImage: "checklist.unchecked")
            } content: {
                Trace {
                    TraceCollapsible(defaultOpen: true) {
                        TraceLine {
                            TraceIcon { QueueTodoIcon(todo: open[0], streaming: false) }
                            TraceTitle(open[0].title)
                        }
                    } content: {
                        Text(AttributedString.inlineMarkdown(open[0].description ?? ""))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(open.dropFirst().enumerated()), id: \.element.id) { i, todo in
                        QueueTodoLine(todo: todo, streaming: false).staggeredAppear(index: i + 1)
                    }
                }
            }
            QueueSection(noun: "completed", systemImage: "checklist.checked",
                         todos: done, streaming: false, defaultOpen: false)
        }
    }
}

#Preview("Queue") {
    QueueDemo()
        .previewSurface(height: 340)
}

#Preview("Queue · In progress") {
    QueueChat(prompt: queuePrompt, reply: nil) {
        QueueList(todos: queueScript(2), streaming: true, completedOpen: true)
    }
    .previewSurface(height: 280)
}

#Preview("Queue · Descriptions") {
    QueueDescriptionsDemo()
        .previewSurface(height: 240)
}

#Preview("Queue · Stopped") {
    QueueChat(prompt: queuePrompt, reply: "Stopped. Two todos are left; say **continue** to pick up from the request logging.") {
        QueueList(todos: queueScript(2), streaming: false)
    }
    .previewSurface(height: 260)
}
