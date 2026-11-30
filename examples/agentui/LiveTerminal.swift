// LiveTerminal is an interactive terminal pane for a coding agent: tabs
// of mock shells, each with ANSI-colored scrollback, a live prompt with a
// blinking block cursor, a running process that streams output and stops
// on Ctrl-C into an exit status badge, and a "Send to agent" action that
// hands the last command's output to the agent.
//
// The PTY is a mock: commands are looked up in a table of scripted
// programs (LiveTermProgram) plus a few builtins (clear, pwd, echo).

import SwiftUI

// MARK: - ANSI model

/// LiveTermColor is one of the eight ANSI foreground colors.
enum LiveTermColor: Hashable {
    case black, red, green, yellow, blue, magenta, cyan, white
}

/// LiveTermStyle is the SGR state a span was printed with.
struct LiveTermStyle: Hashable {
    var color: LiveTermColor?
    var bold = false
    var dim = false
}

/// LiveTermSpan is a run of text in one style.
struct LiveTermSpan: Hashable {
    var text: String
    var style: LiveTermStyle
}

/// LiveTermLine is one line of scrollback, parsed from text that may
/// carry ANSI SGR escapes (ESC[31m, ESC[1;32m, ESC[0m).
struct LiveTermLine: Identifiable, Hashable {
    let id: Int
    let spans: [LiveTermSpan]
    /// born is when the line was printed; lines fade in only while fresh.
    var born = Date.distantPast

    init(id: Int, ansi: String, born: Date = .distantPast) {
        self.id = id
        self.born = born
        spans = LiveTermANSI.parse(ansi)
    }

    /// plain is the line without escapes.
    var plain: String { spans.map(\.text).joined() }

    func attributed(_ palette: LiveTermPalette) -> AttributedString {
        var out = AttributedString()
        for span in spans {
            var a = AttributedString(span.text)
            a.foregroundColor = palette.color(span.style)
            if span.style.bold { a.font = .code(.xs, .semibold) }
            out += a
        }
        return out.characters.isEmpty ? AttributedString(" ") : out
    }
}

/// LiveTermANSI parses the SGR subset terminals print for color.
enum LiveTermANSI {
    /// esc is the control sequence introducer, for writing colored lines.
    static let esc = "\u{1B}["

    static func parse(_ s: String) -> [LiveTermSpan] {
        var spans: [LiveTermSpan] = []
        var style = LiveTermStyle()
        var text = ""
        var i = s.startIndex
        while i < s.endIndex {
            let next = s.index(after: i)
            if s[i] == "\u{1B}", next < s.endIndex, s[next] == "[",
               let m = s[next...].firstIndex(of: "m") {
                if !text.isEmpty { spans.append(LiveTermSpan(text: text, style: style)) }
                text = ""
                let codes = s[s.index(after: next)..<m].split(separator: ";").compactMap { Int($0) }
                apply(codes.isEmpty ? [0] : codes, to: &style)
                i = s.index(after: m)
                continue
            }
            text.append(s[i])
            i = next
        }
        if !text.isEmpty { spans.append(LiveTermSpan(text: text, style: style)) }
        return spans
    }

    private static let colors: [LiveTermColor] = [.black, .red, .green, .yellow, .blue, .magenta, .cyan, .white]

    private static func apply(_ codes: [Int], to style: inout LiveTermStyle) {
        for c in codes {
            switch c {
            case 0: style = LiveTermStyle()
            case 1: style.bold = true
            case 2: style.dim = true
            case 22: style.bold = false; style.dim = false
            case 30...37: style.color = colors[c - 30]
            case 90...97: style.color = colors[c - 90]
            case 39: style.color = nil
            default: break
            }
        }
    }
}

/// LiveTermPalette maps ANSI colors to theme-aware sRGB colors.
struct LiveTermPalette {
    let theme: Theme

    init(_ theme: Theme) { self.theme = theme }

    /// screen is the terminal background, a step off the page background.
    var screen: Color { theme.isDark ? Color(hex: 0x0C0C0E) : Color(hex: 0xFCFCFC) }
    /// chrome is the tab strip and status bar background.
    var chrome: Color { theme.isDark ? Color(hex: 0x141416) : Color(hex: 0xF7F7F8) }
    var text: Color { theme.isDark ? Color(hex: 0xE4E4E7) : Color(hex: 0x27272A) }

    func color(_ style: LiveTermStyle) -> Color {
        let base = style.color.map(color) ?? text
        return style.dim ? theme.mutedForeground : base
    }

    func color(_ c: LiveTermColor) -> Color {
        let dark = theme.isDark
        switch c {
        case .black: return theme.mutedForeground
        case .red: return Color(hex: dark ? 0xFF6B6B : 0xDC2626)
        case .green: return Color(hex: dark ? 0x4ADE80 : 0x15803D)
        case .yellow: return Color(hex: dark ? 0xFBBF24 : 0xB45309)
        case .blue: return Color(hex: dark ? 0x60A5FA : 0x2563EB)
        case .magenta: return Color(hex: dark ? 0xC084FC : 0x9333EA)
        case .cyan: return Color(hex: dark ? 0x22D3EE : 0x0E7490)
        case .white: return text
        }
    }
}

// MARK: - Shell model

/// LiveTermProgram is a scripted process: the lines it prints, one every
/// interval seconds, and the status it exits with.
struct LiveTermProgram {
    var output: [String]
    var interval: Double = 0.12
    var exitCode = 0
}

/// LiveTermRun is the foreground command and when it started.
struct LiveTermRun: Equatable {
    var command: String
    var start: Date
}

/// LiveTermResult is how the last command ended. Code 130 is Ctrl-C.
struct LiveTermResult: Equatable {
    var command: String
    var code: Int
    var duration: Double
    /// end is when the command finished; the exit badge animates in
    /// only for a result that just arrived.
    var end = Date.distantPast

    var interrupted: Bool { code == 130 }
    var isFresh: Bool { Date().timeIntervalSince(end) < 0.5 }
}

/// LiveTermExcerpt is what "Send to agent" hands over: the last command
/// and what it printed so far.
struct LiveTermExcerpt: Equatable {
    var command: String
    var output: [String]
    var exitCode: Int?

    /// text renders the excerpt as a transcript for a prompt.
    var text: String {
        var s = "$ \(command)\n" + output.joined(separator: "\n")
        if let exitCode { s += "\n[exit \(exitCode)]" }
        return s
    }
}

/// LiveTermShell is the plain data a terminal tab starts from. Lines are
/// ANSI text. autorun types and runs a command once the tab appears, and
/// autoStop presses Ctrl-C that many seconds after it starts.
struct LiveTermShell {
    var title: String
    var cwd: String = "~/src/cache"
    var scrollback: [String] = []
    var programs: [String: LiveTermProgram] = liveTermDemoPrograms
    var lastResult: LiveTermResult?
    var autorun: String?
    var autoStop: Double?
    /// sendOnExit sends the output to the agent when a command ends.
    var sendOnExit = false

    /// prompt is the echoed prompt line for command, as ANSI text.
    static func prompt(_ command: String, cwd: String = "~/src/cache", ok: Bool = true) -> String {
        let e = LiveTermANSI.esc
        return "\(e)34m\(cwd)\(e)0m \(e)\(ok ? 32 : 31)m❯\(e)0m \(command)"
    }
}

/// LiveTermSession is one running shell: its scrollback, prompt input,
/// history and the process in the foreground, if any.
@MainActor @Observable
final class LiveTermSession: Identifiable {
    let id = UUID()
    var title: String
    var cwd: String
    private(set) var lines: [LiveTermLine] = []
    var input = ""
    private(set) var running: LiveTermRun?
    private(set) var lastResult: LiveTermResult?
    /// outputStart indexes the first line the last command printed.
    private(set) var outputStart = 0
    var lastKey = Date.distantPast
    let sendOnExit: Bool

    @ObservationIgnored private let programs: [String: LiveTermProgram]
    @ObservationIgnored private var history: [String] = []
    @ObservationIgnored private var historyIndex: Int?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var autorun: (command: String, stop: Double?)?
    @ObservationIgnored private var nextID = 0

    init(_ shell: LiveTermShell) {
        title = shell.title
        cwd = shell.cwd
        programs = shell.programs
        sendOnExit = shell.sendOnExit
        lastResult = shell.lastResult
        autorun = shell.autorun.map { ($0, shell.autoStop) }
        for s in shell.scrollback { lines.append(makeLine(s, born: .distantPast)) }
        outputStart = lines.count
        if let r = shell.lastResult,
           let i = lines.lastIndex(where: { $0.plain.contains("❯ \(r.command)") }) {
            outputStart = i + 1
        }
    }

    var isRunning: Bool { running != nil }

    /// status summarizes the tab: running, failed, succeeded or idle.
    var status: ActivityStatus {
        if isRunning { return .running }
        guard let r = lastResult else { return .pending }
        return r.code == 0 ? .success : .error
    }

    /// outputLineCount is how many lines the last command has printed.
    var outputLineCount: Int { max(lines.count - outputStart, 0) }

    var excerpt: LiveTermExcerpt? {
        guard let command = running?.command ?? lastResult?.command else { return nil }
        let out = lines[min(outputStart, lines.count)...].map(\.plain)
        return LiveTermExcerpt(command: command, output: Array(out),
                               exitCode: isRunning ? nil : lastResult?.code)
    }

    /// submit runs the prompt input, as Return does.
    func submit() {
        guard !isRunning else { return }
        let cmd = input.trimmingCharacters(in: .whitespaces)
        input = ""
        historyIndex = nil
        let ok = lastResult.map { $0.code == 0 } ?? true
        emit(LiveTermShell.prompt(cmd, cwd: cwd, ok: ok))
        guard !cmd.isEmpty else { return }
        history.append(cmd)
        run(cmd)
    }

    /// stop interrupts the foreground process, as Ctrl-C does.
    func stop() {
        guard isRunning else { return }
        task?.cancel()
        task = nil
        emit("\(LiveTermANSI.esc)2m^C\(LiveTermANSI.esc)0m")
        finish(code: 130)
    }

    /// recall steps through history, as the arrow keys do.
    func recall(older: Bool) {
        guard !history.isEmpty, !isRunning else { return }
        var i = historyIndex ?? history.count
        i = older ? max(i - 1, 0) : i + 1
        if i >= history.count {
            historyIndex = nil
            input = ""
        } else {
            historyIndex = i
            input = history[i]
        }
    }

    /// startAutorun types and runs the shell's autorun command, once.
    func startAutorun() {
        guard let (command, stopAfter) = autorun else { return }
        autorun = nil
        Task {
            try? await Task.sleep(for: .seconds(0.1))
            // Type on the clock, not per sleep, so a busy main
            // thread drops frames instead of slowing the typing.
            let start = Date()
            let typing = min(Double(command.count) * 0.018, 0.3)
            while input.count < command.count {
                let n = min(Int(Date().timeIntervalSince(start) / typing * Double(command.count)) + 1, command.count)
                if n > input.count {
                    input = String(command.prefix(n))
                    lastKey = .now
                }
                try? await Task.sleep(for: .seconds(0.016))
            }
            try? await Task.sleep(for: .seconds(0.1))
            submit()
            guard let stopAfter else { return }
            try? await Task.sleep(for: .seconds(stopAfter))
            stop()
        }
    }

    /// terminate cancels the foreground process without output.
    func terminate() {
        task?.cancel()
        task = nil
    }

    private func run(_ cmd: String) {
        if cmd == "clear" {
            withMotion(Motion.smooth) { lines.removeAll(); outputStart = 0 }
            return
        }
        let program = programs[cmd] ?? builtin(cmd)
        withMotion(Motion.snappy) {
            outputStart = lines.count
            running = LiveTermRun(command: cmd, start: .now)
        }
        task = Task { [weak self] in
            // Lines are due on the clock, so output catches up in a
            // burst after a stall, as a real pipe does.
            let start = Date()
            var printed = 0
            while !Task.isCancelled {
                let due = Int(Date().timeIntervalSince(start) / program.interval)
                if printed < program.output.count, due > printed {
                    let batch = program.output[printed..<min(due, program.output.count)]
                    printed += batch.count
                    batch.forEach { self?.emit($0) }
                }
                if printed == program.output.count, due > printed {
                    self?.finish(code: program.exitCode)
                    return
                }
                try? await Task.sleep(for: .seconds(min(program.interval / 2, 0.05)))
            }
        }
    }

    private func builtin(_ cmd: String) -> LiveTermProgram {
        if cmd == "pwd" { return LiveTermProgram(output: [cwd], interval: 0.02) }
        if cmd.hasPrefix("echo ") { return LiveTermProgram(output: [String(cmd.dropFirst(5))], interval: 0.02) }
        let name = cmd.split(separator: " ").first.map(String.init) ?? cmd
        return LiveTermProgram(output: ["zsh: command not found: \(name)"], interval: 0.02, exitCode: 127)
    }

    private func finish(code: Int) {
        guard let r = running else { return }
        let d = Date().timeIntervalSince(r.start)
        withMotion(Motion.smooth) {
            lastResult = LiveTermResult(command: r.command, code: code, duration: d, end: .now)
            running = nil
        }
    }

    /// emit prints a line. Layout does not animate, so the prompt
    /// below moves down at once, as in a terminal; the line itself fades
    /// in (see LiveTermLineView).
    private func emit(_ ansi: String) {
        lines.append(makeLine(ansi, born: .now))
    }

    private func makeLine(_ ansi: String, born: Date) -> LiveTermLine {
        defer { nextID += 1 }
        return LiveTermLine(id: nextID, ansi: ansi, born: born)
    }
}

// MARK: - Pane

/// LiveTermPane is the terminal pane: a tab strip of shells over the
/// selected shell's screen and status bar. onSendToAgent receives the
/// selected shell's last command and output.
///
///	LiveTermPane(shells: [LiveTermShell(title: "zsh")]) { excerpt in
///		composer.attach(excerpt.text)
///	}
struct LiveTermPane: View {
    @State private var sessions: [LiveTermSession]
    @State private var selection: UUID
    @State private var toast: String?
    @State private var sent = false
    @State private var shellCount: Int
    @FocusState private var focused: Bool
    var onSendToAgent: ((LiveTermExcerpt) -> Void)?
    @Environment(\.theme) private var theme

    init(shells: [LiveTermShell], selected: Int = 0,
         onSendToAgent: ((LiveTermExcerpt) -> Void)? = nil) {
        let s = (shells.isEmpty ? [LiveTermShell(title: "zsh")] : shells).map(LiveTermSession.init)
        _sessions = State(initialValue: s)
        _selection = State(initialValue: s[min(max(selected, 0), s.count - 1)].id)
        _shellCount = State(initialValue: s.count)
        self.onSendToAgent = onSendToAgent
    }

    private var current: LiveTermSession? { sessions.first { $0.id == selection } ?? sessions.first }

    var body: some View {
        let palette = LiveTermPalette(theme)
        VStack(spacing: 0) {
            header.background(palette.chrome)
            Separator()
            if let s = current {
                LiveTermScreen(session: s, focused: $focused, toast: toast, onExit: send)
                    .id(s.id)
                    .transition(.opacity)
            }
        }
        .background(palette.screen)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusXL))
        .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
        .focusRing(focused, radius: Theme.radiusXL)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { sessions.forEach { $0.startAutorun() } }
    }

    private var header: some View {
        HStack(spacing: 6) {
            LiveTermTabStrip(sessions: sessions, selection: $selection, close: close)
            Button(action: add) { Image(systemName: "plus").font(.system(size: 11, weight: .medium)) }
                .buttonStyle(.shadcn(.ghost, size: .iconXs))
                .help("New shell")
            Spacer(minLength: 8)
            LiveTermSendButton(sent: sent, action: send)
                .disabled(current?.excerpt == nil)
        }
        .padding(.horizontal, 6)
        .frame(height: 38)
    }

    private func add() {
        shellCount += 1
        let s = LiveTermSession(LiveTermShell(title: "zsh \(shellCount)"))
        withMotion(Motion.snappy) {
            sessions.append(s)
            selection = s.id
        }
    }

    private func close(_ id: UUID) {
        guard sessions.count > 1, let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].terminate()
        withMotion(Motion.snappy) {
            sessions.remove(at: i)
            if selection == id { selection = sessions[min(i, sessions.count - 1)].id }
        }
    }

    private func send() {
        guard let e = current?.excerpt else { return }
        onSendToAgent?(e)
        let n = e.output.count
        withMotion(Motion.gentle) {
            sent = true
            toast = "Sent \(n) line\(n == 1 ? "" : "s") from \(e.command) to the agent"
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withMotion(Motion.snappy) { sent = false }
            try? await Task.sleep(for: .seconds(0.8))
            withMotion(Motion.gentle) { toast = nil }
        }
    }
}

// MARK: - Tabs

/// LiveTermTabStrip lays out one tab per shell; the selection pill
/// slides between them.
struct LiveTermTabStrip: View {
    var sessions: [LiveTermSession]
    @Binding var selection: UUID
    var close: (UUID) -> Void
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(sessions) { s in
                LiveTermTab(session: s, selected: s.id == selection, namespace: namespace,
                            closable: sessions.count > 1,
                            select: { withMotion(Motion.snappy) { selection = s.id } },
                            close: { close(s.id) })
                .appearTransition(from: .leading, distance: 6)
            }
        }
    }
}

/// LiveTermTab is one shell tab: a status glyph, its title and a close
/// button that fades in on hover.
struct LiveTermTab: View {
    let session: LiveTermSession
    var selected: Bool
    var namespace: Namespace.ID
    var closable: Bool
    var select: () -> Void
    var close: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            LiveTermTabGlyph(status: session.status, interrupted: session.lastResult?.interrupted == true)
            Text(session.title)
                .font(.ui(.xs, .medium))
                .foregroundStyle(selected ? theme.foreground : theme.mutedForeground)
            if closable { closeButton }
        }
        .padding(.leading, 9)
        .padding(.trailing, closable ? 4 : 9)
        .frame(height: 26)
        .selectionPill(selected, in: namespace)
        .hoverHighlight(radius: Theme.radiusMD, active: hovering && !selected)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .animation(Motion.tween, value: selected)
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.shadcn(.ghost, size: .iconXs))
        .frame(width: 16, height: 16)
        .opacity(hovering || selected ? 1 : 0)
        .animation(Motion.hover, value: hovering)
        .help("Close shell")
    }
}

/// LiveTermTabGlyph is the tab's status: a terminal icon at rest, a
/// spinner while running and a colored dot after the last exit.
struct LiveTermTabGlyph: View {
    var status: ActivityStatus
    var interrupted = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch status {
            case .running:
                Spinner(size: 11).foregroundStyle(theme.mutedForeground)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            case .success, .error:
                Circle().fill(dot)
                    .frame(width: 6, height: 6)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            case .pending:
                Image(systemName: "terminal").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(theme.mutedForeground)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .frame(width: 12, height: 12)
        .animation(Motion.tween, value: status)
        .animation(Motion.tween, value: interrupted)
    }

    private var dot: Color {
        if interrupted { return theme.warning }
        return status == .success ? theme.success : theme.destructive
    }
}

/// LiveTermSendButton sends the last output to the agent; its label
/// morphs to a check while sent.
struct LiveTermSendButton: View {
    var sent: Bool
    var action: () -> Void
    @State private var bounces = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: sent ? "checkmark" : "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: bounces)
                    .foregroundStyle(sent ? theme.success : theme.foreground)
                Text(sent ? "Sent" : "Send to agent")
                    .contentTransition(.opacity)
            }
        }
        .buttonStyle(.shadcn(.outline, size: .xs))
        .animation(Motion.snappy, value: sent)
        .onChange(of: sent) { _, s in if s && !reduceMotion { bounces += 1 } }
        .help("Attach the last command's output to the prompt")
    }
}

// MARK: - Screen

/// LiveTermScreen is one shell's scrollback and live prompt over its
/// status bar. It is the one view that reads the session's state and
/// hands its children plain values, so they cannot disagree.
struct LiveTermScreen: View {
    let session: LiveTermSession
    var focused: FocusState<Bool>.Binding
    var toast: String?
    /// onExit runs when a command finishes in a shell with sendOnExit.
    var onExit: (() -> Void)?

    var body: some View {
        let run = session.running
        let result = session.lastResult
        VStack(spacing: 0) {
            LiveTermScrollback(lines: session.lines, running: run != nil, focused: focused) {
                LiveTermPrompt(session: session, cwd: session.cwd,
                               ok: result.map { $0.code == 0 } ?? true, focused: focused)
            }
            .overlay(alignment: .bottom) { toastView }
            .animation(Motion.gentle, value: toast)
            Separator()
            LiveTermStatusBar(cwd: session.cwd, running: run, result: result,
                              lines: session.outputLineCount, stop: session.stop)
        }
        .onChange(of: result) { _, r in
            if r != nil, session.sendOnExit { onExit?() }
        }
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            LiveTermToast(text: toast)
                .padding(.bottom, 10)
                .toastTransition()
        }
    }
}

/// LiveTermScrollback scrolls the lines and keeps the newest in view.
/// Below them is the prompt while idle, or a dim caret while running.
struct LiveTermScrollback<Prompt: View>: View {
    var lines: [LiveTermLine]
    var running: Bool
    var focused: FocusState<Bool>.Binding
    let prompt: Prompt

    init(lines: [LiveTermLine], running: Bool, focused: FocusState<Bool>.Binding,
         @ViewBuilder prompt: () -> Prompt) {
        self.lines = lines
        self.running = running
        self.focused = focused
        self.prompt = prompt()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { LiveTermLineView(line: $0) }
                    liveRow.id("live")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .contentShape(Rectangle())
            .onTapGesture { focused.wrappedValue = true }
            .onChange(of: lines.count) {
                withMotion(Motion.smooth) { proxy.scrollTo("live", anchor: .bottom) }
            }
        }
    }

    private var liveRow: some View {
        ZStack(alignment: .leading) {
            if running {
                LiveTermCursor(lastKey: .distantPast, running: true).transition(.opacity)
            } else {
                prompt.transition(.opacity)
            }
        }
        .frame(minHeight: 17, alignment: .leading)
        .animation(.easeOut(duration: Motion.quick), value: running)
    }
}

/// LiveTermLineView draws one scrollback line in its ANSI colors.
/// A line printed in the last half second fades in and settles 3pt;
/// older lines, and every line under Reduce Motion, do not move.
struct LiveTermLineView: View {
    let line: LiveTermLine
    @State private var shown = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hidden = !shown && Date().timeIntervalSince(line.born) < 0.5
        Text(line.attributed(LiveTermPalette(theme)))
            .font(.code(.xs))
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .opacity(hidden ? 0 : 1)
            .offset(y: hidden && !reduceMotion ? 3 : 0)
            .onAppear {
                withAnimation(Motion.resolve(Motion.gentle, reduceMotion: reduceMotion)) { shown = true }
            }
    }
}

/// LiveTermPrompt is the live prompt line: cwd, a chevron colored by the
/// last exit status, and a TextField drawn as terminal text with a block
/// cursor. Return runs the line; the arrow keys walk history.
struct LiveTermPrompt: View {
    let session: LiveTermSession
    var cwd: String
    var ok: Bool
    var focused: FocusState<Bool>.Binding
    @Environment(\.theme) private var theme

    var body: some View {
        let palette = LiveTermPalette(theme)
        HStack(spacing: 7) {
            Text(cwd).foregroundStyle(palette.color(.blue))
            Text("❯")
                .foregroundStyle(palette.color(ok ? .green : .red))
            ZStack(alignment: .leading) {
                field
                HStack(spacing: 0) {
                    Text(session.input).foregroundStyle(palette.text)
                    LiveTermCursor(lastKey: session.lastKey)
                }
                .allowsHitTesting(false)
            }
        }
        .font(.code(.xs))
    }

    private var field: some View {
        let text = Binding(get: { session.input },
                           set: { session.input = $0; session.lastKey = .now })
        return TextField("", text: text)
            .textFieldStyle(.plain)
            .font(.code(.xs))
            .foregroundStyle(.clear)
            .tint(.clear)
            .focused(focused)
            .onSubmit { session.submit() }
            .onKeyPress(.upArrow) { session.recall(older: true); return .handled }
            .onKeyPress(.downArrow) { session.recall(older: false); return .handled }
            .accessibilityLabel("Terminal input")
    }
}

/// LiveTermCursor is the block cursor. At the prompt it blinks, holding
/// solid for a moment after each keystroke; while a process runs it is
/// a dim block that breathes. Reduce Motion keeps it steady.
struct LiveTermCursor: View {
    var lastKey: Date
    var running = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let period = 0.53

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            let phase = Int(t / Self.period) % 2 == 0
            let solid = reduceMotion || ctx.date.timeIntervalSince(lastKey) < 0.6
            let on = solid || phase
            RoundedRectangle(cornerRadius: 1)
                .fill(LiveTermPalette(theme).text.opacity(running ? (on ? 0.35 : 0.15) : 0.85))
                .frame(width: 7, height: 14)
                .opacity(on || running ? 1 : 0)
                .animation(.easeInOut(duration: running ? 0.45 : Motion.quick), value: on)
        }
        .frame(width: 7, height: 14)
        .accessibilityHidden(true)
    }
}

/// LiveTermToast confirms that output went to the agent.
struct LiveTermToast: View {
    var text: String
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.success)
            Text(text).font(.ui(.xs, .medium)).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.popover))
        .hairline(radius: Theme.radius, color: theme.foreground.opacity(0.12))
        .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.1), radius: 8, y: 3)
    }
}

// MARK: - Status bar

/// LiveTermStatusBar shows what the shell is doing. On the left: the cwd,
/// or the running command with its elapsed time and line count. On the
/// right: key hints, a Stop button while running, which morphs into the
/// exit status badge when the process ends.
struct LiveTermStatusBar: View {
    var cwd: String
    var running: LiveTermRun?
    var result: LiveTermResult?
    var lines: Int
    var stop: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// swap fades the old label out quickly before the new one moves in,
    /// so the two never read on top of each other.
    private func swap(from edge: Edge) -> AnyTransition {
        .asymmetric(
            insertion: Motion.insertion(edge: edge, distance: 4, reduceMotion: reduceMotion)
                .animation(Motion.resolve(Motion.smooth.delay(0.08), reduceMotion: reduceMotion)),
            removal: .opacity.animation(.easeOut(duration: 0.08)))
    }

    var body: some View {
        HStack(spacing: 8) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(LiveTermPalette(theme).chrome)
        .animation(Motion.smooth, value: running)
        .animation(Motion.smooth, value: result)
    }

    @ViewBuilder private var leading: some View {
        if let running {
            LiveTermRunningLabel(command: running.command, start: running.start, lines: lines)
                .transition(swap(from: .bottom))
        } else {
            LiveTermIdleLabel(cwd: cwd, result: result)
                .transition(swap(from: .top))
        }
    }

    @ViewBuilder private var trailing: some View {
        if running != nil || result != nil {
            LiveTermControl(running: running != nil, result: result, stop: stop)
                .transition(.opacity)
        } else {
            LiveTermHints().transition(.opacity)
        }
    }
}

/// LiveTermRunningLabel is a spinner, the command, its elapsed time and
/// how many lines it has printed; the numbers roll.
struct LiveTermRunningLabel: View {
    var command: String
    var start: Date
    var lines: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            Spinner(size: 12).foregroundStyle(theme.mutedForeground)
            Text(command).font(.code(.xs, .medium)).lineLimit(1)
            TimelineView(.periodic(from: start, by: 0.1)) { ctx in
                let tenths = Int(ctx.date.timeIntervalSince(start) * 10)
                Text(String(format: "%.1fs", Double(tenths) / 10))
                    .monospacedDigit()
            }
            .font(.code(.xs))
            .foregroundStyle(theme.mutedForeground)
            // Like the clock, the count ticks with every streamed line;
            // a roll would leave it permanently blurred mid-transition.
            Text("· \(lines) lines")
                .font(.ui(.xs))
                .monospacedDigit()
                .foregroundStyle(theme.mutedForeground)
        }
    }
}

/// LiveTermIdleLabel is the shell and cwd, then the last command's
/// duration once one has run.
struct LiveTermIdleLabel: View {
    var cwd: String
    var result: LiveTermResult?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal").font(.system(size: 10, weight: .medium))
            Text("zsh").font(.ui(.xs, .medium))
            Text(cwd).font(.code(.xs))
            if let result {
                Text("· \(result.command) took \(String(format: "%.1fs", result.duration))")
                    .font(.ui(.xs))
                    .lineLimit(1)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(theme.mutedForeground)
    }
}

/// LiveTermControl is the status bar's right slot: a Stop button while
/// the process runs (Ctrl-C presses it) that morphs into the exit status
/// badge when it ends. It is one shape whose corner radius, width and
/// colors tween while the labels swap inside it.
struct LiveTermControl: View {
    var running: Bool
    var result: LiveTermResult?
    var stop: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: running ? Theme.radiusMD : 10)
        Button(action: stop) {
            ZStack {
                if running {
                    stopLabel.transition(Motion.swap(reduceMotion: reduceMotion))
                } else if let result {
                    LiveTermExitLabel(result: result).transition(Motion.swap(reduceMotion: reduceMotion))
                }
            }
            .padding(.leading, running ? 8 : 6)
            .padding(.trailing, 8)
            .frame(height: running ? 24 : 22)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
            .fixedSize()
        }
        .buttonStyle(.pressable)
        .allowsHitTesting(running)
        .keyboardShortcut("c", modifiers: .control)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.smooth, value: running)
        .animation(Motion.tween, value: result)
        .help(help)
    }

    private var stopLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: "stop.fill").font(.system(size: 7, weight: .bold))
            Text("Stop").font(.system(size: 12, weight: .medium))
            Text("⌃C").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
        }
        .foregroundStyle(theme.foreground)
        .fixedSize()
    }

    private var tint: Color { result.map { LiveTermExitLabel.tint($0, theme) } ?? theme.foreground }

    private var fill: Color {
        if running {
            if theme.isDark { return Color.white.opacity(hovering ? 0.075 : 0.045) }
            return hovering ? theme.muted : theme.background
        }
        return tint.opacity(theme.isDark ? 0.14 : 0.1)
    }

    private var stroke: Color {
        running ? (theme.isDark ? theme.input : theme.border) : tint.opacity(0.28)
    }

    private var help: String {
        if running { return "Interrupt (Ctrl-C)" }
        guard let result else { return "" }
        return result.interrupted ? "Interrupted (SIGINT)" : "Exit status \(result.code)"
    }
}

/// LiveTermExitLabel is an exit status icon and code: green for 0, red
/// for failure, amber for an interrupt. The icon swaps in from the
/// running symbol, and success bounces once.
struct LiveTermExitLabel: View {
    var result: LiveTermResult
    @State private var shown: ActivityStatus
    @State private var settled: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(result: LiveTermResult) {
        self.result = result
        let fresh = result.isFresh
        _shown = State(initialValue: fresh ? .running : (result.code == 0 ? .success : .error))
        _settled = State(initialValue: !fresh)
    }

    var body: some View {
        HStack(spacing: 5) {
            if result.interrupted {
                Image(systemName: settled ? "stop.circle.fill" : ActivityStatus.running.systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .frame(width: 14, height: 14)
            } else {
                StatusIcon(shown, size: 11)
            }
            Text("exit \(result.code)").font(.code(.xs, .medium))
        }
        .foregroundStyle(Self.tint(result, theme))
        .fixedSize()
        .onAppear { shown = target; settled = true }
        .onChange(of: result) { shown = target }
        .accessibilityElement(children: .combine)
    }

    private var target: ActivityStatus { result.code == 0 ? .success : .error }

    static func tint(_ r: LiveTermResult, _ theme: Theme) -> Color {
        if r.interrupted { return theme.warning }
        return r.code == 0 ? theme.success : theme.destructive
    }
}

/// LiveTermExitBadge is the exit status as a standalone capsule, for
/// lists of past commands.
struct LiveTermExitBadge: View {
    var result: LiveTermResult
    @Environment(\.theme) private var theme

    var body: some View {
        let tint = LiveTermExitLabel.tint(result, theme)
        LiveTermExitLabel(result: result)
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(theme.isDark ? 0.14 : 0.1)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.28), lineWidth: 1))
            .animation(Motion.tween, value: result)
    }
}

/// LiveTermHints is the idle key legend.
struct LiveTermHints: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            hint("⏎", "run")
            hint("↑", "history")
        }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Kbd(key)
            Text(label).font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
        }
    }
}

// MARK: - Demo data

private let liveTermEsc = LiveTermANSI.esc

let liveTermGoTestVerbose: [String] = [
    "\(liveTermEsc)2m=== RUN   TestPoolGet\(liveTermEsc)0m",
    "\(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolGet (0.00s)",
    "\(liveTermEsc)2m=== RUN   TestPoolPut\(liveTermEsc)0m",
    "\(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolPut (0.00s)",
    "\(liveTermEsc)2m=== RUN   TestPoolConcurrent\(liveTermEsc)0m",
    "    \(liveTermEsc)36mpool_test.go:61\(liveTermEsc)0m: 64 goroutines, 10000 ops each",
    "\(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolConcurrent (0.41s)",
    "\(liveTermEsc)2m=== RUN   TestPoolEvict\(liveTermEsc)0m",
    "\(liveTermEsc)2m=== RUN   TestPoolEvict/lru\(liveTermEsc)0m",
    "\(liveTermEsc)2m=== RUN   TestPoolEvict/ttl\(liveTermEsc)0m",
    "\(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolEvict (0.12s)",
    "    \(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolEvict/lru (0.05s)",
    "    \(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolEvict/ttl (0.07s)",
    "\(liveTermEsc)2m=== RUN   TestPoolResize\(liveTermEsc)0m",
    "    \(liveTermEsc)36mpool_test.go:118\(liveTermEsc)0m: grow 16 → 64, shrink 64 → 8",
    "\(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolResize (0.03s)",
    "\(liveTermEsc)2m=== RUN   TestPoolDrain\(liveTermEsc)0m",
    "\(liveTermEsc)1;32m--- PASS\(liveTermEsc)0m: TestPoolDrain (0.20s)",
    "\(liveTermEsc)1;32mPASS\(liveTermEsc)0m",
    "\(liveTermEsc)32mok\(liveTermEsc)0m  \texample.com/cache/internal/pool\t1.204s",
]

let liveTermGoTestFail: [String] = [
    "\(liveTermEsc)32mok\(liveTermEsc)0m  \texample.com/cache\t0.214s",
    "\(liveTermEsc)1;31m--- FAIL\(liveTermEsc)0m: TestLRUEvictOrder (0.00s)",
    "    \(liveTermEsc)36mlru_test.go:47\(liveTermEsc)0m: Get(\"b\") = 2, want miss after evicting oldest",
    "    \(liveTermEsc)36mlru_test.go:52\(liveTermEsc)0m: Len() = 3, want 2",
    "\(liveTermEsc)1;31mFAIL\(liveTermEsc)0m",
    "\(liveTermEsc)31mFAIL\(liveTermEsc)0m\texample.com/cache/internal/lru\t0.388s",
    "\(liveTermEsc)32mok\(liveTermEsc)0m  \texample.com/cache/internal/pool\t1.204s",
    "\(liveTermEsc)2m?   \texample.com/cache/cmd/cachectl\t[no test files]\(liveTermEsc)0m",
    "\(liveTermEsc)1;31mFAIL\(liveTermEsc)0m",
]

let liveTermDemoPrograms: [String: LiveTermProgram] = [
    "go test -v ./internal/pool": LiveTermProgram(output: liveTermGoTestVerbose, interval: 0.16),
    "go test ./...": LiveTermProgram(output: liveTermGoTestFail, interval: 0.045, exitCode: 1),
    "go build ./...": LiveTermProgram(output: [], interval: 0.4),
    "go vet ./...": LiveTermProgram(output: [], interval: 0.3),
    "git status -sb": LiveTermProgram(output: liveTermGitStatus, interval: 0.03),
    "ls": LiveTermProgram(output: ["\(liveTermEsc)1;34mcmd\(liveTermEsc)0m  \(liveTermEsc)1;34minternal\(liveTermEsc)0m  go.mod  go.sum  README.md"], interval: 0.03),
]

let liveTermGitStatus: [String] = [
    "## \(liveTermEsc)32mmain\(liveTermEsc)0m...\(liveTermEsc)31morigin/main\(liveTermEsc)0m [ahead \(liveTermEsc)32m2\(liveTermEsc)0m]",
    " \(liveTermEsc)31mM\(liveTermEsc)0m internal/lru/lru.go",
    " \(liveTermEsc)31mM\(liveTermEsc)0m internal/lru/lru_test.go",
    "\(liveTermEsc)31m??\(liveTermEsc)0m internal/lru/bench_test.go",
]

let liveTermIdleScrollback: [String] = [
    LiveTermShell.prompt("git status -sb")
] + liveTermGitStatus + [
    LiveTermShell.prompt("go build ./..."),
    LiveTermShell.prompt("git log --oneline -3"),
    "\(liveTermEsc)33m3f2a91c\(liveTermEsc)0m lru: evict oldest entry first",
    "\(liveTermEsc)33m8be04d7\(liveTermEsc)0m pool: shrink idle workers after 30s",
    "\(liveTermEsc)33m1c77e20\(liveTermEsc)0m cache: add Len",
]

let liveTermServerScrollback: [String] = [
    LiveTermShell.prompt("go run ./cmd/cachectl serve -addr :8080"),
    "\(liveTermEsc)2m2026/11/29 10:42:07\(liveTermEsc)0m cachectl: loading 3 shards",
    "\(liveTermEsc)2m2026/11/29 10:42:07\(liveTermEsc)0m cachectl: \(liveTermEsc)31mlisten tcp :8080: bind: address already in use\(liveTermEsc)0m",
    "\(liveTermEsc)2mexit status 1\(liveTermEsc)0m",
]

// MARK: - Previews

#Preview("LiveTerminal") {
    LiveTermPane(shells: [LiveTermShell(title: "zsh", scrollback: liveTermIdleScrollback)])
        .previewSurface(height: 360)
}

#Preview("LiveTerminal · Streaming") {
    LiveTermPane(shells: [LiveTermShell(title: "tests", scrollback: [LiveTermShell.prompt("go vet ./...")],
                                        autorun: "go test -v ./internal/pool")])
        .previewSurface(height: 420)
}

#Preview("LiveTerminal · Exited") {
    LiveTermPane(shells: [LiveTermShell(
        title: "tests",
        scrollback: [LiveTermShell.prompt("go build ./..."), LiveTermShell.prompt("go test ./...")] + liveTermGoTestFail,
        lastResult: LiveTermResult(command: "go test ./...", code: 1, duration: 2.4))])
        .previewSurface(height: 380)
}

#Preview("LiveTerminal · Tabs") {
    LiveTermPane(shells: [
        LiveTermShell(title: "zsh", scrollback: liveTermIdleScrollback),
        LiveTermShell(title: "tests", autorun: "go test -v ./internal/pool"),
        LiveTermShell(title: "server", scrollback: liveTermServerScrollback,
                      lastResult: LiveTermResult(command: "go run ./cmd/cachectl serve", code: 1, duration: 0.8)),
    ], selected: 1)
    .previewSurface(height: 420)
}

#Preview("LiveTerminal · Interrupted") {
    LiveTermPane(shells: [LiveTermShell(title: "tests", autorun: "go test -v ./internal/pool", autoStop: 0.9,
                                        sendOnExit: true)])
        .previewSurface(height: 360)
}
