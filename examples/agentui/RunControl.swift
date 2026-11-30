// RunControl is the control surface for a running agent turn: the working
// bar ("Editing internal/pool/pool.go · 42s · esc to interrupt") with a
// live elapsed clock and rolling token count, interrupt-and-steer, and the
// error and recovery notices a turn can stop on: rate limits with a live
// countdown and auto-retry, network errors, a full context window with a
// compaction pass, and tool timeouts.

import SwiftUI

// MARK: - Model

/// RunControlActivity is what the agent is doing now, shown as a verb and
/// an optional monospaced target: "Editing internal/pool/pool.go".
struct RunControlActivity: Hashable {
    var verb: String
    var target: String?

    init(_ verb: String, target: String? = nil) {
        self.verb = verb
        self.target = target
    }
}

/// RunControlTurnState is the state of the turn the working bar controls.
enum RunControlTurnState: Hashable {
    case working, stopping, interrupted
}

/// RunControlTone tints a notice.
enum RunControlTone: Hashable {
    case neutral, warning, destructive, success
}

/// RunControlRecovery is the lifecycle of a failure the user can retry.
enum RunControlRecovery: Hashable {
    case failed, retrying, recovered
}

/// RunControlCompaction is the lifecycle of a context compaction: full,
/// compacting with progress in 0...1, then compacted.
enum RunControlCompaction: Hashable {
    case full
    case compacting(Double)
    case compacted
}

enum RunControlFormat {
    /// elapsed formats seconds as 42s, 3m 05s or 1h 02m.
    static func elapsed(_ s: Int) -> String {
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m " + String(format: "%02ds", s % 60) }
        return "\(s / 3600)h " + String(format: "%02dm", (s % 3600) / 60)
    }

    /// tokens abbreviates a token count: 840, 12.4k, 196k.
    static func tokens(_ v: Int) -> String {
        if v < 1000 { return String(v) }
        if v >= 100_000 { return "\(v / 1000)k" }
        let s = String(format: "%.1f", Double(v) / 1000)
        return (s.hasSuffix(".0") ? String(s.dropLast(2)) : s) + "k"
    }
}

extension RunControlTone {
    func color(_ theme: Theme) -> Color {
        switch self {
        case .neutral: theme.mutedForeground
        case .warning: theme.warning
        case .destructive: theme.destructive
        case .success: theme.success
        }
    }
}

// MARK: - Working bar

/// RunControlWorkingBar is the indicator above the composer while a turn
/// runs. The clock counts from startedAt (and freezes at stoppedAt), the
/// activity label slides up when it changes, and the token count rolls.
///
///	RunControlWorkingBar(activity: .init("Editing", target: "pool.go"),
///	                     startedAt: turn.start, tokens: turn.tokens, onStop: stop)
struct RunControlWorkingBar: View {
    var activity: RunControlActivity
    var startedAt: Date
    var stoppedAt: Date?
    var tokens: Int
    var state: RunControlTurnState
    var onStop: () -> Void
    @Environment(\.theme) private var theme

    init(activity: RunControlActivity, startedAt: Date, stoppedAt: Date? = nil, tokens: Int,
         state: RunControlTurnState = .working, onStop: @escaping () -> Void = {}) {
        self.activity = activity
        self.startedAt = startedAt
        self.stoppedAt = stoppedAt
        self.tokens = tokens
        self.state = state
        self.onStop = onStop
    }

    var body: some View {
        HStack(spacing: 10) {
            RunControlTurnIcon(state: state)
            RunControlActivityLabel(activity: activity, live: state == .working)
                .layoutPriority(1)
            RunControlBarMeta(startedAt: startedAt, stoppedAt: stoppedAt, tokens: tokens)
            Spacer(minLength: 8)
            RunControlBarHint(state: state)
            if state != .interrupted {
                stopButton.transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, state == .interrupted ? 12 : 6)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.card))
        .overlay(alignment: .bottom) { RunControlSheen(active: state == .working) }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .hairline(radius: Theme.radius, color: theme.foreground.opacity(0.1))
        .animation(Motion.tween, value: state)
    }

    private var stopButton: some View {
        Button(action: onStop) {
            Image(systemName: "stop.fill").font(.system(size: 10, weight: .semibold))
        }
        .buttonStyle(.shadcn(.ghost, size: .iconSm))
        .help("Stop (esc)")
        .keyboardShortcut(.cancelAction)
        .disabled(state != .working)
        .accessibilityLabel("Stop")
    }
}

/// RunControlTurnIcon swaps the spinner for a stop glyph when the turn
/// is interrupted; stopping keeps the spinner in the destructive color.
private struct RunControlTurnIcon: View {
    var state: RunControlTurnState
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if state == .interrupted {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            } else {
                Spinner(size: 14).transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .frame(width: 16, height: 16)
        .foregroundStyle(color)
        .animation(Motion.snappy, value: state)
    }

    private var color: Color {
        switch state {
        case .working: theme.foreground
        case .stopping: theme.destructive
        case .interrupted: theme.mutedForeground
        }
    }
}

/// RunControlActivityLabel shows the activity, pushing the old label up
/// and the new one in from below when it changes. While live it shimmers.
private struct RunControlActivityLabel: View {
    var activity: RunControlActivity
    var live: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            line
                .id(activity)
                .transition(reduceMotion ? .opacity : .push(from: .bottom))
        }
        .clipped()
        .animation(Motion.smooth, value: activity)
    }

    private var line: some View {
        HStack(spacing: 4) {
            Text(activity.verb).font(.ui(.sm, .medium))
            if let target = activity.target {
                Text(target).font(.code(.sm)).truncationMode(.middle)
            }
        }
        .lineLimit(1)
        .foregroundStyle(live ? theme.foreground : theme.mutedForeground)
        .shimmer(live)
        .animation(Motion.tween, value: live)
    }
}

/// RunControlBarMeta is "· 42s · ↓ 12.4k tokens", ticking every second.
private struct RunControlBarMeta: View {
    var startedAt: Date
    var stoppedAt: Date?
    var tokens: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            dot
            TimelineView(.periodic(from: startedAt, by: 1)) { tl in
                let s = max(0, Int((stoppedAt ?? tl.date).timeIntervalSince(startedAt)))
                Text(RunControlFormat.elapsed(s)).numericRoll(s)
            }
            dot
            HStack(spacing: 2) {
                Image(systemName: "arrow.down").font(.system(size: 9, weight: .semibold))
                Text("\(RunControlFormat.tokens(tokens)) tokens").numericRoll(tokens)
            }
        }
        .font(.ui(.sm))
        .foregroundStyle(theme.mutedForeground)
        .lineLimit(1)
        .fixedSize()
    }

    private var dot: some View { Text("·").foregroundStyle(theme.mutedForeground.opacity(0.6)) }
}

/// RunControlBarHint is the trailing "esc to interrupt", or the state.
private struct RunControlBarHint: View {
    var state: RunControlTurnState
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .trailing) {
            switch state {
            case .working:
                HStack(spacing: 5) { Kbd("esc"); Text("to interrupt") }
                    .transition(.opacity)
            case .stopping:
                Text("Stopping…").foregroundStyle(theme.destructive).transition(.opacity)
            case .interrupted:
                Text("Interrupted").transition(.opacity)
            }
        }
        .font(.ui(.xs))
        .foregroundStyle(theme.mutedForeground)
        .fixedSize()
        .animation(Motion.tween, value: state)
    }
}

/// RunControlSheen is the 1pt indeterminate line along the bar's bottom
/// edge: a soft band that glides across while the turn runs. Under Reduce
/// Motion it breathes in place.
private struct RunControlSheen: View {
    var active: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if active {
                TimelineView(.animation) { tl in band(tl.date) }
                    .transition(.opacity)
            }
        }
        .frame(height: 1)
        .animation(.easeOut(duration: Motion.slow), value: active)
        .allowsHitTesting(false)
    }

    private func band(_ date: Date) -> some View {
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
        let tint = theme.foreground.opacity(theme.isDark ? 0.55 : 0.4)
        return GeometryReader { g in
            if reduceMotion {
                Rectangle().fill(tint.opacity(0.4 + 0.3 * sin(phase * 2 * .pi)))
            } else {
                let w = g.size.width * 0.35
                LinearGradient(colors: [.clear, tint, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: w)
                    .offset(x: -w + (g.size.width + w) * phase)
            }
        }
    }
}

// MARK: - Steer

/// RunControlSteerField is the inline field shown after an interrupt:
/// "Tell the agent what to do instead", with Resume and Steer actions.
/// It takes focus when it appears and its ring animates in.
struct RunControlSteerField: View {
    @Binding var text: String
    var placeholder: String
    var note: String
    var onSteer: (String) -> Void
    var onResume: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    init(text: Binding<String>, placeholder: String = "Tell the agent what to do instead",
         note: String = "Edits so far are kept", onSteer: @escaping (String) -> Void = { _ in },
         onResume: @escaping () -> Void = {}) {
        _text = text
        self.placeholder = placeholder
        self.note = note
        self.onSteer = onSteer
        self.onResume = onResume
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            field
            HStack(spacing: 8) {
                Image(systemName: "info.circle").font(.system(size: 11))
                Text(note)
                Spacer(minLength: 8)
                Button("Resume", action: onResume).buttonStyle(.shadcn(.ghost, size: .sm))
                steerButton
            }
            .font(.ui(.xs))
            .foregroundStyle(theme.mutedForeground)
        }
        .onAppear { focused = true }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.mutedForeground)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.ui(.sm))
                .focused($focused)
                .onSubmit(steer)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(theme.isDark ? theme.input.opacity(0.2) : theme.background))
        .hairline(radius: Theme.radius, color: focused ? theme.ring : theme.input)
        .focusRing(focused)
        .animation(Motion.hover, value: focused)
    }

    private var steerButton: some View {
        let empty = text.trimmingCharacters(in: .whitespaces).isEmpty
        return Button(action: steer) {
            HStack(spacing: 6) {
                Text("Steer")
                Image(systemName: "return").font(.system(size: 10, weight: .semibold))
            }
        }
        .buttonStyle(.shadcn(.default, size: .sm))
        .disabled(empty)
    }

    private func steer() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        onSteer(t)
    }
}

/// RunControlSteerNote is the sent steering message, pinned under the
/// working bar until the agent picks it up.
struct RunControlSteerNote: View {
    var text: String
    @Environment(\.theme) private var theme

    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .semibold))
            Text("Steering:").foregroundStyle(theme.mutedForeground)
            Text(text).foregroundStyle(theme.foreground).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.ui(.sm))
        .foregroundStyle(theme.mutedForeground)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted.opacity(theme.isDark ? 0.5 : 1)))
    }
}

/// RunControlTurn is the working bar with interrupt-and-steer: once the
/// turn is interrupted the steer field opens under the bar, and a sent
/// steering message slides in below it.
struct RunControlTurn: View {
    var activity: RunControlActivity
    var startedAt: Date
    var stoppedAt: Date?
    var tokens: Int
    var state: RunControlTurnState
    @Binding var steer: String
    var sentSteer: String?
    var onStop: () -> Void
    var onSteer: (String) -> Void
    var onResume: () -> Void

    init(activity: RunControlActivity, startedAt: Date, stoppedAt: Date? = nil, tokens: Int,
         state: RunControlTurnState, steer: Binding<String>, sentSteer: String? = nil,
         onStop: @escaping () -> Void = {}, onSteer: @escaping (String) -> Void = { _ in },
         onResume: @escaping () -> Void = {}) {
        self.activity = activity
        self.startedAt = startedAt
        self.stoppedAt = stoppedAt
        self.tokens = tokens
        self.state = state
        _steer = steer
        self.sentSteer = sentSteer
        self.onStop = onStop
        self.onSteer = onSteer
        self.onResume = onResume
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RunControlWorkingBar(activity: activity, startedAt: startedAt, stoppedAt: stoppedAt,
                                 tokens: tokens, state: state, onStop: onStop)
            HeightCollapse(isOpen: state == .interrupted) {
                RunControlSteerField(text: $steer, onSteer: onSteer, onResume: onResume)
                    .padding(.top, 10)
            }
            if let sentSteer, state == .working {
                RunControlSteerNote(sentSteer)
                    .padding(.top, 8)
                    .appearTransition(from: .top)
            }
        }
        .animation(Motion.smooth, value: sentSteer)
        .animation(Motion.smooth, value: state)
    }
}

// MARK: - Notice

/// RunControlNotice is the card a stalled turn shows: a tinted icon tile,
/// a title and detail, trailing actions and an optional footer. Tone and
/// icon changes tween; turning success bounces the icon once.
struct RunControlNotice<Actions: View, Footer: View>: View {
    var tone: RunControlTone
    var systemImage: String
    var title: String
    var detail: String
    let actions: Actions
    let footer: Footer
    @State private var successes = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(tone: RunControlTone, systemImage: String, title: String, detail: String,
         @ViewBuilder actions: () -> Actions, @ViewBuilder footer: () -> Footer) {
        self.tone = tone
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
        self.actions = actions()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                icon
                text.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) { actions }
            }
            footer
        }
        .padding(12)
        .background(background)
        .hairline(radius: Theme.radiusXL, color: tint.opacity(tone == .neutral ? 0.25 : 0.3))
        .animation(Motion.tween, value: tone)
        .onChange(of: tone) { _, t in
            if t == .success && !reduceMotion { successes += 1 }
        }
    }

    private var tint: Color { tone.color(theme) }

    private var background: some View {
        RoundedRectangle(cornerRadius: Theme.radiusXL)
            .fill(theme.card)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusXL)
                .fill(tint.opacity(theme.isDark ? 0.06 : 0.04)))
    }

    private var icon: some View {
        Image(systemName: systemImage)
            .font(.system(size: 14, weight: .semibold))
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.bounce, value: successes)
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(tint.opacity(theme.isDark ? 0.15 : 0.1)))
            .animation(Motion.snappy, value: systemImage)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.ui(.sm, .semibold))
                .foregroundStyle(theme.foreground)
                .contentTransition(.opacity)
            Text(.inlineMarkdown(detail, size: .xs))
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground)
                .contentTransition(.opacity)
        }
        .lineLimit(1)
        .animation(Motion.tween, value: title)
        .animation(Motion.tween, value: detail)
    }
}

extension RunControlNotice where Footer == EmptyView {
    init(tone: RunControlTone, systemImage: String, title: String, detail: String,
         @ViewBuilder actions: () -> Actions) {
        self.init(tone: tone, systemImage: systemImage, title: title, detail: detail,
                  actions: actions, footer: { EmptyView() })
    }
}

/// RunControlRetryButton is a Retry button that turns into a spinner
/// while retrying and fades out once recovered.
struct RunControlRetryButton: View {
    var title: String
    var phase: RunControlRecovery
    var variant: ButtonVariant
    var action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String = "Retry", phase: RunControlRecovery, variant: ButtonVariant = .outline,
         action: @escaping () -> Void = {}) {
        self.title = title
        self.phase = phase
        self.variant = variant
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZStack {
                    if phase == .retrying {
                        Spinner(size: 12).transition(Motion.swap(reduceMotion: reduceMotion))
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .transition(Motion.swap(reduceMotion: reduceMotion))
                    }
                }
                .frame(width: 12, height: 12)
                Text(phase == .retrying ? "Retrying" : title).contentTransition(.opacity)
            }
        }
        .buttonStyle(.shadcn(variant, size: .sm))
        .disabled(phase != .failed)
        .opacity(phase == .recovered ? 0 : 1)
        .animation(Motion.snappy, value: phase)
    }
}

// MARK: - Rate limit

/// RunControlRateLimitNotice counts down to retryAt and retries on its
/// own when the countdown ends. The ring drains in real time; the seconds
/// roll. Pass retrying or recovered to show the outcome.
///
///	RunControlRateLimitNotice(retryAt: limit.reset, window: 30, attempt: 2,
///	                          onAutoRetry: retry)
struct RunControlRateLimitNotice: View {
    var retryAt: Date
    var window: Double
    var limit: String
    var attempt: Int
    var maxAttempts: Int
    var phase: RunControlRecovery
    var onRetryNow: () -> Void
    var onAutoRetry: () -> Void

    init(retryAt: Date, window: Double, limit: String = "claude-opus-5 · output tokens per minute",
         attempt: Int = 1, maxAttempts: Int = 5, phase: RunControlRecovery = .failed,
         onRetryNow: @escaping () -> Void = {}, onAutoRetry: @escaping () -> Void = {}) {
        self.retryAt = retryAt
        self.window = window
        self.limit = limit
        self.attempt = attempt
        self.maxAttempts = maxAttempts
        self.phase = phase
        self.onRetryNow = onRetryNow
        self.onAutoRetry = onAutoRetry
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: phase != .failed)) { tl in
            notice(remaining: max(0, retryAt.timeIntervalSince(tl.date)))
        }
        .task(id: RunControlRetryKey(retryAt: retryAt, phase: phase)) {
            guard phase == .failed else { return }
            let wait = retryAt.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            if !Task.isCancelled { onAutoRetry() }
        }
    }

    private func notice(remaining: Double) -> some View {
        let shown: RunControlRecovery = phase == .failed && remaining <= 0 ? .retrying : phase
        return RunControlNotice(tone: shown == .recovered ? .success : .warning,
                                systemImage: symbol(shown), title: title(shown),
                                detail: detail(shown)) {
            if shown == .failed {
                RunControlCountdownRing(remaining: remaining, window: window)
            }
            RunControlRetryButton("Retry now", phase: shown, action: onRetryNow)
        }
    }

    private func symbol(_ p: RunControlRecovery) -> String {
        switch p {
        case .failed: "hourglass"
        case .retrying: "arrow.clockwise"
        case .recovered: "checkmark"
        }
    }

    private func title(_ p: RunControlRecovery) -> String {
        switch p {
        case .failed: "Rate limited"
        case .retrying: "Retrying…"
        case .recovered: "Back on track"
        }
    }

    private func detail(_ p: RunControlRecovery) -> String {
        switch p {
        case .failed: "\(limit) · attempt \(attempt) of \(maxAttempts)"
        case .retrying: "Sending the request again"
        case .recovered: "Resumed after \(Int(window))s"
        }
    }
}

private struct RunControlRetryKey: Hashable {
    var retryAt: Date
    var phase: RunControlRecovery
}

/// RunControlCountdownRing is a 28pt ring that drains as remaining runs
/// down from window, with the whole seconds rolling in its center.
struct RunControlCountdownRing: View {
    var remaining: Double
    var window: Double
    @Environment(\.theme) private var theme

    var body: some View {
        let secs = Int(remaining.rounded(.up))
        ZStack {
            Circle().stroke(theme.warning.opacity(0.18), lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(0, min(1, remaining / max(window, 0.001))))
                .stroke(theme.warning, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(secs)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(theme.foreground)
                .numericRoll(secs)
        }
        .frame(width: 28, height: 28)
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
        .accessibilityLabel("Retrying in \(secs) seconds")
    }
}

// MARK: - Network error

/// RunControlNetworkNotice is a dropped connection with a Retry button
/// that spins while retrying; recovered turns it green.
struct RunControlNetworkNotice: View {
    var message: String
    var detail: String
    var phase: RunControlRecovery
    var onRetry: () -> Void

    init(message: String = "Connection lost", detail: String = "`api.anthropic.com` · ECONNRESET after 3 attempts",
         phase: RunControlRecovery = .failed, onRetry: @escaping () -> Void = {}) {
        self.message = message
        self.detail = detail
        self.phase = phase
        self.onRetry = onRetry
    }

    var body: some View {
        RunControlNotice(tone: tone, systemImage: symbol, title: title, detail: shownDetail) {
            RunControlRetryButton(phase: phase, action: onRetry)
        }
    }

    private var tone: RunControlTone {
        switch phase {
        case .failed: .destructive
        case .retrying: .neutral
        case .recovered: .success
        }
    }

    private var symbol: String {
        switch phase {
        case .failed: "wifi.exclamationmark"
        case .retrying: "wifi"
        case .recovered: "checkmark"
        }
    }

    private var title: String {
        switch phase {
        case .failed: message
        case .retrying: "Reconnecting…"
        case .recovered: "Reconnected"
        }
    }

    private var shownDetail: String {
        phase == .recovered ? "Picking up where the turn stopped" : detail
    }
}

// MARK: - Tool timeout

/// RunControlToolTimeoutNotice is a tool call that ran past its limit,
/// with the tail of its output and Retry or Run in background.
struct RunControlToolTimeoutNotice: View {
    var command: String
    var timeout: Int
    var output: [String]
    var phase: RunControlRecovery
    var onRetry: () -> Void
    var onBackground: () -> Void
    @Environment(\.theme) private var theme

    init(command: String, timeout: Int, output: [String] = [], phase: RunControlRecovery = .failed,
         onRetry: @escaping () -> Void = {}, onBackground: @escaping () -> Void = {}) {
        self.command = command
        self.timeout = timeout
        self.output = output
        self.phase = phase
        self.onRetry = onRetry
        self.onBackground = onBackground
    }

    var body: some View {
        RunControlNotice(tone: phase == .recovered ? .success : .warning,
                         systemImage: phase == .recovered ? "checkmark" : "timer",
                         title: phase == .recovered ? "Running in background" : "Tool timed out",
                         detail: detail) {
            if phase != .recovered {
                Button("Run in background", action: onBackground)
                    .buttonStyle(.shadcn(.ghost, size: .sm))
                    .transition(.opacity)
            }
            RunControlRetryButton(phase: phase, action: onRetry)
        } footer: {
            HeightCollapse(isOpen: phase == .failed && !output.isEmpty) { tail.padding(.top, 10) }
        }
        .animation(Motion.smooth, value: phase)
    }

    private var detail: String {
        if phase == .recovered { return "`\(command)` · you'll be notified when it exits" }
        return "`\(command)` exceeded \(RunControlFormat.elapsed(timeout))"
    }

    private var tail: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(output.indices, id: \.self) { i in
                Text(output[i]).font(.code(.xs)).lineLimit(1)
            }
        }
        .foregroundStyle(theme.mutedForeground)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(theme.muted.opacity(theme.isDark ? 0.5 : 1)))
    }
}

// MARK: - Context full

/// RunControlContextNotice is a full context window with a Compact
/// action. While compacting, the meter drains toward the compacted size,
/// the percentage rolls, and the steps check off one after another.
///
///	RunControlContextNotice(used: 196_400, limit: 200_000, phase: .compacting(0.4))
struct RunControlContextNotice: View {
    var used: Int
    var limit: Int
    var compactedTo: Int
    var phase: RunControlCompaction
    var onCompact: () -> Void
    var onNewSession: () -> Void
    @Environment(\.theme) private var theme

    init(used: Int, limit: Int, compactedTo: Int = 41_200, phase: RunControlCompaction = .full,
         onCompact: @escaping () -> Void = {}, onNewSession: @escaping () -> Void = {}) {
        self.used = used
        self.limit = limit
        self.compactedTo = compactedTo
        self.phase = phase
        self.onCompact = onCompact
        self.onNewSession = onNewSession
    }

    var body: some View {
        RunControlNotice(tone: tone, systemImage: symbol, title: title, detail: detail) {
            actions
        } footer: {
            VStack(alignment: .leading, spacing: 0) {
                RunControlContextMeter(used: shownUsed, limit: limit, tone: tone, compacting: isCompacting)
                    .padding(.top, 12)
                HeightCollapse(isOpen: isCompacting) {
                    RunControlCompactionSteps(progress: progress).padding(.top, 10)
                }
            }
        }
    }

    private var progress: Double {
        switch phase {
        case .full: 0
        case .compacting(let p): max(0, min(1, p))
        case .compacted: 1
        }
    }

    private var isCompacting: Bool {
        if case .compacting = phase { return true }
        return false
    }

    // shownUsed eases from used to compactedTo as the pass progresses.
    private var shownUsed: Int {
        let eased = 1 - pow(1 - progress, 2)
        return used - Int(Double(used - compactedTo) * eased)
    }

    private var tone: RunControlTone {
        switch phase {
        case .full: .destructive
        case .compacting: .neutral
        case .compacted: .success
        }
    }

    private var symbol: String {
        switch phase {
        case .full: "rectangle.stack.badge.minus"
        case .compacting: "arrow.down.right.and.arrow.up.left"
        case .compacted: "checkmark"
        }
    }

    private var title: String {
        switch phase {
        case .full: "Context window full"
        case .compacting: "Compacting conversation…"
        case .compacted: "Compacted"
        }
    }

    private var detail: String {
        switch phase {
        case .full: "The turn paused. Compact to summarize older messages and keep going."
        case .compacting: "Summarizing older turns; pinned files stay verbatim"
        case .compacted: "Freed \(RunControlFormat.tokens(used - compactedTo)) tokens · continuing the turn"
        }
    }

    @ViewBuilder private var actions: some View {
        if phase == .full {
            Button("New session", action: onNewSession).buttonStyle(.shadcn(.ghost, size: .sm))
                .transition(.opacity)
            Button(action: onCompact) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 10, weight: .semibold))
                    Text("Compact")
                }
            }
            .buttonStyle(.shadcn(.default, size: .sm))
            .transition(.opacity)
        } else if isCompacting {
            Text("\(Int(progress * 100))%")
                .font(.ui(.sm, .medium))
                .foregroundStyle(theme.mutedForeground)
                .numericRoll(Int(progress * 100))
                .transition(.opacity)
        }
    }
}

/// RunControlContextMeter is the usage track with used / limit beside it.
/// The fill width springs and its color tweens; it shimmers while compacting.
struct RunControlContextMeter: View {
    var used: Int
    var limit: Int
    var tone: RunControlTone
    var compacting: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let f = min(1, Double(used) / Double(max(1, limit)))
        HStack(spacing: 10) {
            track(f)
            Text("\(RunControlFormat.tokens(used)) / \(RunControlFormat.tokens(limit))")
                .font(.ui(.xs, .medium))
                .foregroundStyle(theme.mutedForeground)
                .numericRoll(used)
                .frame(width: 84, alignment: .trailing)
        }
    }

    private func track(_ f: Double) -> some View {
        GeometryReader { g in
            Capsule()
                .fill(fill)
                .frame(width: max(4, g.size.width * f))
                .shimmer(compacting, duration: 1.2)
                .animation(Motion.smooth, value: f)
        }
        .frame(height: 6)
        .background(Capsule().fill(theme.muted))
        .clipShape(Capsule())
        .animation(Motion.tween, value: tone)
        .accessibilityLabel("Context used")
        .accessibilityValue("\(Int(f * 100)) percent")
    }

    private var fill: Color {
        tone == .neutral ? theme.foreground.opacity(0.7) : tone.color(theme)
    }
}

/// RunControlCompactionSteps checks off the compaction steps as progress
/// passes each one.
private struct RunControlCompactionSteps: View {
    var progress: Double
    private static let steps: [(String, Double)] = [
        ("Summarizing 48 earlier messages", 0.45),
        ("Keeping 6 pinned files verbatim", 0.7),
        ("Dropping stale tool output", 1.0),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Self.steps.indices, id: \.self) { i in
                RunControlCompactionStep(title: Self.steps[i].0, status: status(i))
                    .staggeredAppear(index: i)
            }
        }
    }

    private func status(_ i: Int) -> ActivityStatus {
        let end = Self.steps[i].1
        let start = i == 0 ? 0 : Self.steps[i - 1].1
        if progress >= end { return .success }
        if progress >= start { return .running }
        return .pending
    }
}

private struct RunControlCompactionStep: View {
    var title: String
    var status: ActivityStatus
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            StatusIcon(status, size: 12, spinner: true)
            Text(title)
                .font(.ui(.xs))
                .foregroundStyle(status == .pending ? theme.mutedForeground : theme.foreground)
                .shimmer(status == .running)
                .animation(Motion.tween, value: status)
        }
    }
}

// MARK: - Previews

/// RunControlScript reports how many of its cue times have passed since it
/// appeared, so previews step through states on a known schedule.
private struct RunControlScript<Content: View>: View {
    var cues: [Double]
    let content: (Int, Double, Date) -> Content
    @State private var start = Date.now

    init(_ cues: [Double], @ViewBuilder content: @escaping (Int, Double, Date) -> Content) {
        self.cues = cues
        self.content = content
    }

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.1)) { tl in
            let t = tl.date.timeIntervalSince(start)
            content(max(0, cues.filter { $0 <= t }.count - 1), t, start)
        }
    }
}

/// RunControlComposerStub stands in for the prompt input under the bar.
private struct RunControlComposerStub: View {
    var text = "Queue a follow-up…"
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            Text(text).foregroundStyle(theme.mutedForeground)
            Spacer()
            KbdGroup { Kbd("⌘"); Kbd("↩") }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
    }
}

private struct RunControlRunningDemo: View {
    private static let activities = [
        RunControlActivity("Reading", target: "internal/pool/pool.go"),
        RunControlActivity("Editing", target: "internal/pool/pool.go"),
        RunControlActivity("Running", target: "go test ./internal/pool"),
    ]

    var body: some View {
        RunControlScript([0, 0.9, 2.4]) { step, t, start in
            VStack(alignment: .leading, spacing: 8) {
                RunControlWorkingBar(activity: Self.activities[step], startedAt: start.addingTimeInterval(-41),
                                     tokens: 12_380 + Int(t / 0.4) * 140)
                RunControlComposerStub()
            }
        }
    }
}

private struct RunControlInterruptDemo: View {
    @State private var steer = ""
    private static let message = "Use sync.Pool instead of the free list"

    var body: some View {
        RunControlScript([0, 0.4, 0.7, 1.0, 1.2, 2.4]) { step, _, start in
            RunControlTurn(activity: activity(step), startedAt: start.addingTimeInterval(-42),
                           stoppedAt: step >= 1 && step < 5 ? start.addingTimeInterval(0.4) : nil,
                           tokens: step >= 5 ? 14_020 : 13_610, state: state(step), steer: $steer,
                           sentSteer: step >= 5 ? Self.message : nil)
                .onChange(of: step, initial: true) {
                    steer = step >= 3 && step < 5 ? String(Self.message.prefix(step == 3 ? 16 : 99)) : ""
                }
        }
    }

    private func state(_ step: Int) -> RunControlTurnState {
        switch step {
        case 0: .working
        case 1: .stopping
        case 2, 3, 4: .interrupted
        default: .working
        }
    }

    private func activity(_ step: Int) -> RunControlActivity {
        step >= 5 ? RunControlActivity("Re-planning", target: "internal/pool/pool.go")
            : RunControlActivity("Editing", target: "internal/pool/pool.go")
    }
}

private struct RunControlRateLimitDemo: View {
    var body: some View {
        RunControlScript([0, 6, 7.2]) { step, _, start in
            VStack(alignment: .leading, spacing: 8) {
                RunControlRateLimitNotice(retryAt: start.addingTimeInterval(6), window: 7.5,
                                          limit: "claude-opus-5 · 80k output tokens/min", attempt: 2,
                                          phase: step == 2 ? .recovered : (step == 1 ? .retrying : .failed))
                if step == 2 {
                    RunControlWorkingBar(activity: RunControlActivity("Editing", target: "internal/pool/pool.go"),
                                         startedAt: start.addingTimeInterval(-61), tokens: 18_240)
                        .appearTransition()
                }
            }
            .animation(Motion.gentle, value: step)
        }
    }
}

private struct RunControlCompactDemo: View {
    var body: some View {
        RunControlScript([0, 0.6, 3.2]) { step, t, _ in
            RunControlContextNotice(used: 196_400, limit: 200_000, phase: phase(step, t))
        }
    }

    private func phase(_ step: Int, _ t: Double) -> RunControlCompaction {
        switch step {
        case 0: .full
        case 1: .compacting(((t - 0.6) / 0.5).rounded(.down) * 0.5 / 2.6)
        default: .compacted
        }
    }
}

private struct RunControlErrorDemo: View {
    private static let output = [
        "=== RUN   TestPoolConcurrentGet",
        "--- still running after 120s (goroutine 42 blocked on chan receive)",
    ]

    var body: some View {
        RunControlScript([0, 1.8, 3.0]) { step, _, _ in
            VStack(alignment: .leading, spacing: 10) {
                RunControlNetworkNotice(phase: recovery(step))
                RunControlToolTimeoutNotice(command: "go test -race ./internal/pool", timeout: 120,
                                            output: Self.output, phase: step == 2 ? .recovered : .failed)
            }
        }
    }

    private func recovery(_ step: Int) -> RunControlRecovery {
        [.failed, .retrying, .recovered][min(step, 2)]
    }
}

#Preview("Run Control") {
    RunControlRunningDemo()
        .previewSurface(height: 240)
}

#Preview("Run Control · Interrupted") {
    RunControlInterruptDemo()
        .previewSurface(height: 240)
}

#Preview("Run Control · Rate Limited") {
    RunControlRateLimitDemo()
        .previewSurface(height: 240)
}

#Preview("Run Control · Compacting") {
    RunControlCompactDemo()
        .previewSurface(height: 260)
}

#Preview("Run Control · Error Retry") {
    RunControlErrorDemo()
        .previewSurface(height: 300)
}
