// AgentSession renders a real coding-agent session with the agentui
// elements. The data comes from cc's structured transcript:
//
//	ccrender -format turns SESSION > ~/tmp/swiftpreview/agentview/session.json
//	swiftpreview render -dep ../agentui/Primitives.swift -dep ../agentui/Chat.swift AgentSession.swift
//
// The view reloads the file when it changes, so re-running ccrender (or a
// loop around it) keeps a live session up to date. With no file it shows a
// small built-in sample.

import AppKit
import SwiftUI

// MARK: - Model

/// SessionTurn is one prompt and the agent's work in reply (cc's transcript.Turn).
struct SessionTurn: Decodable, Identifiable {
    var id = UUID()
    var user: String?
    var command: String?
    var steps: [SessionStep]
    var durationMs: Int?

    enum CodingKeys: String, CodingKey {
        case user, command, steps
        case durationMs = "duration_ms"
    }

    var prompt: String { user ?? command.map { "/" + $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) } ?? "" }
    var toolCount: Int { steps.filter { $0.kind == "tool" }.count }
    var failures: Int { steps.filter(\.failed).count }
}

/// SessionStep is one item of agent work (cc's transcript.Step).
struct SessionStep: Decodable, Identifiable {
    var id = UUID()
    var kind: String
    var text: String?
    var tool: String?
    var title: String?
    var command: String?
    var output: String?
    var more: Int?
    var failed = false
    var pending = false
    var agent: String?
    var items: [String]?

    enum CodingKeys: String, CodingKey {
        case kind, text, tool, title, command, output, more, failed, pending, agent, items
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        tool = try c.decodeIfPresent(String.self, forKey: .tool)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        output = try c.decodeIfPresent(String.self, forKey: .output)
        more = try c.decodeIfPresent(Int.self, forKey: .more)
        failed = try c.decodeIfPresent(Bool.self, forKey: .failed) ?? false
        pending = try c.decodeIfPresent(Bool.self, forKey: .pending) ?? false
        agent = try c.decodeIfPresent(String.self, forKey: .agent)
        items = try c.decodeIfPresent([String].self, forKey: .items)
    }
}

/// SessionSource watches a turns JSON file and reloads it when it changes.
@Observable
final class SessionSource {
    var turns: [SessionTurn] = []
    var path: String?
    var loadedAt: Date?
    var error: String?
    private var modified: Date?

    static let defaultPath = NSString(string: "~/tmp/swiftpreview/agentview/session.json").expandingTildeInPath

    init(path: String? = SessionSource.defaultPath, fallback: String = sampleSessionJSON) {
        if let path, FileManager.default.fileExists(atPath: path) {
            self.path = path
            reload()
        } else {
            turns = (try? JSONDecoder().decode([SessionTurn].self, from: Data(fallback.utf8))) ?? []
        }
    }

    /// reload rereads the file if its modification date moved.
    func reload() {
        guard let path else { return }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let mod = attrs?[.modificationDate] as? Date
        if mod != nil, mod == modified { return }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            turns = try JSONDecoder().decode([SessionTurn].self, from: data)
            modified = mod
            loadedAt = Date()
            error = nil
        } catch {
            self.error = "\(error)"
        }
    }

    var toolCount: Int { turns.reduce(0) { $0 + $1.toolCount } }
    var failures: Int { turns.reduce(0) { $0 + $1.failures } }
}

// MARK: - Steps

/// SessionToolRow is a tool call: running while pending, then a collapsible
/// call line with its output, destructive when it failed.
struct SessionToolRow: View {
    var step: SessionStep
    @Environment(\.theme) private var theme

    var body: some View {
        let title = shellLine ?? step.title ?? step.tool ?? "tool"
        if step.pending {
            TraceLine(status: .running) {
                TraceIcon(icon)
                TraceTitle("`\(clipped(title))`")
            }
        } else {
            TraceCollapsible(defaultOpen: step.failed) {
                TraceLine(status: step.failed ? .error : nil) {
                    TraceIcon(icon)
                    TraceTitle("\(step.failed ? "Failed " : "")`\(clipped(title))`")
                }
            } content: {
                VStack(alignment: .leading, spacing: 4) {
                    if let out = step.output, !out.isEmpty {
                        CodeBlock(out, size: .sm, variant: step.failed ? .destructive : .default, wrap: true)
                    }
                    if let more = step.more, more > 0 {
                        Text("… +\(more) lines").font(.caption).foregroundStyle(theme.mutedForeground)
                    }
                }
            }
        }
    }

    /// shellLine is a shell call as "$ command", without a leading
    /// "cd DIR &&" and cut at the first line.
    private var shellLine: String? {
        guard var cmd = step.command, !cmd.isEmpty else { return nil }
        cmd = cmd.replacing(#/^cd \S+ && /#, with: "")
        return "$ " + (cmd.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? cmd)
    }

    private var icon: String {
        switch step.tool ?? "" {
        case "Bash": "terminal"
        case "Read": "doc.text"
        case "Edit", "Write", "MultiEdit": "pencil"
        case "Grep", "Glob": "magnifyingglass"
        case "Agent", "Task": "person.2"
        case "WebFetch", "WebSearch": "globe"
        case let t where t.hasPrefix("mcp__"): "puzzlepiece.extension"
        default: "wrench.and.screwdriver"
        }
    }

    private func clipped(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "`", with: "'")
        return one.count > 140 ? String(one.prefix(139)) + "…" : one
    }
}

/// SessionStepView draws one step with the matching agentui element.
struct SessionStepView: View {
    var step: SessionStep
    @Environment(\.theme) private var theme

    var body: some View {
        switch step.kind {
        case "tool":
            SessionToolRow(step: step)
        case "thinking":
            TraceCollapsible {
                TraceLine {
                    TraceIcon("brain")
                    TraceTitle("Thought")
                }
            } content: {
                Text(step.text ?? "").foregroundStyle(theme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case "explore":
            TraceCollapsible {
                TraceLine {
                    TraceIcon("binoculars")
                    TraceTitle("Explored \(step.items?.count ?? 0) items")
                }
            } content: {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array((step.items ?? []).enumerated()), id: \.offset) { _, it in
                        Text(it).font(.system(.caption, design: .monospaced))
                    }
                }
            }
        case "questions":
            TraceLine {
                TraceIcon("questionmark.bubble")
                TraceTitle("Asked: \((step.items ?? []).joined(separator: " · "))")
            }
        default:
            EmptyView()
        }
    }
}

// MARK: - Turns

/// displayPrompt is a prompt as a person reads it: a collab-msg envelope
/// becomes "@SRC: body" and harness tags are dropped.
func displayPrompt(_ p: String) -> String {
    var s = p
    for tag in ["reply-via"] {
        while let a = s.range(of: "<\(tag)>"), let b = s.range(of: "</\(tag)>", range: a.upperBound..<s.endIndex) {
            s.removeSubrange(a.lowerBound..<b.upperBound)
        }
    }
    s = s.replacing(#/<collab-msg src="([^"]*)">\s*/#) { "@\($0.1): " }
    s = s.replacing(#/<\/?[a-z_-]+(\s[^>]*)?>/#, with: "")
    s = s.replacing(#/\n{3,}/#, with: "\n\n")
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// SessionTraceRun is a run of consecutive trace steps. A long run folds
/// all but its last steps under one "N earlier steps" row.
struct SessionTraceRun: View {
    var steps: [SessionStep]
    private let tail = 6

    var body: some View {
        Trace {
            if steps.count > tail + 2 {
                let early = steps.dropLast(tail)
                let failed = early.filter(\.failed).count
                TraceCollapsible {
                    TraceLine(status: failed > 0 ? .error : nil) {
                        TraceIcon("list.bullet")
                        TraceTitle("\(early.count) earlier steps" + (failed > 0 ? ", \(failed) failed" : ""))
                    }
                } content: {
                    Trace {
                        ForEach(Array(early)) { SessionStepView(step: $0) }
                    }
                }
                ForEach(steps.suffix(tail)) { SessionStepView(step: $0) }
            } else {
                ForEach(steps) { SessionStepView(step: $0) }
            }
        }
    }
}

/// SessionTurnView is the person's bubble, then the agent's work grouped
/// into runs: consecutive trace steps share one Trace, prose stands alone.
struct SessionTurnView: View {
    var turn: SessionTurn
    @Environment(\.theme) private var theme

    private enum Run: Identifiable {
        case trace([SessionStep])
        case prose(SessionStep)
        var id: UUID {
            switch self {
            case .trace(let s): s[0].id
            case .prose(let s): s.id
            }
        }
    }

    private var runs: [Run] {
        var out: [Run] = []
        var trace: [SessionStep] = []
        for s in turn.steps {
            switch s.kind {
            case "tool", "thinking", "explore", "questions":
                trace.append(s)
            default:
                if !trace.isEmpty { out.append(.trace(trace)); trace = [] }
                out.append(.prose(s))
            }
        }
        if !trace.isEmpty { out.append(.trace(trace)) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !turn.prompt.isEmpty {
                EndAligned { MessageBubble(clippedPrompt, variant: .muted) }
            }
            ForEach(runs) { run in
                switch run {
                case .trace(let steps):
                    SessionTraceRun(steps: steps)
                case .prose(let s):
                    prose(s)
                }
            }
            if let ms = turn.durationMs {
                Text("Worked for \(Duration.seconds(ms / 1000).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)))")
                    .font(.caption).foregroundStyle(theme.mutedForeground)
            }
        }
    }

    @ViewBuilder private func prose(_ s: SessionStep) -> some View {
        switch s.kind {
        case "text":
            VStack(alignment: .leading, spacing: 6) {
                if let agent = s.agent { Badge("subagent \(agent.prefix(8))", systemImage: "person.2", variant: .secondary) }
                ChatMarkdown(s.text ?? "")
            }
        case "error":
            Text(s.text ?? "error").foregroundStyle(theme.destructive)
        case "notice":
            Label(s.text ?? "", systemImage: "sparkles")
                .font(.caption).foregroundStyle(theme.mutedForeground)
                .lineLimit(3)
        case "image":
            Label("image", systemImage: "photo").font(.caption).foregroundStyle(theme.mutedForeground)
        default:
            EmptyView()
        }
    }

    private var clippedPrompt: String {
        let p = displayPrompt(turn.prompt)
        return p.count > 600 ? String(p.prefix(599)) + "…" : p
    }
}

// MARK: - Session

/// AgentSessionView is a whole session: a header with counts, a turn
/// index, and the transcript, following the newest turn as the file grows.
struct AgentSessionView: View {
    @State private var source: SessionSource
    @State private var selected: SessionTurn.ID?
    @State private var follow = true
    @State private var showAll = false
    @Environment(\.theme) private var theme

    /// window is how many of the latest turns render before "Show earlier".
    private let window = 6

    init(source: SessionSource = SessionSource()) {
        _source = State(initialValue: source)
    }

    private var shown: ArraySlice<SessionTurn> {
        showAll ? source.turns[...] : source.turns.suffix(window)
    }

    var body: some View {
        HStack(spacing: 0) {
            index.frame(width: 220)
            Separator(vertical: true)
            VStack(spacing: 0) {
                header
                Separator()
                transcript
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                source.reload()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle").foregroundStyle(theme.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.path.map { ($0 as NSString).lastPathComponent } ?? "Sample session").font(.headline)
                Text("\(source.turns.count) turns · \(source.toolCount) tool calls · \(source.failures) failed")
                    .font(.caption).foregroundStyle(theme.mutedForeground).monospacedDigit()
            }
            Spacer()
            if let err = source.error {
                Badge("reload failed", systemImage: "exclamationmark.triangle", variant: .destructive).help(err)
            }
            Toggle("Follow", isOn: $follow).toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var index: some View {
        ScrollViewReader { proxy in
            List(selection: $selected) {
                ForEach(Array(source.turns.enumerated()), id: \.element.id) { i, t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.prompt.isEmpty ? "(before first prompt)" : displayPrompt(t.prompt))
                            .lineLimit(2).font(.callout)
                        HStack(spacing: 6) {
                            Text("#\(i + 1)")
                            Text("\(t.toolCount) tools")
                            if t.failures > 0 {
                                Text("\(t.failures) failed").foregroundStyle(theme.destructive)
                            }
                        }
                        .font(.caption2).foregroundStyle(theme.mutedForeground).monospacedDigit()
                    }
                    .tag(t.id)
                    .id(t.id)
                }
            }
            .listStyle(.sidebar)
            .onChange(of: source.turns.count) { _, _ in
                if follow, let last = source.turns.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if !showAll, source.turns.count > window {
                        Button("Show \(source.turns.count - window) earlier turns") { showAll = true }
                            .buttonStyle(ShadcnButtonStyle(variant: .outline, size: .sm))
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(shown) { t in
                        SessionTurnView(turn: t).id(t.id)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(24)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onChange(of: selected) { _, id in
                guard let id else { return }
                if !shown.contains(where: { $0.id == id }) { showAll = true }
                withAnimation { proxy.scrollTo(id, anchor: .top) }
            }
            .onChange(of: source.loadedAt) { _, _ in
                if follow { withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
        }
    }
}

// MARK: - Sample

/// sampleSessionJSON is a short session in ccrender -format turns form,
/// shown when no exported session file exists.
let sampleSessionJSON = #"""
[
  {"user": "Add a -timeout flag to cmd/fetch.", "duration_ms": 41000, "steps": [
    {"kind": "thinking", "text": "I need to see how cmd/fetch parses its flags before adding a timeout."},
    {"kind": "tool", "tool": "Bash", "title": "Bash(rg -n \"flag\\.|http\\.Get\" cmd/fetch)", "command": "rg -n \"flag\\.|http\\.Get\" cmd/fetch",
     "output": "cmd/fetch/main.go:21:\turl := flag.String(\"url\", \"\", \"URL to fetch\")\ncmd/fetch/main.go:34:\tresp, err := http.Get(*url)"},
    {"kind": "tool", "tool": "Read", "title": "Read(cmd/fetch/main.go)", "output": "Read 58 lines"},
    {"kind": "tool", "tool": "Edit", "title": "Edit(cmd/fetch/main.go)", "output": "Updated cmd/fetch/main.go"},
    {"kind": "text", "text": "`cmd/fetch` called `http.Get` with no deadline. I added a `-timeout` flag and built the request with `http.NewRequestWithContext`:\n\n```go\nctx, cancel := context.WithTimeout(context.Background(), *timeout)\ndefer cancel()\n```"}
  ]},
  {"user": "Run the tests before I ship it.", "duration_ms": 33000, "steps": [
    {"kind": "tool", "tool": "Bash", "title": "Bash(go test ./...)", "command": "go test ./...", "failed": true,
     "output": "--- FAIL: TestFetchTimeout (30.01s)\n    main_test.go:48: got context deadline exceeded after 30s, want 50ms\nFAIL\texample.com/fetch/cmd/fetch\t30.415s"},
    {"kind": "tool", "tool": "Edit", "title": "Edit(cmd/fetch/main_test.go)", "output": "Updated cmd/fetch/main_test.go"},
    {"kind": "tool", "tool": "Bash", "title": "Bash(go test ./...)", "command": "go test ./...",
     "output": "ok  \texample.com/fetch/cmd/fetch\t0.412s\nok  \texample.com/fetch/internal/httpx\t1.087s"},
    {"kind": "text", "text": "The test waited the full 30 seconds because it never set `-timeout`. It now passes `-timeout=50ms`, and everything passes."}
  ]},
  {"user": "Ship it.", "steps": [
    {"kind": "tool", "tool": "Bash", "title": "Bash(git push)", "command": "git push", "pending": true}
  ]}
]
"""#

// MARK: - Previews

/// SessionSurface sizes a preview root on the theme background.
struct SessionSurface: ViewModifier {
    var width: CGFloat
    var height: CGFloat
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.ui(.sm))
            .foregroundStyle(theme.foreground)
            .frame(width: width, height: height, alignment: .topLeading)
            .background(theme.background)
    }
}

#Preview("Agent session") {
    AgentSessionView()
        .modifier(SessionSurface(width: 1100, height: 760))
}

#Preview("Agent session · Sample") {
    AgentSessionView(source: SessionSource(path: nil))
        .modifier(SessionSurface(width: 1000, height: 640))
}
