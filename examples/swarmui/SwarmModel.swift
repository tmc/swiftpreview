// SwarmModel is the data behind the swarm analysis controls: the JSON the
// swarm command (github.com/tmc/resume-iterm-sessions/cmd/swarm) writes,
// plus the analysis the controls share. The views show the tool's own
// numbers (sent, rcvd, attention, waiting, hidden) and never recompute them.
//
//	swarm -since 48h -json list            > list.json
//	swarm -since 48h -json show NAME       > NAME.show.json
//	swarm -since 48h -json feed NAME       > NAME.feed.json

import Foundation
import SwiftUI

// MARK: - Decoding

/// SwarmJSON decodes swarm output: snake_case keys and RFC 3339 times with
/// up to nanosecond precision. Go's zero time decodes as distantPast, which
/// SwarmDate.known filters out.
enum SwarmJSON {
    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            guard let date = parseDate(s) else {
                throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath,
                                                        debugDescription: "bad time \(s)"))
            }
            return date
        }
        return d
    }

    /// parseDate reads RFC 3339 with any number of fractional digits.
    static func parseDate(_ s: String) -> Date? {
        if s.hasPrefix("0001-01-01") { return .distantPast }
        var t = s
        // ISO8601DateFormatter takes at most millisecond precision.
        if let r = t.range(of: #"\.\d+"#, options: .regularExpression) {
            let frac = t[r].dropFirst().prefix(3)
            t.replaceSubrange(r, with: "." + frac.padding(toLength: 3, withPad: "0", startingAt: 0))
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t)
    }
}

extension Date {
    /// known is nil for Go's zero time.
    var known: Date? { self == .distantPast ? nil : self }
}

// MARK: - Model

/// SwarmSummary is one row of swarm -json list.
struct SwarmSummary: Decodable, Identifiable, Hashable {
    var name: String
    var called: String?
    var stale: Bool?
    var panes: Int
    var resumable: Int
    var live: Int
    var wires: Int
    var lastSeen: Date
    var id: String { name }
    var title: String { called ?? name }
}

struct SwarmList: Decodable { var swarms: [SwarmSummary] }

/// SwarmAct is the last tool an agent ran.
struct SwarmAct: Decodable, Hashable {
    var tool: String
    var target: String?
    var at: Date?
}

struct SwarmArtifact: Decodable, Hashable {
    var kind: String
    var url: String
    var path: String?
    var title: String?
}

/// SwarmGit is what is true on disk in an agent's directory.
struct SwarmGit: Decodable, Hashable {
    var dir: String?
    var tree: String?
    var branch: String?
    var head: String?
    var ahead: Int?
    var behind: Int?
    var dirty: Int?
    var err: String?
}

/// SwarmNode is one agent (swarmview.Node).
struct SwarmNode: Decodable, Identifiable, Hashable {
    var id: String
    var session: String?
    var state: String
    var attention: String?
    var waiting: String?
    var quietFor: Int?
    var repo: String
    var tree: String?
    var dir: String?
    var harness: String?
    var conversation: String?
    var resume: String?
    var parent: String?
    var exec: Bool?
    var sent: Int
    var rcvd: Int
    var forked: Bool?
    var was: [String]?
    var commits: Int?
    var title: String?
    var label: String?
    var act: SwarmAct?
    var artifacts: [SwarmArtifact]?
    var moreArtifacts: Int?
    var git: SwarmGit?

    /// name is the pane label if it has one, else the transcript title.
    var name: String { label ?? title ?? id }
    var isLive: Bool { ["running", "moved", "elsewhere"].contains(state) }
}

/// SwarmLink is a direction of communication (swarmview.Link).
struct SwarmLink: Decodable, Identifiable, Hashable {
    var source: String
    var target: String
    var count: Int
    var watch: Int?
    var keys: Int?
    var id: String { source + ">" + target }
}

struct SwarmHidden: Decodable, Hashable {
    var ghosts: Int?
    var silent: Int?
}

/// SwarmView is a swarm resolved against the live process table.
struct SwarmView: Decodable {
    var swarm: String
    var from: Date?
    var to: Date?
    var nodes: [SwarmNode]
    var links: [SwarmLink]
    var hidden: SwarmHidden?
    var aliases: [String: String]?

    func node(_ id: String) -> SwarmNode? { nodes.first { $0.id == resolve(id) } }

    /// resolve follows aliases to the id an agent answers to now.
    func resolve(_ id: String) -> String {
        var id = id
        for _ in 0...(aliases?.count ?? 0) {
            guard let next = aliases?[id] else { break }
            id = next
        }
        return id
    }
}

struct SwarmShow: Decodable {
    var swarm: String
    var view: SwarmView
}

/// SwarmFeedEntry is one thing that happened (swarmview.Entry).
struct SwarmFeedEntry: Decodable, Identifiable, Hashable {
    var at: Date
    var kind: String
    var who: String
    var name: String?
    var to: String?
    var what: String?
    var id: String { "\(at.timeIntervalSince1970)|\(kind)|\(who)|\(to ?? "")|\((what ?? "").prefix(40))" }
}

struct SwarmFeed: Decodable {
    var swarm: String
    var cappedAt: Int?
    var entries: [SwarmFeedEntry]
}

// MARK: - Analysis

/// SwarmAttention orders attention states by how urgently they need a person.
enum SwarmAttention: String, CaseIterable {
    case needsHuman = "needs-human", lost, stalled, awaitPeer = "await-peer", awaitSub = "await-sub", working

    var label: String {
        switch self {
        case .needsHuman: "Needs you"
        case .lost: "Lost"
        case .stalled: "Stalled"
        case .awaitPeer: "Waiting on peer"
        case .awaitSub: "In subagents"
        case .working: "Working"
        }
    }

    var systemImage: String {
        switch self {
        case .needsHuman: "hand.raised.fill"
        case .lost: "xmark.octagon"
        case .stalled: "pause.circle"
        case .awaitPeer: "arrow.left.arrow.right"
        case .awaitSub: "person.2"
        case .working: "bolt.fill"
        }
    }

    func color(_ theme: Theme) -> Color {
        switch self {
        case .needsHuman, .lost: theme.destructive
        case .stalled, .awaitPeer: theme.warning
        case .awaitSub: theme.mutedForeground
        case .working: theme.success
        }
    }
}

extension SwarmNode {
    var attentionState: SwarmAttention? { attention.flatMap(SwarmAttention.init(rawValue:)) }
}

/// SwarmWait is a wait-for chain: agents each waiting on the next. A chain
/// that returns to its start is a deadlock; one that ends at an agent with
/// no live process is waiting on someone who cannot answer.
struct SwarmWait: Identifiable, Hashable {
    enum Kind { case deadlock, deadEnd, open }
    var chain: [String]
    var kind: Kind
    var id: String { chain.joined(separator: ">") }
}

extension SwarmView {
    /// waits returns every maximal wait-for chain, deadlocks first. Each
    /// cycle is reported once.
    var waits: [SwarmWait] {
        var next: [String: String] = [:]
        for n in nodes {
            if let w = n.waiting, !w.isEmpty { next[n.id] = resolve(w) }
        }
        let waitedOn = Set(next.values)
        var out: [SwarmWait] = []
        var cycles = Set<String>()
        for start in next.keys.sorted() {
            var chain = [start]
            var cur = start
            while let n = next[cur] {
                if let i = chain.firstIndex(of: n) {
                    let cycle = Array(chain[i...])
                    let key = cycle.sorted().joined(separator: ",")
                    if !cycles.contains(key) {
                        cycles.insert(key)
                        out.append(SwarmWait(chain: cycle + [n], kind: .deadlock))
                    }
                    chain = []
                    break
                }
                chain.append(n)
                cur = n
            }
            // Report open chains only from their head, so A>B>C is not
            // repeated as B>C.
            guard chain.count > 1, !waitedOn.contains(start) else { continue }
            let end = chain.last!
            let dead = node(end).map { !$0.isLive } ?? true
            out.append(SwarmWait(chain: chain, kind: dead ? .deadEnd : .open))
        }
        return out.sorted { rank($0.kind) < rank($1.kind) }
    }

    private func rank(_ k: SwarmWait.Kind) -> Int {
        switch k {
        case .deadlock: 0
        case .deadEnd: 1
        case .open: 2
        }
    }

    func count(_ a: SwarmAttention) -> Int { nodes.filter { $0.attentionState == a }.count }
}

// MARK: - Loading

/// SwarmSnapshot loads exported swarm JSON from a directory and reloads a
/// file when it changes. A file that fails to decode is reported, never
/// replaced with sample data.
@Observable
final class SwarmSnapshot {
    var dir: URL?
    var list: [SwarmSummary] = []
    var selected: String?
    var view: SwarmView?
    var feed: [SwarmFeedEntry] = []
    var errors: [String: String] = [:]
    var loadedAt: Date?
    private var stamps: [String: Date] = [:]

    static let defaultDir = URL(fileURLWithPath: NSString(string: "~/tmp/swiftpreview/swarmui").expandingTildeInPath)

    /// init loads dir when it exists; otherwise it shows sample data.
    init(dir: URL? = SwarmSnapshot.defaultDir, sample: SwarmSample = .small) {
        if let dir, FileManager.default.fileExists(atPath: dir.appendingPathComponent("list.json").path) {
            self.dir = dir
            reload()
        } else {
            list = sample.list
            selected = sample.view.swarm
            view = sample.view
            feed = sample.feed
        }
    }

    var isSample: Bool { dir == nil }

    func select(_ name: String) {
        selected = name
        stamps = stamps.filter { $0.key == "list.json" }
        if dir != nil {
            view = nil
            feed = []
            reload()
        }
    }

    func reload() {
        guard let dir else { return }
        if let l: SwarmList = load(dir, "list.json") {
            list = l.swarms
            if selected == nil { selected = list.first { hasView(dir, $0.name) }?.name }
        }
        guard let name = selected else { return }
        // swarm json NAME writes the view itself; swarm -json show NAME wraps it.
        if FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).graph.json").path) {
            if let v: SwarmView = load(dir, "\(name).graph.json") { view = v }
        } else if let s: SwarmShow = load(dir, "\(name).show.json") {
            view = s.view
        }
        if let f: SwarmFeed = load(dir, "\(name).feed.json") { feed = f.entries }
    }

    /// hasView reports whether dir holds an exported view of swarm name.
    func hasView(_ dir: URL, _ name: String) -> Bool {
        ["graph", "show"].contains { FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(name).\($0).json").path) }
    }

    private func load<T: Decodable>(_ dir: URL, _ file: String) -> T? {
        let url = dir.appendingPathComponent(file)
        guard let mod = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
            return nil
        }
        if stamps[file] == mod { return nil }
        do {
            let v = try SwarmJSON.decoder().decode(T.self, from: Data(contentsOf: url))
            stamps[file] = mod
            errors[file] = nil
            loadedAt = Date()
            return v
        } catch {
            errors[file] = "\(error)"
            return nil
        }
    }
}

// MARK: - Sample

/// SwarmSample is invented data in the shape swarm writes, for previews and
/// for running without an export.
struct SwarmSample {
    var list: [SwarmSummary]
    var view: SwarmView
    var feed: [SwarmFeedEntry]

    static let now = Date(timeIntervalSinceReferenceDate: 816_000_000)

    /// small is an eight-agent swarm with one of everything: a deadlock, a
    /// wait on a dormant agent, a prompt that needs a person and a stall.
    static let small: SwarmSample = {
        func n(_ id: String, _ label: String, state: String = "running", att: String? = "working",
               waiting: String? = nil, quiet: Int? = nil, repo: String = "parser", sent: Int, rcvd: Int,
               commits: Int? = nil, tool: String? = nil, target: String? = nil, branch: String = "main",
               ahead: Int? = nil, dirty: Int? = nil, harness: String = "claude") -> SwarmNode {
            SwarmNode(id: id, session: id + "-0000-4000-8000-000000000000", state: state, attention: att,
                      waiting: waiting, quietFor: quiet, repo: repo, tree: "~/src/" + repo, harness: harness,
                      resume: state == "dormant" ? "claude --resume \(id.lowercased())" : nil,
                      sent: sent, rcvd: rcvd, commits: commits, title: nil, label: label,
                      act: tool.map { SwarmAct(tool: $0, target: target, at: now.addingTimeInterval(-Double(quiet ?? 20))) },
                      git: SwarmGit(branch: branch, head: "a1b2c3d", ahead: ahead, dirty: dirty))
        }
        let nodes = [
            n("A1C0FFEE", "lead", sent: 24, rcvd: 19, tool: "Bash", target: "go test ./..."),
            n("B2D00D01", "lexer", sent: 6, rcvd: 7, commits: 3, tool: "Edit", target: "lexer.go", branch: "wt-lexer", ahead: 3, dirty: 2),
            n("C3BEEF02", "grammar", att: "await-peer", waiting: "D4CAFE03", quiet: 410, sent: 5, rcvd: 4, tool: "Bash", target: "it2 session send-text D4CAFE03", branch: "wt-grammar", ahead: 1),
            n("D4CAFE03", "codegen", att: "await-peer", waiting: "C3BEEF02", quiet: 380, repo: "codegen", sent: 4, rcvd: 5, tool: "Read", target: "emit.go", branch: "wt-codegen"),
            n("E5FACE04", "verifier", att: "await-peer", waiting: "F6DEAD05", quiet: 640, sent: 3, rcvd: 2, tool: "Bash", target: "it2 session send-text F6DEAD05", harness: "codex"),
            n("F6DEAD05", "bench", state: "dormant", att: "lost", sent: 2, rcvd: 3, commits: 1, branch: "wt-bench", dirty: 5),
            n("07ABCD06", "docs", att: "needs-human", quiet: 95, repo: "docs", sent: 1, rcvd: 3, tool: "AskUserQuestion", target: "publish the site?"),
            n("18EF0107", "fuzz", att: "stalled", quiet: 900, sent: 2, rcvd: 2, tool: "Bash", target: "go test -fuzz FuzzParse", harness: "codex"),
        ]
        let links = [
            SwarmLink(source: "A1C0FFEE", target: "B2D00D01", count: 5),
            SwarmLink(source: "B2D00D01", target: "A1C0FFEE", count: 6, watch: 2),
            SwarmLink(source: "A1C0FFEE", target: "C3BEEF02", count: 4, watch: 3),
            SwarmLink(source: "C3BEEF02", target: "A1C0FFEE", count: 2),
            SwarmLink(source: "C3BEEF02", target: "D4CAFE03", count: 3),
            SwarmLink(source: "D4CAFE03", target: "C3BEEF02", count: 3, keys: 1),
            SwarmLink(source: "A1C0FFEE", target: "D4CAFE03", count: 2),
            SwarmLink(source: "A1C0FFEE", target: "E5FACE04", count: 3),
            SwarmLink(source: "E5FACE04", target: "F6DEAD05", count: 3),
            SwarmLink(source: "F6DEAD05", target: "E5FACE04", count: 2),
            SwarmLink(source: "A1C0FFEE", target: "07ABCD06", count: 3),
            SwarmLink(source: "07ABCD06", target: "A1C0FFEE", count: 1),
            SwarmLink(source: "A1C0FFEE", target: "18EF0107", count: 2),
            SwarmLink(source: "18EF0107", target: "A1C0FFEE", count: 2),
            SwarmLink(source: "E5FACE04", target: "A1C0FFEE", count: 0, watch: 4),
        ]
        let view = SwarmView(swarm: "parser", from: now.addingTimeInterval(-3 * 3600), to: now,
                             nodes: nodes, links: links, hidden: SwarmHidden(ghosts: 1, silent: 2), aliases: nil)
        func e(_ ago: Double, _ kind: String, _ who: String, _ name: String, to: String? = nil, _ what: String) -> SwarmFeedEntry {
            SwarmFeedEntry(at: now.addingTimeInterval(-ago), kind: kind, who: who, name: name, to: to, what: what)
        }
        let feed = [
            e(60, "send", "A1C0FFEE", "lead", to: "07ABCD06", "docs: publish once the parser API is final"),
            e(95, "note", "07ABCD06", "docs", "asked: publish the site?"),
            e(380, "send", "D4CAFE03", "codegen", to: "C3BEEF02", "blocked until the grammar exports Node"),
            e(410, "send", "C3BEEF02", "grammar", to: "D4CAFE03", "blocked until codegen says which fields it reads"),
            e(640, "send", "E5FACE04", "verifier", to: "F6DEAD05", "rerun the benchmark on the new lexer?"),
            e(900, "commit", "B2D00D01", "lexer", "lexer: handle raw strings"),
            e(1500, "artifact", "B2D00D01", "lexer", "lexer design notes"),
            e(2100, "commit", "B2D00D01", "lexer", "lexer: table-driven tests for numbers"),
            e(2600, "spawn", "A1C0FFEE", "lead", "started fuzz worker"),
            e(3300, "commit", "F6DEAD05", "bench", "bench: add BenchmarkParse"),
            e(4000, "commit", "B2D00D01", "lexer", "lexer: add token positions"),
        ]
        let list = [
            SwarmSummary(name: "parser", panes: 8, resumable: 1, live: 7, wires: 15, lastSeen: now),
            SwarmSummary(name: "site-redesign", called: "site", panes: 4, resumable: 4, live: 0, wires: 5, lastSeen: now.addingTimeInterval(-7200)),
            SwarmSummary(name: "bench-sweep", stale: true, panes: 12, resumable: 3, live: 9, wires: 22, lastSeen: now.addingTimeInterval(-600)),
        ]
        return SwarmSample(list: list, view: view, feed: feed)
    }()

    /// large is a 52-agent swarm, the size of the biggest real one seen, for
    /// checking that the controls stay legible.
    static let large: SwarmSample = {
        var rng = SplitMix(seed: 7)
        let attention = ["working", "working", "working", "await-peer", "stalled", "await-sub", "needs-human"]
        var nodes: [SwarmNode] = []
        for i in 0..<52 {
            let id = String(format: "%08X", 0x1000_0000 + i * 0x0101_0101)
            let live = rng.next() % 5 != 0
            nodes.append(SwarmNode(id: id, state: live ? "running" : "dormant",
                                   attention: live ? attention[Int(rng.next() % UInt64(attention.count))] : "lost",
                                   quietFor: Int(rng.next() % 1200), repo: ["llama", "kernel", "bench", "docs"][i % 4],
                                   harness: i % 3 == 0 ? "codex" : "claude",
                                   sent: Int(rng.next() % 30), rcvd: Int(rng.next() % 30),
                                   commits: Int(rng.next() % 6), label: "worker-\(i)",
                                   act: SwarmAct(tool: ["Bash", "Edit", "Read"][i % 3], target: "kernel_\(i).cu", at: now)))
        }
        nodes[0].label = "coordinator"
        var links: [SwarmLink] = []
        for i in 1..<52 {
            links.append(SwarmLink(source: nodes[0].id, target: nodes[i].id, count: 1 + Int(rng.next() % 6)))
            if rng.next() % 2 == 0 { links.append(SwarmLink(source: nodes[i].id, target: nodes[0].id, count: 1 + Int(rng.next() % 4))) }
            if rng.next() % 4 == 0 {
                let j = 1 + Int(rng.next() % 51)
                if j != i { links.append(SwarmLink(source: nodes[i].id, target: nodes[j].id, count: 1)) }
            }
        }
        nodes[5].waiting = nodes[9].id
        nodes[9].waiting = nodes[5].id
        let view = SwarmView(swarm: "llama-megakernel", nodes: nodes, links: links,
                             hidden: SwarmHidden(ghosts: 4, silent: 11), aliases: nil)
        return SwarmSample(list: [SwarmSummary(name: "llama-megakernel", panes: 52, resumable: 23, live: 41,
                                               wires: links.count, lastSeen: now)],
                           view: view, feed: small.feed)
    }()
}

/// SplitMix is a small deterministic generator for sample data.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
