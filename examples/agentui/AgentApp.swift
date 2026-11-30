// AgentApp is the composed coding-agent window: a session sidebar, the
// transcript with the run bar and composer, an inspector with Changes,
// Terminal, Files and Tasks, a status bar and toasts.
//
// A ~20 s script plays on appear. The user asks for a fix to a race in
// internal/pool; the agent reasons, reads files, asks to run go test,
// sees it fail, edits, shows the diff, reruns the tests and sums up.
//
//	swiftpreview render -width 1280 -height 800 -frames 3s,8s,12s,16s,20s \
//	    -dep Primitives.swift -dep AppChrome.swift ... AgentApp.swift
//
// Dependencies: Primitives, AppChrome, Composer, RunControl, Permissions,
// DiffReview, LiveTerminal, FileTree, Transcript, Reasoning, Plan,
// Subagent, Terminal and Queue.

import SwiftUI

// MARK: - Model

/// AgentAppTab is an inspector page.
enum AgentAppTab: String, CaseIterable, Hashable {
    case changes = "Changes", terminal = "Terminal", files = "Files", tasks = "Tasks"

    var systemImage: String {
        switch self {
        case .changes: "plusminus"
        case .terminal: "terminal"
        case .files: "folder"
        case .tasks: "checklist"
        }
    }
}

/// AgentAppItemKind is what one transcript row shows.
enum AgentAppItemKind {
    case user(String)
    case reasoning(String, running: Bool)
    case plan
    case tools([TranscriptToolCall])
    case subagent(SubagentRun)
    case permission
    case terminal(TerminalCommand, running: Bool)
    case assistant(String, streaming: Bool)
}

/// AgentAppItem is one transcript row. at is when it appeared, which
/// paces streaming text and terminal output.
struct AgentAppItem: Identifiable {
    var id: String
    var at: Date
    var kind: AgentAppItemKind
}

/// AgentAppLayout sizes the window's columns.
enum AgentAppLayout {
    /// standard is the everyday layout: sidebar, transcript, inspector.
    case standard
    /// review collapses the sidebar and widens the inspector on Changes.
    case review

    var inspectorWidth: CGFloat { self == .review ? 640 : 432 }
    var sidebarCollapsed: Bool { self == .review }
}

/// AgentAppStep is one scripted change, applied at seconds from the start.
struct AgentAppStep {
    var at: Double
    var animation: Animation
    var apply: @MainActor (AgentAppScenario) -> Void
}

/// AgentAppScenario is the state of the scripted session. advance(to:)
/// applies every step due by then inside withMotion; steps far behind
/// the clock (a preview that starts mid-script) apply without animation.
@MainActor @Observable
final class AgentAppScenario {
    let origin: Date
    var items: [AgentAppItem] = []
    var running = false
    var turnStart: Date
    var turnEnd: Date?
    var activity = RunControlActivity("Thinking")
    var tokens = 41_200
    var tab: AgentAppTab = .changes
    var planStates: [PlanStepState] = Array(repeating: .pending, count: agentAppPlanSteps.count)
    var choice: PermissionChoice = .once
    var outcome: PermissionOutcome?
    var terminalRun = 0
    var terminalRunning = false
    var sessionState: ChromeSessionState = .idle
    var sessionActivity: String?
    var lruState: ChromeSessionState = .running
    var lruUnread = false
    var toasts: [ChromeToast] = []
    /// catchingUp is set while steps apply without animation.
    private(set) var catchingUp = false
    let composer: ComposerModel
    let diff: DiffReviewModel
    private let steps: [AgentAppStep]
    private var applied = 0
    private let showsToasts: Bool

    init(startAt: Double = 0, layout: AgentAppLayout = .standard) {
        origin = Date.now.addingTimeInterval(-startAt)
        turnStart = origin
        composer = ComposerModel(files: agentAppFiles, mode: "Act")
        diff = DiffReviewModel(files: [], showsFileList: layout == .review)
        steps = AgentAppScript.steps()
        showsToasts = layout != .review
    }

    /// advance applies the steps due at t seconds.
    func advance(to t: Double) {
        while applied < steps.count, steps[applied].at <= t + 0.001 {
            let step = steps[applied]
            applied += 1
            if t - step.at > 0.5 {
                catchingUp = true
                var tr = Transaction()
                tr.disablesAnimations = true
                withTransaction(tr) { step.apply(self) }
                catchingUp = false
            } else {
                withMotion(step.animation) { step.apply(self) }
            }
        }
    }

    func date(_ t: Double) -> Date { origin.addingTimeInterval(t) }

    func insert(_ id: String, at t: Double, _ kind: AgentAppItemKind) {
        items.append(AgentAppItem(id: id, at: date(t), kind: kind))
    }

    func update(_ id: String, _ kind: (AgentAppItemKind) -> AgentAppItemKind) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].kind = kind(items[i].kind)
    }

    /// updateTool replaces the last call of a tools row.
    func updateTool(_ id: String, _ f: (inout TranscriptToolCall) -> Void) {
        update(id) { k in
            guard case .tools(var calls) = k, !calls.isEmpty else { return k }
            f(&calls[calls.count - 1])
            return .tools(calls)
        }
    }

    func appendTool(_ id: String, _ call: TranscriptToolCall) {
        update(id) { k in
            guard case .tools(let calls) = k else { return k }
            return .tools(calls + [call])
        }
    }

    func plan(_ i: Int, _ s: PlanStepState) {
        planStates[i] = s
    }

    func toast(_ t: ChromeToast) {
        if showsToasts && !catchingUp { toasts.append(t) }
    }

    func addFile(_ f: DiffReviewFile) {
        diff.files.append(f)
        diff.selection = f.id
    }

    // MARK: Derived

    var cost: Double { Double(tokens) * 0.0000092 }

    var todos: [QueueTodo] {
        zip(agentAppPlanSteps, planStates).map { step, s in
            QueueTodo(title: step.title, status: s == .done ? .completed : (s == .running ? .inProgress : .pending))
        }
    }

    var status: ChromeStatus {
        ChromeStatus(branch: "fix/pool-race", changedFiles: diff.files.count, model: "Opus 5.5",
                     mode: .acceptEdits, contextUsed: tokens, contextLimit: 200_000,
                     tokens: tokens, cost: cost, backgroundTasks: lruState == .running ? 1 : 0)
    }

    var repos: [ChromeRepo] {
        [
            ChromeRepo(name: "cache", worktrees: [
                ChromeWorktree(branch: "fix/pool-race", path: "~/src/cache", sessions: [
                    ChromeSession(id: "pool", title: "Fix race in internal/pool", state: sessionState,
                                  activity: sessionActivity, age: "now"),
                    ChromeSession(id: "metrics", title: "Add LRU eviction metrics", age: "2h"),
                ]),
                ChromeWorktree(branch: "lru-ttl", path: "~/src/cache-lru", sessions: [
                    ChromeSession(id: "lru", title: "Evict expired entries on Get", state: lruState,
                                  unread: lruUnread,
                                  activity: lruState == .running ? "Running go test ./internal/lru" : nil,
                                  age: lruState == .running ? "4m" : "now"),
                ]),
            ]),
            ChromeRepo(name: "docs-site", worktrees: [
                ChromeWorktree(branch: "main", path: "~/src/docs-site", sessions: [
                    ChromeSession(id: "anchors", title: "Fix broken anchors", state: .failed, age: "12m"),
                    ChromeSession(id: "install", title: "Update the install guide", age: "1d"),
                ]),
            ]),
        ]
    }

    var shell: LiveTermShell {
        let ok = "go test -race ./internal/pool"
        switch terminalRun {
        case 0:
            return LiveTermShell(title: "zsh", scrollback: agentAppIdleScrollback, programs: [:])
        case 1:
            return LiveTermShell(title: "go test", scrollback: agentAppIdleScrollback,
                                 programs: [ok: LiveTermProgram(output: agentAppRaceANSI, interval: 0.1, exitCode: 1)],
                                 autorun: ok)
        default:
            return LiveTermShell(title: "go test",
                                 scrollback: [LiveTermShell.prompt(ok)] + agentAppRaceANSI.suffix(7),
                                 programs: [ok: LiveTermProgram(output: agentAppPassANSI, interval: 0.16)],
                                 lastResult: LiveTermResult(command: ok, code: 1, duration: 1.6),
                                 autorun: ok)
        }
    }

    var fileNodes: [FileTreeNode] {
        let pool = diff.files.first { $0.path == agentAppPoolPath }
        let test = diff.files.first { $0.path == agentAppTestPath }
        return [
            .folder("cmd", open: false, [.file("cmd/cachectl/main.go")]),
            .folder("internal", [
                .folder("internal/lru", open: false, [.file("internal/lru/lru.go"), .file("internal/lru/lru_test.go")]),
                .folder("internal/pool", [
                    .file("internal/pool/doc.go"),
                    .file(agentAppPoolPath, added: pool?.additions ?? 0, removed: pool?.deletions ?? 0),
                    .file(agentAppTestPath, added: test?.additions ?? 0, removed: test?.deletions ?? 0),
                ]),
            ]),
            .file("go.mod"),
            .file("README.md"),
        ]
    }
}

// MARK: - Script

/// AgentAppScript is the scripted session, in seconds from appear.
enum AgentAppScript {
    static func steps() -> [AgentAppStep] {
        var s: [AgentAppStep] = []
        func at(_ t: Double, _ a: Animation = Motion.smooth, _ f: @escaping @MainActor (AgentAppScenario) -> Void) {
            s.append(AgentAppStep(at: t, animation: a, apply: f))
        }
        func type(_ text: String, from t0: Double, prefix: String = "", perBeat: Int = 4) {
            let chars = Array(text)
            var n = 0, t = t0
            while n < chars.count {
                n = min(chars.count, n + perBeat)
                let tail = prefix + String(chars[0..<n])
                at(t, Motion.snappy) { $0.composer.setTail(tail) }
                t += 0.1
            }
        }

        // The user types the request, mentioning pool.go.
        type("Fix the data race in ", from: 0.3)
        type("@pool", from: 1.0, prefix: "Fix the data race in ", perBeat: 2)
        at(1.5, Motion.snappy) { $0.composer.accept() }
        type("— TestPoolConcurrent fails under -race", from: 1.7, prefix: " ", perBeat: 5)

        at(2.7) { m in
            _ = m.composer.takeDraft()
            m.insert("ask", at: 2.7, .user(agentAppAsk))
            m.composer.running = true
            m.running = true
            m.turnStart = m.date(2.7)
            m.activity = RunControlActivity("Thinking")
            m.sessionState = .running
            m.sessionActivity = "Thinking"
            m.tokens += 1_240
        }
        at(2.9, Motion.gentle) { m in
            m.insert("think", at: 2.9, .reasoning(agentAppReasoning, running: true))
        }
        at(4.9) { m in
            m.update("think") { _ in .reasoning(agentAppReasoning, running: false) }
            m.insert("plan", at: 4.9, .plan)
            m.plan(0, .running)
            m.tokens += 860
        }
        at(5.1, Motion.snappy) { $0.tab = .tasks }
        at(5.3) { m in
            m.insert("reads", at: 5.3, .tools([TranscriptToolCall(tool: .read, target: agentAppPoolPath, status: .running)]))
            m.activity = RunControlActivity("Reading", target: agentAppPoolPath)
            m.sessionActivity = "Reading pool.go"
        }
        at(5.7) { m in
            m.updateTool("reads") { $0.status = .success }
            m.appendTool("reads", TranscriptToolCall(tool: .read, target: agentAppTestPath, status: .running))
            m.activity = RunControlActivity("Reading", target: agentAppTestPath)
            m.tokens += 2_310
        }
        at(5.9) { m in
            m.insert("explore", at: 5.9, .subagent(agentAppExplore(0)))
            m.activity = RunControlActivity("Exploring", target: "internal/")
        }
        at(6.2) { m in
            m.updateTool("reads") { $0.status = .success }
            m.tokens += 1_780
        }
        at(6.5) { m in m.update("explore") { _ in .subagent(agentAppExplore(1)) } }
        at(7.1) { m in
            m.update("explore") { _ in .subagent(agentAppExplore(2)) }
            m.plan(0, .done)
            m.plan(1, .running)
            m.tokens += 3_120
        }

        // Permission to run the tests.
        at(7.4) { m in
            m.insert("approve", at: 7.4, .permission)
            m.activity = RunControlActivity("Waiting for approval")
            m.sessionState = .needsApproval
            m.sessionActivity = "Wants to run go test"
        }
        at(8.0, Motion.snappy) { $0.choice = .always }
        at(8.6) { m in
            m.outcome = .allowedAlways(rule: "go test *")
            m.sessionState = .running
        }
        at(8.8) { m in
            m.insert("test1", at: 8.8, .terminal(agentAppRaceCommand, running: true))
            m.terminalRun = 1
            m.terminalRunning = true
            m.activity = RunControlActivity("Running", target: "go test -race ./internal/pool")
            m.sessionActivity = "Running go test"
        }
        at(8.9, Motion.snappy) { $0.tab = .terminal }

        // The user queues a follow-up while the agent works.
        type("Also add a regression test", from: 9.1, perBeat: 5)
        at(9.9) { m in
            m.composer.queued.append(m.composer.takeDraft())
        }
        at(10.8) { m in
            m.update("test1") { _ in .terminal(agentAppRaceCommand, running: false) }
            m.terminalRunning = false
            m.tokens += 1_460
            m.plan(1, .done)
            m.plan(2, .running)
        }
        at(11.0) { m in
            m.insert("found", at: 11.0, .assistant(agentAppFound, streaming: true))
            m.activity = RunControlActivity("Writing")
            m.toast(ChromeToast(id: "anchors", kind: .failed, title: "Fix broken anchors failed",
                                detail: "Link check found **3 broken anchors** in `install.md`",
                                actionTitle: "Open"))
        }
        at(12.0) { m in
            m.update("found") { _ in .assistant(agentAppFound, streaming: false) }
            m.insert("edit1", at: 12.0, .tools([TranscriptToolCall(tool: .edit, target: agentAppPoolPath, status: .running)]))
            m.activity = RunControlActivity("Editing", target: agentAppPoolPath)
            m.sessionActivity = "Editing pool.go"
        }
        at(12.3) { m in m.updateTool("edit1") { $0.added = 2 } }
        at(12.6) { m in
            let f = agentAppPoolDiff()
            m.updateTool("edit1") { $0.status = .success; $0.added = f.additions; $0.removed = f.deletions }
            m.addFile(f)
            m.tokens += 2_040
        }
        at(12.7, Motion.snappy) { $0.tab = .changes }
        at(13.2) { m in
            let q = m.composer.queued.first ?? "Also add a regression test"
            m.composer.queued.removeAll()
            m.insert("ask2", at: 13.2, .user(q))
            m.plan(2, .done)
            m.plan(3, .running)
        }
        at(13.5) { m in
            m.insert("edit2", at: 13.5, .tools([TranscriptToolCall(tool: .edit, target: agentAppTestPath, status: .running)]))
            m.activity = RunControlActivity("Editing", target: agentAppTestPath)
            m.sessionActivity = "Editing pool_test.go"
        }
        at(13.8) { m in m.updateTool("edit2") { $0.added = 5 } }
        at(14.1) { m in
            let f = agentAppTestDiff()
            m.updateTool("edit2") { $0.status = .success; $0.added = f.additions; $0.removed = f.deletions }
            m.addFile(f)
            m.plan(3, .done)
            m.plan(4, .running)
            m.tokens += 1_690
        }
        at(14.5) { m in
            m.insert("test2", at: 14.5, .terminal(agentAppPassCommand, running: true))
            m.terminalRun = 2
            m.terminalRunning = true
            m.activity = RunControlActivity("Running", target: "go test -race ./internal/pool")
            m.sessionActivity = "Running go test"
        }
        at(14.6, Motion.snappy) { $0.tab = .terminal }
        at(16.0) { m in
            m.update("test2") { _ in .terminal(agentAppPassCommand, running: false) }
            m.terminalRunning = false
            m.plan(4, .done)
            m.tokens += 980
        }
        at(16.2) { m in
            m.insert("summary", at: 16.2, .assistant(agentAppSummary, streaming: true))
            m.activity = RunControlActivity("Writing")
        }
        at(16.4, Motion.snappy) { $0.tab = .changes }
        at(18.0) { m in
            m.update("summary") { _ in .assistant(agentAppSummary, streaming: false) }
            m.running = false
            m.composer.running = false
            m.turnEnd = m.date(18.0)
            m.sessionState = .idle
            m.sessionActivity = nil
            m.lruState = .idle
            m.lruUnread = true
            m.tokens += 1_120
            m.toast(ChromeToast(id: "lru", kind: .finished, title: "Evict expired entries is done",
                                detail: "`go test ./internal/lru` passes · **+48 −12**", actionTitle: "Review"))
        }

        // The user reviews the change.
        at(18.3, Motion.snappy) { m in
            m.diff.selection = agentAppPoolPath
        }
        at(19.2, Motion.snappy) { m in
            m.diff.resolve(hunk: "31+31", in: agentAppPoolPath, .accepted)
        }
        at(19.8, Motion.snappy) { m in
            m.diff.resolve(hunk: "52+54", in: agentAppPoolPath, .accepted)
        }
        at(21.0, Motion.snappy) { m in
            m.diff.resolve(hunk: "88+88", in: agentAppTestPath, .accepted)
        }
        return s
    }
}

// MARK: - Script content

let agentAppPoolPath = "internal/pool/pool.go"
let agentAppTestPath = "internal/pool/pool_test.go"

let agentAppFiles = [
    agentAppPoolPath, agentAppTestPath, "internal/pool/doc.go", "internal/lru/lru.go",
    "internal/lru/lru_test.go", "cmd/cachectl/main.go", "go.mod", "README.md",
]

let agentAppAsk = "Fix the data race in `internal/pool/pool.go`. `TestPoolConcurrent` fails under `-race`."

let agentAppReasoning = """
`TestPoolConcurrent` only fails with `-race`, so this is a data race, not a logic bug.

`Get` and `Put` both touch `p.free`. If `Get` reads the slice without holding `p.mu` while `Put` appends to it, the detector flags exactly this. I'll read the pool and its test, then reproduce the failure.
"""

let agentAppFound = "Reproduced. `Get` and `Len` read `p.free` without holding `p.mu`, while `Put` appends under it. I'll take the lock in both."

let agentAppSummary = "Fixed. `Get` and `Len` now hold `p.mu` while they read `p.free`, and `TestPoolGetPutRace` runs `Get` and `Put` from 8 goroutines. `go test -race ./internal/pool` passes. Both files are in Changes for review."

let agentAppPlanSteps = [
    PlanStep(title: "Read the pool and its test"),
    PlanStep(title: "Reproduce under -race"),
    PlanStep(title: "Lock p.mu in Get and Len"),
    PlanStep(title: "Add a regression test"),
    PlanStep(title: "Verify under -race"),
]

let agentAppTestRequest = PermissionRequest.command(
    "go test -race ./internal/pool", rule: "go test *", directory: "~/src/cache",
    reason: "Reproduce the failure under the race detector.")

func agentAppExplore(_ stage: Int) -> SubagentRun {
    let grep = SubagentCall(command: "rg -n p.free internal/pool", status: stage == 0 ? .running : nil,
                            duration: stage == 0 ? nil : "0.3s")
    let vet = SubagentCall(command: "go vet ./internal/pool", status: stage == 1 ? .running : nil,
                           duration: stage == 2 ? "0.6s" : nil)
    return SubagentRun(name: "explore agent", status: stage == 2 ? nil : .running,
                       calls: stage == 0 ? [grep] : [grep, vet],
                       result: stage == 2 ? "`Get` (line 33) and `Len` (line 54) read `p.free` without `p.mu`; `Put` holds it." : nil,
                       task: "Find every access to `p.free` and whether it holds `p.mu`.",
                       duration: stage == 2 ? "1.2s" : nil)
}

private let agentAppRacePlain = [
    "=== RUN   TestPoolConcurrent",
    "==================",
    "WARNING: DATA RACE",
    "Read at 0x00c0001a4018 by goroutine 9:",
    "  example.com/cache/internal/pool.(*Pool).Get()",
    "      internal/pool/pool.go:33 +0x44",
    "Previous write at 0x00c0001a4018 by goroutine 8:",
    "  example.com/cache/internal/pool.(*Pool).Put()",
    "      internal/pool/pool.go:47 +0x88",
    "==================",
    "--- FAIL: TestPoolConcurrent (0.02s)",
    "    testing.go:1490: race detected during execution of test",
    "FAIL",
    "FAIL\texample.com/cache/internal/pool\t0.214s",
]

private let agentAppPassPlain = [
    "=== RUN   TestPoolConcurrent",
    "--- PASS: TestPoolConcurrent (0.41s)",
    "=== RUN   TestPoolGetPutRace",
    "--- PASS: TestPoolGetPutRace (0.08s)",
    "PASS",
    "ok  \texample.com/cache/internal/pool\t1.482s",
]

let agentAppRaceCommand = TerminalCommand(id: "race1", command: "go test -race ./internal/pool",
                                          output: agentAppRacePlain, exitCode: 1)
let agentAppPassCommand = TerminalCommand(id: "race2", command: "go test -race ./internal/pool",
                                          output: agentAppPassPlain)

/// agentAppANSI colors go test output for the live terminal.
func agentAppANSI(_ line: String) -> String {
    let e = LiveTermANSI.esc
    if line.hasPrefix("=== RUN") { return "\(e)2m\(line)\(e)0m" }
    if line.hasPrefix("--- PASS") { return "\(e)1;32m--- PASS\(e)0m" + line.dropFirst(8) }
    if line.hasPrefix("--- FAIL") { return "\(e)1;31m--- FAIL\(e)0m" + line.dropFirst(8) }
    if line.hasPrefix("WARNING") { return "\(e)1;33m\(line)\(e)0m" }
    if line.hasPrefix("FAIL") { return "\(e)1;31m\(line)\(e)0m" }
    if line == "PASS" { return "\(e)1;32mPASS\(e)0m" }
    if line.hasPrefix("ok") { return "\(e)32mok\(e)0m" + line.dropFirst(2) }
    if line.hasPrefix("      internal/") { return "      \(e)36m\(line.dropFirst(6))\(e)0m" }
    if line.hasPrefix("=====") { return "\(e)2m\(line)\(e)0m" }
    return line
}

let agentAppRaceANSI = agentAppRacePlain.map(agentAppANSI)
let agentAppPassANSI = agentAppPassPlain.map(agentAppANSI)

let agentAppIdleScrollback: [String] = {
    let e = LiveTermANSI.esc
    return [
        LiveTermShell.prompt("git switch -c fix/pool-race"),
        "Switched to a new branch '\(e)32mfix/pool-race\(e)0m'",
        LiveTermShell.prompt("git log --oneline -2"),
        "\(e)33m3f2a91c\(e)0m lru: evict oldest entry first",
        "\(e)33m8be04d7\(e)0m pool: shrink idle buffers after 30s",
    ]
}()

func agentAppPoolDiff() -> DiffReviewFile {
    DiffReviewFile(agentAppPoolPath, hunks: [
        DiffReviewHunk(oldStart: 31, newStart: 31, context: "func (p *Pool) Get() *bytes.Buffer", patch: """
         // Get returns a buffer from the pool, or a new one.
         func (p *Pool) Get() *bytes.Buffer {
        +    p.mu.Lock()
        +    defer p.mu.Unlock()
             if len(p.free) == 0 {
                 return new(bytes.Buffer)
             }
        """),
        DiffReviewHunk(oldStart: 52, newStart: 54, context: "func (p *Pool) Len() int", patch: """
         // Len reports the number of idle buffers.
         func (p *Pool) Len() int {
        -    return len(p.free)
        +    p.mu.Lock()
        +    defer p.mu.Unlock()
        +    return len(p.free)
         }
        """),
    ])
}

func agentAppTestDiff() -> DiffReviewFile {
    DiffReviewFile(agentAppTestPath, hunks: [
        DiffReviewHunk(oldStart: 88, newStart: 88, context: "func TestPoolConcurrent", patch: """
             wg.Wait()
         }

        +func TestPoolGetPutRace(t *testing.T) {
        +    p := New()
        +    var wg sync.WaitGroup
        +    for range 8 {
        +        wg.Add(1)
        +        go func() {
        +            defer wg.Done()
        +            p.Put(p.Get())
        +        }()
        +    }
        +    wg.Wait()
        +}
        """),
    ])
}

/// agentAppPrefix returns the first n words of s, keeping its spacing.
func agentAppPrefix(_ s: String, words n: Int) -> String {
    guard n > 0 else { return "" }
    var count = 0
    var prevSpace = true
    for i in s.indices {
        let space = s[i] == " " || s[i] == "\n"
        if !space && prevSpace {
            count += 1
            if count > n { return String(s[..<i]).trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        prevSpace = space
    }
    return s
}

// MARK: - Window

/// AgentApp is the whole window at 1280 × 800.
struct AgentApp: View {
    var layout: AgentAppLayout
    @State private var scenario: AgentAppScenario
    @State private var selection: String? = "pool"
    @Environment(\.theme) private var theme

    init(startAt: Double = 0, layout: AgentAppLayout = .standard) {
        self.layout = layout
        _scenario = State(initialValue: AgentAppScenario(startAt: startAt, layout: layout))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                AgentAppSidebarColumn(repos: scenario.repos, selection: $selection,
                                      collapsed: layout.sidebarCollapsed)
                AgentAppCenter(scenario: scenario)
                Separator(vertical: true)
                AgentAppInspector(scenario: scenario, width: layout.inspectorWidth)
            }
            .overlay(alignment: .bottomTrailing) {
                // Toasts rise from the bottom edge, clear of the
                // inspector's tab bar and diff summary.
                ChromeToastStack(toasts: Bindable(scenario).toasts)
                    .padding(.bottom, 12)
                    .padding(.trailing, 14)
            }
            ChromeStatusBar(status: scenario.status)
        }
        .font(.ui(.sm))
        .foregroundStyle(theme.foreground)
        .frame(width: 1280, height: 800)
        .background(theme.background)
        .background { AgentAppClock(origin: scenario.origin) { scenario.advance(to: $0) } }
    }
}

/// AgentAppClock ticks every 100 ms from origin and reports the seconds
/// elapsed, so the script lands on the same beats in every capture.
struct AgentAppClock: View {
    var origin: Date
    var onTick: (Double) -> Void

    var body: some View {
        TimelineView(.periodic(from: origin, by: 0.1)) { tl in
            let beat = Int((tl.date.timeIntervalSince(origin) * 10).rounded(.down))
            Color.clear.onChange(of: beat, initial: true) { _, b in onTick(Double(b) / 10) }
        }
    }
}

// MARK: - Sidebar

/// AgentAppSidebarColumn is the window controls over the session sidebar.
struct AgentAppSidebarColumn: View {
    var repos: [ChromeRepo]
    @Binding var selection: String?
    var collapsed: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            AgentAppWindowControls(collapsed: collapsed)
                .frame(width: collapsed ? ChromeSidebar.collapsedWidth : ChromeSidebar.expandedWidth, height: 40)
                .background(theme.chromeSidebar)
                .overlay(alignment: .trailing) { Separator(vertical: true) }
            ChromeSidebar(repos: repos, selection: $selection, collapsed: collapsed)
        }
    }
}

/// AgentAppWindowControls draws the close, minimize and zoom buttons.
struct AgentAppWindowControls: View {
    var collapsed: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            if collapsed {
                Circle().fill(Color(hex: 0xFF5F57)).frame(width: 12, height: 12)
            } else {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { c in
                    Circle().fill(Color(hex: c)).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                }
                Spacer()
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.mutedForeground)
            }
        }
        .padding(.horizontal, collapsed ? 20 : 16)
    }
}

// MARK: - Center

/// AgentAppCenter is the session header, transcript, run bar and composer.
struct AgentAppCenter: View {
    var scenario: AgentAppScenario

    var body: some View {
        VStack(spacing: 0) {
            AgentAppSessionHeader(running: scenario.running, state: scenario.sessionState)
            Separator()
            AgentAppTranscript(scenario: scenario)
            AgentAppDock(scenario: scenario)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// AgentAppSessionHeader is the session title, its worktree and actions.
struct AgentAppSessionHeader: View {
    var running: Bool
    var state: ChromeSessionState
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            ChromeSessionGlyph(state: state, unread: false, collapsed: false)
            Text("Fix race in internal/pool")
                .font(.ui(.sm, .semibold))
            Text("cache · fix/pool-race")
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground)
            Spacer(minLength: 8)
            Button {} label: { Image(systemName: "magnifyingglass").font(.system(size: 12)) }
                .buttonStyle(.shadcn(.ghost, size: .iconSm))
                .help("Find in transcript (⌘F)")
            Button {} label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 12)) }
                .buttonStyle(.shadcn(.ghost, size: .iconSm))
                .help("Restore checkpoint")
            Button {} label: { Image(systemName: "sidebar.right").font(.system(size: 12)) }
                .buttonStyle(.shadcn(.ghost, size: .iconSm))
                .help("Toggle inspector")
        }
        .padding(.leading, 20)
        .padding(.trailing, 10)
        .frame(height: 40)
        .animation(Motion.tween, value: state)
    }
}

/// AgentAppTranscript scrolls the rows, pinned to the newest.
struct AgentAppTranscript: View {
    var scenario: AgentAppScenario
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(scenario.items) { item in
                    AgentAppRow(item: item, scenario: scenario)
                        .appearTransition(distance: 8)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.top, 20)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollIndicators(.never)
        .overlay(alignment: .top) {
            LinearGradient(colors: [theme.background, theme.background.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 16)
                .allowsHitTesting(false)
        }
        .overlay { if scenario.items.isEmpty { AgentAppEmptySession().transition(.opacity) } }
    }
}

/// AgentAppEmptySession is the new-session placeholder.
struct AgentAppEmptySession: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkle")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(theme.mutedForeground)
            Text("What should we work on in cache?")
                .font(.ui(.lg, .medium))
            Text("The agent works on fix/pool-race. Edits land in Changes for review.")
                .font(.ui(.sm))
                .foregroundStyle(theme.mutedForeground)
        }
    }
}

/// AgentAppRow renders one transcript row.
struct AgentAppRow: View {
    var item: AgentAppItem
    var scenario: AgentAppScenario

    var body: some View {
        switch item.kind {
        case .user(let s):
            AgentAppUserRow(text: s)
        case .reasoning(let s, let running):
            AgentAppReasoningRow(text: s, start: item.at, running: running)
        case .plan:
            Plan(title: "Fix the race in internal/pool", steps: agentAppPlanSteps, states: scenario.planStates,
                 streaming: scenario.running)
        case .tools(let calls):
            AgentAppToolRows(calls: calls)
        case .subagent(let run):
            Trace { SubagentView(run: run) }
        case .permission:
            PermissionPromptCard(request: agentAppTestRequest, choice: scenario.choice,
                                 feedback: .constant(""), outcome: scenario.outcome)
        case .terminal(let cmd, let running):
            AgentAppTerminalRow(command: cmd, start: item.at, running: running)
        case .assistant(let s, let streaming):
            AgentAppAssistantRow(text: s, start: item.at, streaming: streaming)
        }
    }
}

/// AgentAppUserRow is the person's message at the trailing edge.
struct AgentAppUserRow: View {
    var text: String

    var body: some View {
        EndAligned(fraction: 0.8) {
            MessageBubble(variant: .secondary) {
                Text(AttributedString.inlineMarkdown(text))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// AgentAppReasoningRow streams the reasoning in, word by word, while
/// running; ReasoningLine collapses it when thinking ends.
struct AgentAppReasoningRow: View {
    var text: String
    var start: Date
    var running: Bool
    static let wordsPerSecond = 32.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { tl in
            let n = Int(tl.date.timeIntervalSince(start) * Self.wordsPerSecond)
            Trace {
                ReasoningLine(text: running ? agentAppPrefix(text, words: n) : text, running: running,
                              title: "Thought", duration: "for 2s")
            }
        }
    }
}

/// AgentAppAssistantRow is the agent's reply. While streaming, words fade
/// in behind a caret and the leading dot pulses.
struct AgentAppAssistantRow: View {
    var text: String
    var start: Date
    var streaming: Bool
    static let wordsPerSecond = 26.0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 6))
                .foregroundStyle(streaming ? theme.warning : theme.foreground)
                .symbolEffect(.pulse, options: .repeating, isActive: streaming && !reduceMotion)
                .animation(Motion.tween, value: streaming)
                .offset(y: -1.5)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !streaming)) { tl in
                let n = Int(tl.date.timeIntervalSince(start) * Self.wordsPerSecond)
                ReasoningStreamingText(markdown: streaming ? agentAppPrefix(text, words: n) : text,
                                       streaming: streaming)
            }
            .foregroundStyle(theme.foreground)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// AgentAppToolRows lists consecutive tool calls in a quiet card.
struct AgentAppToolRows: View {
    var calls: [TranscriptToolCall]
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(calls.enumerated()), id: \.offset) { _, call in
                TranscriptToolRow(call: call)
                    .appearTransition(distance: 4)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted.opacity(theme.isDark ? 0.25 : 0.45)))
        .hairline(radius: Theme.radius)
    }
}

/// AgentAppTerminalRow streams a command's output into a TerminalLine,
/// one line every 120 ms.
struct AgentAppTerminalRow: View {
    var command: TerminalCommand
    var start: Date
    var running: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !running)) { tl in
            let n = Int(max(0, tl.date.timeIntervalSince(start) - 0.3) / 0.11)
            Trace {
                TerminalLine(command, visibleLines: running ? min(n, command.output.count) : command.output.count,
                             running: running)
            }
        }
    }
}

/// AgentAppDock is the run bar over the composer.
struct AgentAppDock: View {
    var scenario: AgentAppScenario

    var body: some View {
        VStack(spacing: 8) {
            if scenario.running {
                RunControlWorkingBar(activity: scenario.activity, startedAt: scenario.turnStart,
                                     stoppedAt: scenario.turnEnd, tokens: scenario.tokens - 41_200)
                    .appearTransition(distance: 8)
            }
            ComposerView(model: scenario.composer, placeholder: "Ask for a change. @ to mention files, / for commands")
        }
        .frame(maxWidth: 680)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
        .padding(.top, 4)
    }
}

// MARK: - Inspector

/// AgentAppInspector is the right column: tabs over the selected page.
/// Every page stays mounted, so the terminal keeps its scrollback; the
/// selected page slides and fades in from the side of its tab.
struct AgentAppInspector: View {
    var scenario: AgentAppScenario
    var width: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            AgentAppInspectorTabs(selection: Bindable(scenario).tab, counts: counts,
                                  live: scenario.terminalRunning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .frame(height: 40)
            Separator()
            ZStack {
                ForEach(AgentAppTab.allCases, id: \.self) { tab in
                    AgentAppPage(tab: tab, selection: scenario.tab) { page(tab) }
                }
            }
            .padding(12)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(theme.chromeSidebar)
    }

    private var counts: [AgentAppTab: Int] {
        [.changes: scenario.diff.files.count,
         .tasks: scenario.planStates.filter { $0 != .done }.count]
    }

    @ViewBuilder private func page(_ tab: AgentAppTab) -> some View {
        switch tab {
        case .changes:
            DiffReview(model: scenario.diff)
        case .terminal:
            LiveTermPane(shells: [scenario.shell]).id(scenario.terminalRun)
        case .files:
            AgentAppFilesPage(nodes: scenario.fileNodes)
        case .tasks:
            AgentAppTasksPage(todos: scenario.todos, running: scenario.running)
        }
    }
}

/// AgentAppPage shows content while tab is selected. Pages left of the
/// selection wait off to the left and pages right of it to the right.
struct AgentAppPage<Content: View>: View {
    var tab: AgentAppTab
    var selection: AgentAppTab
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let all = AgentAppTab.allCases
        let d = all.firstIndex(of: tab)! - all.firstIndex(of: selection)!
        let on = d == 0
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .opacity(on ? 1 : 0)
            .offset(x: on || reduceMotion ? 0 : CGFloat(d.signum()) * 14)
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
            .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: on)
    }
}

/// AgentAppInspectorTabs is the inspector's tab strip. The selection pill
/// slides between tabs, counts roll and a dot pulses on a live terminal.
struct AgentAppInspectorTabs: View {
    @Binding var selection: AgentAppTab
    var counts: [AgentAppTab: Int]
    var live: Bool
    @Namespace private var namespace
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AgentAppTab.allCases, id: \.self) { tab in
                Button { withMotion(Motion.snappy) { selection = tab } } label: {
                    AgentAppTabLabel(tab: tab, selected: tab == selection, count: counts[tab] ?? 0,
                                     live: tab == .terminal && live)
                        .selectionPill(tab == selection, in: namespace)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted.opacity(theme.isDark ? 0.7 : 1)))
        .animation(Motion.snappy, value: selection)
        .fixedSize()
    }
}

/// AgentAppTabLabel is one tab: icon, title and a count or live dot.
struct AgentAppTabLabel: View {
    var tab: AgentAppTab
    var selected: Bool
    var count: Int
    var live: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: tab.systemImage).font(.system(size: 10, weight: .medium))
            Text(tab.rawValue).font(.ui(.xs, .medium))
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 10, weight: .semibold))
                    .numericRoll(count)
                    .padding(.horizontal, 5)
                    .frame(height: 15)
                    .background(Capsule().fill(theme.foreground.opacity(selected ? 0.12 : 0.08)))
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
            if live {
                ChromePulseDot(color: theme.success, size: 6)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .foregroundStyle(selected ? theme.foreground : theme.mutedForeground)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .animation(Motion.tween, value: selected)
        .animation(Motion.snappy, value: count > 0)
        .animation(Motion.snappy, value: live)
    }
}

/// AgentAppFilesPage is the worktree's files with the session's changes.
struct AgentAppFilesPage: View {
    var nodes: [FileTreeNode]
    @State private var selection = agentAppPoolPath
    @Environment(\.theme) private var theme

    var body: some View {
        let files = fileTreeFiles(nodes)
        let added = files.reduce(0) { $0 + $1.added }
        let removed = files.reduce(0) { $0 + $1.removed }
        let changed = files.filter { $0.added + $0.removed > 0 }.count
        Card(padding: 8, spacing: 4) {
            HStack(spacing: 8) {
                Text("\(changed) files changed").font(.ui(.sm, .medium)).numericRoll(changed)
                Spacer()
                FileTreeDiffStat(added: added, removed: removed)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            Separator().padding(.horizontal, -8)
            ScrollView {
                FileTree(nodes: nodes, selection: $selection, showChanges: true)
                    .padding(.top, 4)
            }
            .scrollIndicators(.never)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// AgentAppTasksPage is the agent's todo list and the background work.
struct AgentAppTasksPage: View {
    var todos: [QueueTodo]
    var running: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let done = todos.filter { $0.status == .completed }.count
        Card(padding: 14, spacing: 12) {
            HStack(spacing: 8) {
                Text("Plan").font(.ui(.sm, .semibold))
                Text("\(done) of \(todos.count) done")
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
                    .numericRoll(done)
                Spacer()
                DiffReviewProgress(fraction: Double(done) / Double(max(1, todos.count)))
                    .frame(width: 90)
            }
            Separator().padding(.horizontal, -14)
            QueueList(todos: todos, streaming: running, completedOpen: true)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Previews

#Preview("Agent App") {
    AgentApp()
}

#Preview("Agent App · Light") {
    AgentApp()
        .environment(\.colorScheme, .light)
}

#Preview("Agent App · Review") {
    AgentApp(startAt: 17, layout: .review)
}
