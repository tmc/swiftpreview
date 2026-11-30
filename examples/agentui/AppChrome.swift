// AppChrome is the window chrome of a native coding agent: a session
// sidebar grouped by repository and git worktree, a bottom status bar,
// and a stack of notification toasts for background work.
//
//	ChromeSidebar(repos: repos, selection: $selected)
//	ChromeStatusBar(status: status)
//	ChromeToastStack(toasts: $toasts)
//
// Every view animates from plain data: hand it new values and the
// selection slides, numbers roll, dots pulse and toasts rise.

import SwiftUI

// MARK: - Model

/// ChromeSessionState is what a session is doing right now.
enum ChromeSessionState: Hashable {
    case idle, running, needsApproval, failed
}

/// ChromeSession is one agent conversation in the sidebar.
struct ChromeSession: Identifiable, Hashable {
    var id: String
    var title: String
    var state: ChromeSessionState = .idle
    var unread = false
    /// activity is shown under the title while running ("Running go test").
    var activity: String?
    /// age is the short time since the last message ("2m", "1h").
    var age = ""
}

/// ChromeWorktree is a git worktree of a repository and its sessions.
struct ChromeWorktree: Identifiable, Hashable {
    var branch: String
    /// path names the worktree directory; it is the identity.
    var path: String
    var sessions: [ChromeSession]

    var id: String { path }
}

/// ChromeRepo is a repository and its worktrees.
struct ChromeRepo: Identifiable, Hashable {
    var name: String
    var worktrees: [ChromeWorktree]

    var id: String { name }
    var monogram: String { String(name.prefix(2)).capitalized }
}

extension Motion {
    /// chromeFade is a quick fade for labels that leave as the sidebar
    /// collapses, so only the icons are seen moving.
    static var chromeFade: AnyTransition { .opacity.animation(.easeOut(duration: quick)) }
}

extension Theme {
    /// chromeUnread is the unread-dot blue.
    var chromeUnread: Color { isDark ? Color(hex: 0x60A5FA) : Color(hex: 0x2563EB) }
    /// chromeSidebar is the sidebar and status bar fill, a step off the background.
    var chromeSidebar: Color { isDark ? Color(hex: 0x111113) : Color(hex: 0xFAFAFA) }
}

// MARK: - Sidebar

/// ChromeSidebar lists sessions grouped by repository and worktree, with
/// a New session button and a search field. The selection highlight
/// slides between rows; collapsed shows icons only.
///
///	ChromeSidebar(repos: repos, selection: $selected, collapsed: compact)
struct ChromeSidebar: View {
    static let expandedWidth: CGFloat = 248
    static let collapsedWidth: CGFloat = 52

    var repos: [ChromeRepo]
    @Binding var selection: String?
    var collapsed: Bool
    var onNewSession: () -> Void
    private var externalQuery: Binding<String>?
    @State private var localQuery = ""
    @State private var closed: Set<String> = []
    @Namespace private var namespace
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(repos: [ChromeRepo], selection: Binding<String?>, query: Binding<String>? = nil,
         collapsed: Bool = false, onNewSession: @escaping () -> Void = {}) {
        self.repos = repos
        _selection = selection
        externalQuery = query
        self.collapsed = collapsed
        self.onNewSession = onNewSession
    }

    private var query: Binding<String> { externalQuery ?? $localQuery }

    var body: some View {
        VStack(spacing: 0) {
            ChromeSidebarHeader(query: query, collapsed: collapsed, onNewSession: onNewSession)
            ScrollView { list }
                .scrollIndicators(.never)
        }
        .frame(width: collapsed ? Self.collapsedWidth : Self.expandedWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.chromeSidebar)
        .overlay(alignment: .trailing) { Separator(vertical: true) }
        .clipped()
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: collapsed)
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: selection)
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: query.wrappedValue)
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: repos)
    }

    private var list: some View {
        let shown = ChromeSidebar.filter(repos, query: query.wrappedValue)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, repo in
                ChromeRepoSection(repo: repo, index: i, isOpen: !closed.contains(repo.id),
                                  collapsed: collapsed, selection: $selection, namespace: namespace,
                                  toggle: { toggle(repo.id) })
                    .appearTransition(from: .top, distance: 4)
            }
            if shown.isEmpty {
                ChromeSidebarEmpty(query: query.wrappedValue, collapsed: collapsed)
                    .appearTransition()
            }
        }
        .padding(.horizontal, collapsed ? 6 : 8)
        .padding(.vertical, 6)
    }

    private func toggle(_ id: String) {
        withMotion(Motion.smooth) {
            if closed.contains(id) { closed.remove(id) } else { closed.insert(id) }
        }
    }

    /// filter keeps sessions whose title, branch or repository matches query.
    static func filter(_ repos: [ChromeRepo], query: String) -> [ChromeRepo] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return repos }
        return repos.compactMap { repo in
            if repo.name.localizedCaseInsensitiveContains(q) { return repo }
            var r = repo
            r.worktrees = repo.worktrees.compactMap { wt in
                if wt.branch.localizedCaseInsensitiveContains(q) { return wt }
                var w = wt
                w.sessions = wt.sessions.filter { $0.title.localizedCaseInsensitiveContains(q) }
                return w.sessions.isEmpty ? nil : w
            }
            return r.worktrees.isEmpty ? nil : r
        }
    }
}

/// ChromeSidebarHeader is the New session button and search field, or
/// two icon buttons when the sidebar is collapsed.
struct ChromeSidebarHeader: View {
    @Binding var query: String
    var collapsed: Bool
    var onNewSession: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            if collapsed {
                VStack(spacing: 4) {
                    iconButton("square.and.pencil", help: "New session", action: onNewSession)
                    iconButton("magnifyingglass", help: "Search sessions", action: {})
                }
                .transition(.opacity)
            } else {
                VStack(spacing: 8) {
                    ChromeNewSessionButton(action: onNewSession)
                    ChromeSearchField(query: $query)
                }
                .frame(width: ChromeSidebar.expandedWidth - 16)
                .transition(Motion.chromeFade)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
        }
        .buttonStyle(.shadcn(.ghost, size: .icon))
        .help(help)
    }
}

/// ChromeNewSessionButton is the full-width outline New session button.
struct ChromeNewSessionButton: View {
    var action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "square.and.pencil").font(.system(size: 12, weight: .medium))
                Text("New session")
                Spacer(minLength: 0)
                Text("⌘N").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.shadcn(.outline, size: .sm))
    }
}

/// ChromeSearchField filters the sidebar. Its border and ring fade in on
/// focus; the ⌘K hint swaps for a clear button while there is a query.
struct ChromeSearchField: View {
    @Binding var query: String
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.mutedForeground)
            TextField("Search sessions", text: $query)
                .textFieldStyle(.plain)
                .font(.ui(.sm))
                .focused($focused)
            trailing
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: Theme.radiusMD)
            .fill(theme.isDark ? Color.white.opacity(0.04) : theme.background))
        .hairline(radius: Theme.radiusMD, color: focused ? theme.ring : theme.input)
        .focusRing(focused, radius: Theme.radiusMD)
        .animation(Motion.hover, value: focused)
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: query.isEmpty)
    }

    @ViewBuilder private var trailing: some View {
        if query.isEmpty {
            Text("⌘K")
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground)
                .padding(.horizontal, 5)
                .frame(height: 18)
                .background(RoundedRectangle(cornerRadius: Theme.radiusSM).fill(theme.muted))
                .transition(Motion.swap(reduceMotion: reduceMotion))
        } else {
            Button { query = "" } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.mutedForeground)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.pressable)
            .transition(Motion.swap(reduceMotion: reduceMotion))
        }
    }
}

/// ChromeRepoSection is one repository: a header that folds the group
/// and, beneath it, each worktree and its sessions.
struct ChromeRepoSection: View {
    var repo: ChromeRepo
    var index: Int
    var isOpen: Bool
    var collapsed: Bool
    @Binding var selection: String?
    var namespace: Namespace.ID
    var toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if collapsed {
                ChromeRepoMonogram(repo: repo, first: index == 0).transition(Motion.chromeFade)
            } else {
                ChromeRepoHeader(repo: repo, isOpen: isOpen, toggle: toggle).transition(Motion.chromeFade)
            }
            HeightCollapse(isOpen: isOpen || collapsed) {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(repo.worktrees) { wt in worktree(wt) }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func worktree(_ wt: ChromeWorktree) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if !collapsed {
                ChromeWorktreeHeader(worktree: wt).transition(Motion.chromeFade)
            }
            ForEach(Array(wt.sessions.enumerated()), id: \.element.id) { i, s in
                ChromeSessionRow(session: s, isSelected: selection == s.id, collapsed: collapsed,
                                 namespace: namespace) { selection = s.id }
                    .staggeredAppear(index: i)
                    .appearTransition()
            }
        }
    }
}

/// ChromeRepoHeader is the repository title with a fold chevron and the
/// number of running sessions.
struct ChromeRepoHeader: View {
    var repo: ChromeRepo
    var isOpen: Bool
    var toggle: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        let running = repo.worktrees.flatMap(\.sessions).filter { $0.state == .running }.count
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 11, weight: .medium))
                Text(repo.name).font(.ui(.xs, .semibold))
                Chevron(isOpen: isOpen, size: 8).opacity(hovering ? 1 : 0.5)
                Spacer(minLength: 0)
                if running > 0 {
                    Text("\(running) running")
                        .font(.ui(.xs))
                        .numericRoll(running)
                        .transition(.opacity)
                }
            }
            .foregroundStyle(hovering ? theme.foreground : theme.mutedForeground)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
            .animation(Motion.hover, value: hovering)
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .padding(.top, 4)
    }
}

/// ChromeRepoMonogram stands in for the repository header when collapsed.
struct ChromeRepoMonogram: View {
    var repo: ChromeRepo
    var first: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            if !first { Separator().padding(.horizontal, 6) }
            Text(repo.monogram)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.mutedForeground)
                .frame(width: 24, height: 20)
                .background(RoundedRectangle(cornerRadius: Theme.radiusSM).fill(theme.muted))
                .help(repo.name)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, first ? 2 : 4)
        .padding(.bottom, 4)
    }
}

/// ChromeWorktreeHeader is the branch label above a worktree's sessions.
struct ChromeWorktreeHeader: View {
    var worktree: ChromeWorktree
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 9, weight: .semibold))
            Text(worktree.branch).font(.code(.xs)).lineLimit(1).layoutPriority(1)
            Text(worktree.path)
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .foregroundStyle(theme.mutedForeground.opacity(0.9))
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 22)
    }
}

/// ChromeSessionRow is one session: status glyph, title, the running
/// activity line, and an unread dot or age. The selection background is
/// matched across rows so it slides.
struct ChromeSessionRow: View {
    var session: ChromeSession
    var isSelected: Bool
    var collapsed: Bool
    var namespace: Namespace.ID
    var select: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: select) {
            HStack(alignment: .top, spacing: 8) {
                ChromeSessionGlyph(state: session.state, unread: session.unread && collapsed,
                                   collapsed: collapsed)
                    .frame(height: 18)
                if !collapsed {
                    ChromeSessionLabel(session: session, isSelected: isSelected)
                        .transition(Motion.chromeFade)
                }
            }
            .padding(.horizontal, collapsed ? 0 : 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
            .background { if isSelected { selectionFill } }
            .hoverHighlight(radius: Theme.radiusMD)
        }
        .buttonStyle(.pressable)
        .help(collapsed ? session.title : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var selectionFill: some View {
        RoundedRectangle(cornerRadius: Theme.radiusMD)
            .fill(theme.isDark ? Color.white.opacity(0.075) : theme.background)
            .hairline(radius: Theme.radiusMD, color: theme.isDark ? Color.white.opacity(0.06) : theme.border)
            .shadow(color: .black.opacity(theme.isDark ? 0 : 0.05), radius: 1.5, y: 1)
            .matchedGeometryEffect(id: "chrome.selection", in: namespace)
    }
}

/// ChromeSessionLabel is the title, activity line and trailing meta of
/// an expanded session row.
struct ChromeSessionLabel: View {
    var session: ChromeSession
    var isSelected: Bool
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let running = session.state == .running
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title)
                    .font(.ui(.sm, session.unread ? .semibold : .regular))
                    .foregroundStyle(isSelected || session.unread ? theme.foreground : theme.foreground.opacity(0.8))
                    .lineLimit(1)
                    .frame(height: 18)
                HeightCollapse(isOpen: running && session.activity != nil) {
                    Text(session.activity ?? "")
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                        .lineLimit(1)
                        .shimmer(running, duration: 2.4)
                        .padding(.top, 1)
                }
            }
            Spacer(minLength: 4)
            ChromeSessionMeta(session: session).frame(height: 18)
        }
        .animation(Motion.tween, value: session.unread)
    }
}

/// ChromeSessionMeta is the unread dot, or the session's age.
struct ChromeSessionMeta: View {
    var session: ChromeSession
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .trailing) {
            if session.unread {
                Circle()
                    .fill(theme.chromeUnread)
                    .frame(width: 7, height: 7)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
                    .accessibilityLabel("Unread")
            } else if !session.age.isEmpty && session.state != .running {
                Text(session.age)
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground.opacity(0.8))
                    .monospacedDigit()
                    .transition(.opacity)
            }
        }
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: session.unread)
    }
}

/// ChromeSessionGlyph is the leading status mark: a live pulse while
/// running, a raised hand awaiting approval, a warning on failure, and a
/// quiet ring (a bubble, when collapsed) when idle.
struct ChromeSessionGlyph: View {
    var state: ChromeSessionState
    var unread = false
    var collapsed = false
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            mark
                .id(state)
                .transition(Motion.swap(reduceMotion: reduceMotion))
        }
        .frame(width: collapsed ? 22 : 14, height: 18)
        .overlay(alignment: .topTrailing) {
            if unread {
                Circle()
                    .fill(theme.chromeUnread)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().strokeBorder(theme.chromeSidebar, lineWidth: 1.5).padding(-1.5))
                    .offset(x: 1, y: 0)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .animation(Motion.resolve(Motion.tween, reduceMotion: reduceMotion), value: state)
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: unread)
    }

    @ViewBuilder private var mark: some View {
        switch state {
        case .running:
            ChromePulseDot(color: theme.success)
        case .needsApproval:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.warning)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(theme.destructive)
        case .idle:
            if collapsed {
                Image(systemName: "bubble.left")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(theme.mutedForeground)
            } else {
                Circle()
                    .strokeBorder(theme.mutedForeground.opacity(0.55), lineWidth: 1.25)
                    .frame(width: 8, height: 8)
            }
        }
    }
}

/// ChromePulseDot is a solid dot with a ring that expands and fades every
/// 1.6s. With Reduce Motion the dot breathes in place instead.
struct ChromePulseDot: View {
    var color: Color
    var size: CGFloat = 7
    var period = 1.6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let phase = t.truncatingRemainder(dividingBy: period) / period
            ZStack {
                if !reduceMotion {
                    Circle()
                        .fill(color.opacity(0.45 * (1 - phase)))
                        .scaleEffect(1 + 1.3 * easeOut(phase))
                }
                Circle()
                    .fill(color)
                    .opacity(reduceMotion ? 0.65 + 0.35 * cos(phase * 2 * .pi) : 1)
            }
            .frame(width: size, height: size)
        }
        .frame(width: size * 2.4, height: size * 2.4)
        .accessibilityLabel("Running")
    }

    private func easeOut(_ x: Double) -> Double { 1 - (1 - x) * (1 - x) }
}

/// ChromeSidebarEmpty is shown when search matches nothing.
struct ChromeSidebarEmpty: View {
    var query: String
    var collapsed: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .light))
            if !collapsed {
                Text("No sessions match “\(query)”").font(.ui(.xs))
            }
        }
        .foregroundStyle(theme.mutedForeground)
        .frame(maxWidth: .infinity)
        .padding(.top, 32)
    }
}

// MARK: - Status bar

/// ChromePermissionMode is how much the agent may do without asking.
enum ChromePermissionMode: CaseIterable, Hashable {
    case ask, acceptEdits, plan, bypass

    var title: String {
        switch self {
        case .ask: "Ask first"
        case .acceptEdits: "Accept edits"
        case .plan: "Plan mode"
        case .bypass: "Bypass"
        }
    }

    var systemImage: String {
        switch self {
        case .ask: "hand.raised"
        case .acceptEdits: "checkmark.shield"
        case .plan: "list.bullet.clipboard"
        case .bypass: "exclamationmark.shield"
        }
    }

    /// next is the mode Shift-Tab cycles to.
    var next: ChromePermissionMode {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// ChromeStatus is everything the status bar shows.
struct ChromeStatus: Equatable {
    var branch: String
    /// changedFiles is the number of uncommitted files; nonzero is dirty.
    var changedFiles = 0
    var model: String
    var mode: ChromePermissionMode = .ask
    var contextUsed: Int
    var contextLimit: Int
    var tokens: Int
    var cost: Double
    var backgroundTasks = 0

    var contextFraction: Double { min(1, Double(contextUsed) / Double(max(1, contextLimit))) }
    var contextPercent: Int { Int((contextFraction * 100).rounded()) }
}

/// chromeTokens abbreviates a token count: 980, 12.4k, 1.2M.
func chromeTokens(_ v: Int) -> String {
    func trim(_ s: String) -> String { s.hasSuffix(".0") ? String(s.dropLast(2)) : s }
    if v < 1000 { return String(v) }
    if v < 1_000_000 { return trim(String(format: "%.1f", Double(v) / 1000)) + "k" }
    return trim(String(format: "%.1f", Double(v) / 1_000_000)) + "M"
}

/// ChromeStatusBar is the 28pt bar along the bottom of the window: branch
/// and dirty state, model, permission mode, then background tasks, the
/// context ring, tokens and cost. Numbers roll as they change.
///
///	ChromeStatusBar(status: status, onPermissionMode: { mode = mode.next })
struct ChromeStatusBar: View {
    var status: ChromeStatus
    var onPermissionMode: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(status: ChromeStatus, onPermissionMode: @escaping () -> Void = {}) {
        self.status = status
        self.onPermissionMode = onPermissionMode
    }

    var body: some View {
        HStack(spacing: 2) {
            ChromeStatusItem { ChromeBranchLabel(branch: status.branch, changed: status.changedFiles) }
            divider
            ChromeStatusItem {
                Image(systemName: "sparkle").font(.system(size: 10, weight: .medium))
                Text(status.model)
            }
            .fixedSize()
            divider
            ChromeStatusItem(action: onPermissionMode) { ChromeModeLabel(mode: status.mode) }.fixedSize()
            Spacer(minLength: 8)
            if status.backgroundTasks > 0 {
                ChromeStatusItem { ChromeTasksLabel(count: status.backgroundTasks) }
                    .fixedSize()
                    .transition(Motion.insertion(edge: .trailing, reduceMotion: reduceMotion))
                divider.transition(.opacity)
            }
            ChromeStatusItem { ChromeContextLabel(status: status) }.fixedSize()
            divider
            ChromeStatusItem {
                Text(String(format: "$%.2f", status.cost)).numericRoll(status.cost)
            }
            .fixedSize()
        }
        .font(.ui(.xs))
        .foregroundStyle(theme.mutedForeground)
        .padding(.horizontal, 6)
        .frame(height: 28)
        .frame(maxWidth: .infinity)
        .background(theme.chromeSidebar)
        .overlay(alignment: .top) { Separator() }
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: status.backgroundTasks > 0)
    }

    private var divider: some View {
        Separator(vertical: true).frame(height: 12).padding(.horizontal, 2)
    }
}

/// ChromeStatusItem is a status bar cell that fades a hover background in
/// and, given an action, presses like a button.
struct ChromeStatusItem<Content: View>: View {
    var action: (() -> Void)?
    let content: Content

    init(action: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.action = action
        self.content = content()
    }

    var body: some View {
        let cell = HStack(spacing: 5) { content }
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 22)
            .hoverHighlight(radius: Theme.radiusSM)
        if let action {
            Button(action: action) { cell }.buttonStyle(.pressable)
        } else {
            cell
        }
    }
}

/// ChromeBranchLabel is the branch name, with a warning dot and changed
/// file count while the worktree is dirty.
struct ChromeBranchLabel: View {
    var branch: String
    var changed: Int
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 10, weight: .semibold))
            Text(branch).font(.code(.xs)).foregroundStyle(theme.foreground.opacity(0.85))
            if changed > 0 {
                HStack(spacing: 3) {
                    Circle().fill(theme.warning).frame(width: 6, height: 6)
                    Text("\(changed)").numericRoll(changed)
                }
                .transition(Motion.swap(reduceMotion: reduceMotion))
                .help("\(changed) uncommitted files")
            }
        }
        .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: changed > 0)
    }
}

/// ChromeModeLabel is the permission mode; its symbol swaps and its
/// color tweens as the mode changes.
struct ChromeModeLabel: View {
    var mode: ChromePermissionMode
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: mode.systemImage)
                .font(.system(size: 10.5, weight: .medium))
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            Text(mode.title).contentTransition(.interpolate)
        }
        .foregroundStyle(tint)
        .animation(Motion.resolve(Motion.tween, reduceMotion: reduceMotion), value: mode)
    }

    private var tint: Color {
        switch mode {
        case .ask: theme.mutedForeground
        case .acceptEdits: theme.success
        case .plan: theme.chromeUnread
        case .bypass: theme.destructive
        }
    }
}

/// ChromeTasksLabel is the spinning background-task count.
struct ChromeTasksLabel: View {
    var count: Int

    var body: some View {
        Spinner(size: 11)
        Text("\(count) \(count == 1 ? "task" : "tasks")").numericRoll(count)
    }
}

/// ChromeContextLabel is the context ring, percent used and token count.
struct ChromeContextLabel: View {
    var status: ChromeStatus

    var body: some View {
        ChromeContextRing(fraction: status.contextFraction)
        Text("\(status.contextPercent)%").numericRoll(status.contextPercent)
        Text("·").opacity(0.5)
        Text("\(chromeTokens(status.tokens)) tokens").numericRoll(status.tokens)
    }
}

/// ChromeContextRing is a 12pt ring filled to fraction; it turns amber
/// past 75% and red past 90%.
struct ChromeContextRing: View {
    var fraction: Double
    var size: CGFloat = 12
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(theme.muted, lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(0.02, fraction))
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: fraction)
        .animation(Motion.tween, value: tint)
        .accessibilityLabel("Context used")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }

    private var tint: Color {
        if fraction > 0.9 { return theme.destructive }
        if fraction > 0.75 { return theme.warning }
        return theme.foreground.opacity(0.7)
    }
}

// MARK: - Toasts

/// ChromeToastKind is the background event a toast reports.
enum ChromeToastKind: Hashable {
    case finished, failed, approval

    var systemImage: String {
        switch self {
        case .finished: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .approval: "hand.raised.fill"
        }
    }

    /// lifetime is how long the toast stays, in seconds; approvals stay
    /// until answered.
    var lifetime: Double? {
        switch self {
        case .finished: 4
        case .failed: 6
        case .approval: nil
        }
    }
}

/// ChromeToast is one notification.
struct ChromeToast: Identifiable, Equatable {
    var id: String
    var kind: ChromeToastKind
    var title: String
    var detail: String
    var actionTitle: String?
    /// lifetime overrides the kind's lifetime; nil keeps the kind's.
    var lifetime: Double?

    var duration: Double? { lifetime ?? kind.lifetime }
}

/// ChromeToastStack stacks toasts, newest in front, with older ones
/// peeking behind; on hover (or with expanded) it fans them into a list.
/// Toasts rise in, drain a timer bar and dismiss themselves.
///
///	ChromeToastStack(toasts: $toasts) { toast in review(toast) }
struct ChromeToastStack: View {
    static let width: CGFloat = 340
    static let toastHeight: CGFloat = 60
    static let gap: CGFloat = 8
    static let peek: CGFloat = 9
    static let visible = 3

    @Binding var toasts: [ChromeToast]
    var expanded: Bool?
    var onAction: (ChromeToast) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(toasts: Binding<[ChromeToast]>, expanded: Bool? = nil,
         onAction: @escaping (ChromeToast) -> Void = { _ in }) {
        _toasts = toasts
        self.expanded = expanded
        self.onAction = onAction
    }

    private var isOpen: Bool { expanded ?? hovering }

    var body: some View {
        ZStack(alignment: .bottom) {
            ForEach(Array(toasts.enumerated()), id: \.element.id) { i, t in
                card(t, depth: toasts.count - 1 - i)
                    .zIndex(Double(i))
            }
        }
        .frame(width: Self.width, height: stackHeight, alignment: .bottom)
        .onHover { hovering = $0 }
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: toasts.map(\.id))
        .animation(Motion.resolve(Motion.smooth, reduceMotion: reduceMotion), value: isOpen)
    }

    private func card(_ t: ChromeToast, depth: Int) -> some View {
        let d = CGFloat(depth)
        let behind = !isOpen && depth > 0
        return ChromeToastView(toast: t, dimmed: behind, onAction: { onAction(t) },
                               onDismiss: { dismiss(t.id) })
            .scaleEffect(isOpen ? 1 : 1 - 0.05 * d, anchor: .bottom)
            .offset(y: isOpen ? -d * (Self.toastHeight + Self.gap) : -d * Self.peek)
            .opacity(depth < Self.visible || isOpen ? 1 : 0)
            .toastTransition(edge: .bottom)
    }

    private var stackHeight: CGFloat {
        let n = CGFloat(max(1, toasts.count))
        if isOpen { return n * Self.toastHeight + (n - 1) * Self.gap }
        return Self.toastHeight + CGFloat(min(toasts.count, Self.visible) - 1).clamped * Self.peek
    }

    private func dismiss(_ id: String) {
        withMotion(Motion.smooth) { toasts.removeAll { $0.id == id } }
    }
}

private extension CGFloat {
    var clamped: CGFloat { Swift.max(0, self) }
}

/// ChromeToastView is one toast card: icon, title and detail, an
/// optional action, a close button and a draining timer bar.
struct ChromeToastView: View {
    var toast: ChromeToast
    var dimmed = false
    var onAction: () -> Void
    var onDismiss: () -> Void
    @State private var drained = false
    @State private var bounces = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title).font(.ui(.sm, .medium)).foregroundStyle(theme.foreground)
                Text(.inlineMarkdown(toast.detail, size: .xs))
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            actions
        }
        .opacity(dimmed ? 0 : 1)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(width: ChromeToastStack.width, height: ChromeToastStack.toastHeight)
        .background(shape.fill(theme.popover))
        .overlay(alignment: .bottom) { timer }
        .clipShape(shape)
        .hairline(radius: 10, color: theme.foreground.opacity(0.1))
        .shadow(color: .black.opacity(theme.isDark ? 0.35 : 0.08), radius: 12, y: 4)
        .animation(Motion.tween, value: dimmed)
        .task(id: toast.id) { await run() }
    }

    private var icon: some View {
        Image(systemName: toast.kind.systemImage)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tint)
            .symbolEffect(.bounce, options: .speed(1.2), value: bounces)
            .frame(width: 18)
    }

    @ViewBuilder private var actions: some View {
        if let title = toast.actionTitle {
            Button(title, action: onAction)
                .buttonStyle(.shadcn(toast.kind == .approval ? .default : .outline, size: .xs))
        }
        Button(action: onDismiss) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
        }
        .buttonStyle(.shadcn(.ghost, size: .iconXs))
        .foregroundStyle(theme.mutedForeground)
        .help("Dismiss")
    }

    @ViewBuilder private var timer: some View {
        if toast.duration != nil {
            Rectangle()
                .fill(tint.opacity(0.55))
                .frame(height: 2)
                .scaleEffect(x: drained ? 0 : 1, anchor: .leading)
        }
    }

    private var tint: Color {
        switch toast.kind {
        case .finished: theme.success
        case .failed: theme.destructive
        case .approval: theme.warning
        }
    }

    // run bounces a finished toast's check once it has landed, drains the
    // timer bar, and dismisses the toast when its lifetime is up.
    private func run() async {
        if let d = toast.duration {
            withAnimation(.linear(duration: d)) { drained = true }
        }
        try? await Task.sleep(for: .seconds(0.25))
        if toast.kind == .finished && !reduceMotion { bounces += 1 }
        guard let d = toast.duration else { return }
        try? await Task.sleep(for: .seconds(d - 0.25))
        if !Task.isCancelled { onDismiss() }
    }
}

// MARK: - Demo data

private let chromeDemoRepos: [ChromeRepo] = [
    ChromeRepo(name: "agentui", worktrees: [
        ChromeWorktree(branch: "main", path: "~/src/agentui", sessions: [
            ChromeSession(id: "a1", title: "Port AI Elements to SwiftUI", age: "2h"),
            ChromeSession(id: "a2", title: "Fix gallery socket reconnect", state: .running,
                          activity: "Running go test ./..."),
        ]),
        ChromeWorktree(branch: "feat/app-chrome", path: "wt-app-chrome", sessions: [
            ChromeSession(id: "a3", title: "Session sidebar and status bar", state: .running,
                          activity: "Editing AppChrome.swift"),
            ChromeSession(id: "a4", title: "Toast stack timing", state: .needsApproval, unread: true),
        ]),
    ]),
    ChromeRepo(name: "tokenizer", worktrees: [
        ChromeWorktree(branch: "main", path: "~/src/tokenizer", sessions: [
            ChromeSession(id: "t1", title: "Benchmark BPE merge loop", unread: true, age: "5m"),
            ChromeSession(id: "t2", title: "Flaky TestStreamDecode", state: .failed, age: "12m"),
        ]),
        ChromeWorktree(branch: "fix/kv-cache", path: "wt-kv-cache", sessions: [
            ChromeSession(id: "t3", title: "KV cache eviction policy", age: "1d"),
        ]),
    ]),
]

/// chromeDemoReposAt is the demo state after step ticks: the selection walks
/// down, an approval is answered and a failed session reruns.
private func chromeDemoReposAt(step: Int) -> [ChromeRepo] {
    var repos = chromeDemoRepos
    if step >= 2 {
        repos[0].worktrees[1].sessions[1].state = .running
        repos[0].worktrees[1].sessions[1].unread = false
        repos[0].worktrees[1].sessions[1].activity = "Applying edit to Toast.swift"
    }
    if step >= 3 {
        repos[1].worktrees[0].sessions[1].state = .running
        repos[1].worktrees[0].sessions[1].activity = "Rerunning failed tests"
        repos[0].worktrees[0].sessions[1].state = .idle
        repos[0].worktrees[0].sessions[1].unread = true
        repos[0].worktrees[0].sessions[1].age = "now"
    }
    return repos
}

private let chromeDemoSelection = ["a3", "a4", "a4", "t1", "a3"]

/// ChromeDemoClock advances a step every period seconds from appearance,
/// so frame captures land on known states, and stops at last.
private struct ChromeDemoClock<Content: View>: View {
    var period = 0.25
    var last = 4
    @ViewBuilder var content: (Int) -> Content
    @State private var start = Date.now

    var body: some View {
        TimelineView(.periodic(from: start, by: period)) { tl in
            content(min(last, max(0, Int(tl.date.timeIntervalSince(start) / period))))
        }
    }
}

/// ChromeDemoPane is a stand-in for the conversation beside the sidebar.
private struct ChromeDemoPane: View {
    var title: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.ui(.base, .semibold))
                .contentTransition(.opacity)
                .animation(Motion.tween, value: title)
            ForEach([0.92, 0.78, 0.85, 0.4], id: \.self) { w in
                Capsule()
                    .fill(theme.muted.opacity(theme.isDark ? 0.7 : 1))
                    .frame(height: 8)
                    .scaleEffect(x: w, anchor: .leading)
            }
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private func chromeTitle(_ id: String?, in repos: [ChromeRepo]) -> String {
    repos.flatMap(\.worktrees).flatMap(\.sessions).first { $0.id == id }?.title ?? ""
}

private struct ChromeSidebarDemo: View {
    var collapseAt: Int?
    var queries: [String]?

    var body: some View {
        ChromeDemoClock(last: 4) { step in
            ChromeSidebarDemoFrame(step: step, collapseAt: collapseAt, queries: queries)
        }
    }
}

private struct ChromeSidebarDemoFrame: View {
    var step: Int
    var collapseAt: Int?
    var queries: [String]?

    var body: some View {
        let repos = chromeDemoReposAt(step: queries == nil ? step : 0)
        let selected: String? = queries == nil ? chromeDemoSelection[step] : "t2"
        let query = queries.map { $0[min(step, $0.count - 1)] } ?? ""
        HStack(spacing: 0) {
            ChromeSidebar(repos: repos, selection: .constant(selected), query: .constant(query),
                          collapsed: collapseAt.map { step >= $0 } ?? false)
            ChromeDemoPane(title: chromeTitle(selected, in: repos))
        }
    }
}

private let chromeDemoStatus = ChromeStatus(
    branch: "feat/app-chrome", changedFiles: 0, model: "Opus 5.5", mode: .ask,
    contextUsed: 41_200, contextLimit: 200_000, tokens: 41_200, cost: 0.38, backgroundTasks: 0)

private func chromeDemoStatusAt(step: Int) -> ChromeStatus {
    var s = chromeDemoStatus
    let modes = ChromePermissionMode.allCases
    s.mode = modes[min(step, modes.count - 1)]
    s.changedFiles = [0, 1, 3, 4, 4][step]
    s.backgroundTasks = [0, 1, 2, 2, 1][step]
    s.contextUsed += step * 9_850
    s.tokens = s.contextUsed + step * 1_200
    s.cost += Double(step) * 0.07
    return s
}

private struct ChromeStatusDemo: View {
    var body: some View {
        ChromeDemoClock(last: 4) { step in
            VStack(alignment: .leading, spacing: 18) {
                ChromeDemoWindow(label: "Working") { ChromeStatusBar(status: chromeDemoStatusAt(step: step)) }
                ChromeDemoWindow(label: "Near the context limit") {
                    ChromeStatusBar(status: ChromeStatus(
                        branch: "main", changedFiles: 12, model: "Sonnet 4.5", mode: .acceptEdits,
                        contextUsed: 186_400, contextLimit: 200_000, tokens: 1_240_000, cost: 6.84,
                        backgroundTasks: 3))
                }
            }
        }
    }
}

/// ChromeDemoWindow frames a status bar as the bottom edge of a window.
private struct ChromeDemoWindow<Content: View>: View {
    var label: String
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label.uppercased())
                .font(.ui(.xs, .medium))
                .tracking(0.4)
                .foregroundStyle(theme.mutedForeground.opacity(0.8))
            VStack(spacing: 0) {
                theme.background.frame(height: 28)
                content
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
            .hairline(radius: Theme.radius)
        }
    }
}

private let chromeDemoToasts: [ChromeToast] = [
    ChromeToast(id: "n1", kind: .finished, title: "Task finished",
                detail: "Refactor `ToolPart` · 14 files changed", actionTitle: "View"),
    ChromeToast(id: "n2", kind: .failed, title: "Tests failed",
                detail: "2 of 186 failed in `./internal/pool`", actionTitle: "Open"),
    ChromeToast(id: "n3", kind: .approval, title: "Approval needed",
                detail: "Run `git push origin feat/app-chrome`?", actionTitle: "Review"),
]

/// ChromeToastDemo posts the demo toasts 0.35s apart, then lets the
/// finished one time out early so the stack visibly settles.
private struct ChromeToastDemo: View {
    var expanded: Bool?
    @State private var toasts: [ChromeToast] = []

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            ChromeToastStack(toasts: $toasts, expanded: expanded)
        }
        .task {
            for var t in chromeDemoToasts {
                try? await Task.sleep(for: .seconds(0.35))
                if t.kind == .finished { t.lifetime = 2.4 }
                withMotion(Motion.gentle) { toasts.append(t) }
            }
        }
    }
}

// MARK: - Previews

#Preview("Session Sidebar") {
    ChromeSidebarDemo()
        .previewSurface(height: 520, padding: 0)
}

#Preview("Session Sidebar · Collapsed") {
    ChromeSidebarDemo(collapseAt: 1)
        .previewSurface(height: 520, padding: 0)
}

#Preview("Session Sidebar · Search") {
    ChromeSidebarDemo(queries: ["", "t", "te", "tes", "test"])
        .previewSurface(height: 420, padding: 0)
}

#Preview("Status Bar") {
    ChromeStatusDemo()
        .previewSurface(height: 240, padding: 12)
}

#Preview("Notification Toasts") {
    ChromeToastDemo()
        .previewSurface(height: 320)
}

#Preview("Notification Toasts · Expanded") {
    ChromeToastDemo(expanded: true)
        .previewSurface(height: 320)
}
