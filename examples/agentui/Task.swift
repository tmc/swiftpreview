// Task is the AI Elements Task: the steps an agent takes, shown as they
// happen. Each task is a TraceCollapsible whose title is what the agent is
// doing (present tense while it runs) or what it did (past tense when done),
// with its steps nested in a Trace.
//
// See https://ui.shadcn.com/docs/ai-elements/base/task.

import SwiftUI

/// TaskStep is one step under a task: a search, a read or an edit.
struct TaskStep: Identifiable {
    var id: String { title }
    var title: String
    var systemImage: String
    var description: String?
    var status: TraceStatus?
    /// active is the present-tense title shown while the step runs.
    var active: String?
}

/// TaskItem is one task with its title in both tenses.
struct TaskItem: Identifiable {
    var id: String
    var running: String
    var done: String
    var failed: String?
    var steps: [TaskStep]

    /// status derives the task status from its steps.
    var status: TraceStatus? {
        if steps.contains(where: { $0.status == .error }) { return .error }
        if steps.contains(where: { $0.status == .running }) { return .running }
        return nil
    }

    var title: String {
        switch status {
        case .running: running
        case .error: failed ?? "Failed: \(running)"
        default: done
        }
    }
}

/// TaskStepLine renders one step with its icon, or a spinner while it runs.
struct TaskStepLine: View {
    var step: TaskStep

    var body: some View {
        TraceLine(status: step.status) {
            if step.status == .running {
                TraceIcon { Spinner(size: 13) }
            } else {
                TraceIcon(step.status == .error ? "exclamationmark.circle" : step.systemImage)
            }
            if step.status == .running {
                TraceTitle(step.active ?? step.title)
            } else {
                TraceTitle(step.title)
                if let d = step.description { TraceDescription(d) }
            }
        }
        .traceHoverable()
    }
}

/// TaskView is one collapsible task. It stays open while it runs and
/// closes when done, unless the user toggles it.
struct TaskView: View {
    var task: TaskItem
    @State private var open: Bool?

    var body: some View {
        let running = task.status == .running
        TraceCollapsible(isOpen: Binding(get: { open ?? running }, set: { open = $0 })) {
            TraceLine(status: task.status) { TraceTitle(task.title) }
        } content: {
            Trace {
                ForEach(task.steps) { TaskStepLine(step: $0) }
            }
        }
    }
}

/// TaskList is a Trace of tasks.
struct TaskList: View {
    var tasks: [TaskItem]

    var body: some View {
        Trace {
            ForEach(tasks) { TaskView(task: $0) }
        }
    }
}

// MARK: - Demo content

private let findSteps = [
    TaskStep(title: "Searched for `http.Client{`", systemImage: "magnifyingglass", description: "3 results",
             active: "Searching for `http.Client{`"),
    TaskStep(title: "Read internal/fetch/client.go", systemImage: "doc.text", active: "Reading internal/fetch/client.go"),
    TaskStep(title: "Read cmd/fetch/main.go", systemImage: "doc.text", active: "Reading cmd/fetch/main.go"),
]

private let editSteps = [
    TaskStep(title: "Edited internal/fetch/client.go", systemImage: "pencil", description: "+9 −2",
             active: "Editing internal/fetch/client.go"),
    TaskStep(title: "Edited cmd/fetch/main.go", systemImage: "pencil", description: "+4 −1",
             active: "Editing cmd/fetch/main.go"),
]

private func findTask(_ steps: [TaskStep]) -> TaskItem {
    TaskItem(id: "find", running: "Finding the HTTP client", done: "Found the HTTP client",
             steps: steps)
}

private func editTask(_ steps: [TaskStep]) -> TaskItem {
    TaskItem(id: "edit", running: "Adding the request timeout", done: "Added the request timeout",
             failed: "Failed to add the request timeout", steps: steps)
}

/// taskScript returns the tasks as they stand after n streamed steps.
private func taskScript(_ n: Int) -> [TaskItem] {
    let all = findSteps + editSteps
    var shown = Array(all.prefix(n))
    if n < all.count {
        shown.append(all[n])
        shown[shown.count - 1].status = .running
    }
    let find = Array(shown.prefix(findSteps.count))
    let edit = Array(shown.dropFirst(findSteps.count))
    var tasks = [findTask(find)]
    if !edit.isEmpty { tasks.append(editTask(edit)) }
    return tasks
}

private let taskStepCount = findSteps.count + editSteps.count

// MARK: - Chat chrome

/// TaskChat lays out a user prompt, the agent's tasks and its reply.
private struct TaskChat<Content: View>: View {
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
                    .transition(.opacity)
            }
        }
    }
}

private let taskPrompt = "Add a 10 second timeout to the HTTP client in `cmd/fetch`."
private let taskReply = "Set `Timeout: 10 * time.Second` on the client in `internal/fetch/client.go` and added a `-timeout` flag to `cmd/fetch/main.go` that overrides it."

/// TaskDemo replays the agent streaming its steps.
private struct TaskDemo: View {
    @State private var step = taskStepCount
    @State private var player: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            TaskChat(prompt: taskPrompt, reply: step >= taskStepCount ? taskReply : nil) {
                TaskList(tasks: taskScript(step))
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
        step = 0
        player = Task {
            for i in 1...taskStepCount {
                try? await Task.sleep(for: .milliseconds(900))
                if Task.isCancelled { return }
                withAnimation(.easeInOut(duration: 0.2)) { step = i }
            }
        }
    }
}

// MARK: - Previews

private let runningTasks = taskScript(4)

private let failedTasks: [TaskItem] = {
    var edit = editSteps
    edit[1] = TaskStep(title: "Failed to edit cmd/fetch/main.go", systemImage: "pencil",
                       description: "file changed on disk", status: .error)
    return [findTask(findSteps), editTask(edit)]
}()

private let manyTasks: [TaskItem] = [
    findTask(findSteps),
    editTask(editSteps),
    TaskItem(id: "test", running: "Running the tests", done: "Ran the tests", steps: [
        TaskStep(title: "Ran `go test ./internal/fetch`", systemImage: "terminal", description: "0.8s"),
        TaskStep(title: "Ran `go vet ./...`", systemImage: "terminal", description: "2.1s"),
        TaskStep(title: "Ran `go test -race ./...`", systemImage: "terminal", status: .running,
                 active: "Running `go test -race ./...`"),
    ]),
]

#Preview("Task") {
    TaskDemo()
        .previewSurface(height: 300)
}

#Preview("Task · Running") {
    TaskChat(prompt: taskPrompt, reply: nil) {
        TaskList(tasks: runningTasks)
    }
    .previewSurface(height: 240)
}

#Preview("Task · Error") {
    TaskChat(prompt: taskPrompt, reply: "I couldn't save `cmd/fetch/main.go` because it changed on disk while I was editing. Reload it and I'll try again.") {
        Trace {
            TaskView(task: failedTasks[0])
            TraceCollapsible(defaultOpen: true) {
                TraceLine(status: failedTasks[1].status) { TraceTitle(failedTasks[1].title) }
            } content: {
                Trace { ForEach(failedTasks[1].steps) { TaskStepLine(step: $0) } }
            }
        }
    }
    .previewSurface(height: 260)
}

#Preview("Task · Several") {
    TaskChat(prompt: "Add a timeout to the client and make sure nothing races.", reply: nil) {
        TaskList(tasks: manyTasks)
    }
    .previewSurface(height: 240)
}
