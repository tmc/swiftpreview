// Permissions is the permission layer of a coding agent: the mode
// switcher (ask before edits, auto-accept edits, plan, bypass), the
// approval prompt for a shell command or a file edit, and the
// allow / ask / deny rules table.
//
// Built from Primitives.swift: Card, Badge, Kbd, CodeBlock, buttons and
// the Motion vocabulary. Render with:
//
//	swiftpreview render -dep Primitives.swift -name Permissions Permissions.swift
//
// Each view comes in two forms: a stateless one that draws given state
// (PermissionPromptCard, PermissionRulesTable) and a stateful wrapper
// that owns it (PermissionPrompt, PermissionRulesEditor).

import SwiftUI

// MARK: - Mode

/// PermissionMode is how much the agent may do without asking.
enum PermissionMode: String, CaseIterable, Identifiable, Hashable {
    case ask, autoAccept, plan, bypass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ask: "Ask before edits"
        case .autoAccept: "Auto-accept edits"
        case .plan: "Plan mode"
        case .bypass: "Bypass"
        }
    }

    /// statusLine is the composer footer text for the mode.
    var statusLine: String {
        switch self {
        case .ask: "ask before edits"
        case .autoAccept: "accept edits on"
        case .plan: "plan mode on"
        case .bypass: "bypass permissions on"
        }
    }

    var systemImage: String {
        switch self {
        case .ask: "hand.raised"
        case .autoAccept: "checkmark.circle"
        case .plan: "list.bullet.clipboard"
        case .bypass: "exclamationmark.shield"
        }
    }

    var summary: String {
        switch self {
        case .ask: "Claude asks before every edit and before running commands that aren't allowed by a rule."
        case .autoAccept: "File edits apply without asking. Commands still need approval unless a rule allows them."
        case .plan: "Claude reads and researches only, then proposes a plan. Nothing is edited or run."
        case .bypass: "Every edit and command runs without asking. Use only inside a sandbox or container."
        }
    }

    /// next is the mode shift-tab cycles to.
    var next: PermissionMode {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    /// access is what each capability does in this mode, in
    /// PermissionCapability.allCases order.
    var access: [PermissionAccess] {
        switch self {
        case .ask: [.allow, .ask, .ask]
        case .autoAccept: [.allow, .allow, .ask]
        case .plan: [.allow, .block, .block]
        case .bypass: [.allow, .allow, .allow]
        }
    }

    func tint(_ theme: Theme) -> Color {
        switch self {
        case .ask: theme.isDark ? Color(hex: 0xA1A1AA) : Color(hex: 0x52525B)
        case .autoAccept: theme.isDark ? Color(hex: 0xA78BFA) : Color(hex: 0x7C3AED)
        case .plan: theme.isDark ? Color(hex: 0x2DD4BF) : Color(hex: 0x0D9488)
        case .bypass: theme.destructive
        }
    }
}

/// PermissionCapability is a kind of action a mode governs.
enum PermissionCapability: String, CaseIterable {
    case read = "Read files", edit = "Edit files", run = "Run commands"

    var systemImage: String {
        switch self {
        case .read: "doc.text.magnifyingglass"
        case .edit: "pencil.line"
        case .run: "terminal"
        }
    }
}

/// PermissionAccess is how a capability is treated: done freely, asked
/// first, or not done at all.
enum PermissionAccess: Hashable {
    case allow, ask, block

    var title: String {
        switch self {
        case .allow: "Allowed"
        case .ask: "Asks first"
        case .block: "Off"
        }
    }

    var systemImage: String {
        switch self {
        case .allow: "checkmark.circle.fill"
        case .ask: "questionmark.circle.fill"
        case .block: "minus.circle.fill"
        }
    }

    func color(_ theme: Theme) -> Color {
        switch self {
        case .allow: theme.success
        case .ask: theme.warning
        case .block: theme.mutedForeground
        }
    }
}

/// permissionCrossfade swaps one view for another in place: the old one
/// fades out quickly, then the new one lifts 4pt and fades in, so the
/// two never read as overlapping text. Under Reduce Motion it fades.
func permissionCrossfade(reduceMotion: Bool) -> AnyTransition {
    let out = AnyTransition.opacity.animation(.easeOut(duration: Motion.quick))
    if reduceMotion { return .asymmetric(insertion: .opacity.animation(Motion.reduced.delay(0.08)), removal: out) }
    return .asymmetric(insertion: .opacity.combined(with: .offset(y: 4)).animation(Motion.gentle.delay(0.08)),
                       removal: out)
}

/// PermissionPill is a selection background that slides between items
/// sharing a namespace and tweens its color. Under Reduce Motion it
/// fades in place instead.
struct PermissionPill: ViewModifier {
    var isSelected: Bool
    var fill: Color
    var stroke: Color
    var namespace: Namespace.ID
    var id: String
    var radius: CGFloat = Theme.radiusMD
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if isSelected {
                if reduceMotion {
                    shape.transition(.opacity)
                } else {
                    shape.matchedGeometryEffect(id: id, in: namespace)
                }
            }
        }
    }

    private var shape: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(stroke, lineWidth: 1))
    }
}

extension View {
    /// permissionPill draws the sliding, tinted selection background.
    func permissionPill(_ isSelected: Bool, fill: Color, stroke: Color, in namespace: Namespace.ID,
                        id: String = "pill", radius: CGFloat = Theme.radiusMD) -> some View {
        modifier(PermissionPill(isSelected: isSelected, fill: fill, stroke: stroke,
                                namespace: namespace, id: id, radius: radius))
    }
}

/// PermissionModeSegments is the four-way mode control. The tinted pill
/// slides to the selected mode and takes on its color.
struct PermissionModeSegments: View {
    @Binding var selection: PermissionMode
    @Namespace private var namespace
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PermissionMode.allCases) { segment($0) }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted.opacity(theme.isDark ? 0.6 : 1)))
        .animation(Motion.snappy, value: selection)
    }

    private func segment(_ mode: PermissionMode) -> some View {
        let on = mode == selection
        let tint = mode.tint(theme)
        return Button { withMotion(Motion.snappy) { selection = mode } } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.systemImage).font(.system(size: 11, weight: .semibold))
                Text(mode.title).font(.ui(.sm, .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? tint : theme.mutedForeground)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .permissionPill(on, fill: on ? pillFill(tint) : .clear,
                            stroke: tint.opacity(theme.isDark ? 0.35 : 0.3), in: namespace)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .animation(Motion.tween, value: on)
    }

    private func pillFill(_ tint: Color) -> Color {
        theme.isDark ? tint.opacity(0.16) : theme.background.mix(with: tint, by: 0.08)
    }
}

/// PermissionModeDetail is the selected mode's description and what it
/// allows. The description crossfades with a short lift; each access
/// cell swaps its symbol and tweens its color.
struct PermissionModeDetail: View {
    var mode: PermissionMode
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                summary
                    .id(mode)
                    .transition(permissionCrossfade(reduceMotion: reduceMotion))
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
            HStack(spacing: 8) {
                ForEach(Array(PermissionCapability.allCases.enumerated()), id: \.offset) { i, cap in
                    PermissionAccessCell(capability: cap, access: mode.access[i])
                }
            }
            HeightCollapse(isOpen: mode == .bypass) { PermissionBypassWarning().padding(.top, 2) }
        }
        .animation(Motion.gentle, value: mode)
    }

    private var summary: some View {
        Text(mode.summary)
            .font(.ui(.sm))
            .foregroundStyle(theme.mutedForeground)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// PermissionAccessCell is one capability and how the mode treats it.
struct PermissionAccessCell: View {
    var capability: PermissionCapability
    var access: PermissionAccess
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: capability.systemImage)
                .font(.system(size: 12))
                .foregroundStyle(theme.mutedForeground)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(capability.rawValue).font(.ui(.xs, .medium))
                Text(access.title)
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
                    .contentTransition(.interpolate)
            }
            Spacer(minLength: 4)
            Image(systemName: access.systemImage)
                .font(.system(size: 13))
                .foregroundStyle(access.color(theme))
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(cellFill))
        .hairline(radius: Theme.radius, color: theme.border)
        .animation(Motion.tween, value: access)
    }

    private var cellFill: Color {
        access == .block ? .clear : access.color(theme).opacity(theme.isDark ? 0.06 : 0.05)
    }
}

/// PermissionBypassWarning is the banner shown while bypass is selected.
struct PermissionBypassWarning: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12))
            Text(AttributedString.inlineMarkdown("Bypass skips every prompt, including `rm` and `git push`. Rules marked deny still apply."))
                .font(.ui(.xs))
        }
        .foregroundStyle(theme.destructive)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(theme.destructive.opacity(theme.isDark ? 0.12 : 0.07)))
        .hairline(radius: Theme.radius, color: theme.destructive.opacity(0.3))
    }
}

/// PermissionModeBadge is the composer footer indicator for a mode:
/// "⏵⏵ accept edits on (shift+tab to cycle)". Its color tweens and its
/// text crossfades when the mode changes.
struct PermissionModeBadge: View {
    var mode: PermissionMode
    var showsHint = true
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: mode == .ask ? "pause.fill" : "forward.fill")
                .font(.system(size: 9, weight: .bold))
                .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            Text(mode.statusLine)
                .font(.code(.xs, .medium))
                .contentTransition(.interpolate)
            if showsHint {
                Text("(shift+tab to cycle)").font(.code(.xs)).foregroundStyle(theme.mutedForeground)
            }
        }
        .foregroundStyle(mode.tint(theme))
        .fixedSize()
        .animation(Motion.tween, value: mode)
    }
}

/// PermissionModeSwitcher is the mode card: the segmented control, the
/// selected mode's description and access, and the footer indicator.
///
///	PermissionModeSwitcher(selection: $mode)
struct PermissionModeSwitcher: View {
    @Binding var selection: PermissionMode
    @Environment(\.theme) private var theme

    init(selection: Binding<PermissionMode>) {
        _selection = selection
    }

    var body: some View {
        Card(padding: 16, spacing: 14) {
            header
            PermissionModeSegments(selection: $selection)
            PermissionModeDetail(mode: selection)
            Separator()
            HStack {
                PermissionModeBadge(mode: selection)
                Spacer()
                Text("Applies to this session").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            }
        }
        .background(cycleShortcut)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Permission mode").font(.ui(.base, .semibold))
            Spacer()
            KbdGroup { Kbd("⇧"); Kbd("⇥") }
            Text("to cycle").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
        }
    }

    private var cycleShortcut: some View {
        Button("") { withMotion(Motion.snappy) { selection = selection.next } }
            .keyboardShortcut(.tab, modifiers: .shift)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Approval prompt

/// PermissionRequest is one action waiting for approval: a shell command
/// or a file edit.
struct PermissionRequest {
    enum Kind { case command, edit }

    var kind: Kind
    /// tool is the tool name shown in the badge: Bash, Edit, Write.
    var tool: String
    /// subject is the command line, or the file path for an edit.
    var subject: String
    /// reason is the agent's one-line explanation.
    var reason: String?
    /// directory is where a command runs.
    var directory: String?
    /// rule is the pattern "always allow" adds, like "go test *".
    var rule: String?
    /// diff is a unified diff, for an edit.
    var diff: String?

    static func command(_ line: String, rule: String? = nil, directory: String? = nil,
                        reason: String? = nil) -> PermissionRequest {
        PermissionRequest(kind: .command, tool: "Bash", subject: line, reason: reason,
                          directory: directory, rule: rule)
    }

    static func edit(_ path: String, diff: String, reason: String? = nil) -> PermissionRequest {
        PermissionRequest(kind: .edit, tool: "Edit", subject: path, reason: reason, diff: diff)
    }

    /// stats counts added and removed lines in diff.
    var stats: (added: Int, removed: Int) {
        var a = 0, r = 0
        for line in (diff ?? "").split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("+++") || line.hasPrefix("---") { continue }
            if line.hasPrefix("+") { a += 1 } else if line.hasPrefix("-") { r += 1 }
        }
        return (a, r)
    }
}

/// PermissionChoice is the highlighted answer in a prompt.
enum PermissionChoice: Int, CaseIterable, Hashable {
    case once, always, deny
}

/// PermissionOutcome is how a prompt was answered.
enum PermissionOutcome: Equatable {
    case allowedOnce
    case allowedAlways(rule: String)
    case denied(feedback: String)

    var isAllowed: Bool {
        if case .denied = self { return false }
        return true
    }
}

/// PermissionPromptCard draws an approval prompt in a given state. The
/// highlight slides between options, choosing deny opens a feedback
/// field, and answering collapses the options into a one-line result
/// while the border and icon tween to green or red.
///
///	PermissionPromptCard(request: .command("go test ./...", rule: "go test *"),
///	                     choice: .always, feedback: .constant(""))
struct PermissionPromptCard: View {
    var request: PermissionRequest
    var choice: PermissionChoice
    @Binding var feedback: String
    var outcome: PermissionOutcome?
    var onChoose: (PermissionChoice) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    @Namespace private var namespace
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PermissionPromptHeader(request: request, outcome: outcome)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)
            PermissionPromptSubject(request: request)
                .padding(.horizontal, 14)
            HeightCollapse(isOpen: outcome == nil) { pending }
            HeightCollapse(isOpen: outcome != nil) { resolved }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .hairline(radius: Theme.radiusXL, color: borderColor)
        .animation(Motion.smooth, value: outcome)
        .animation(Motion.snappy, value: choice)
    }

    private var pending: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reason = request.reason {
                Text(AttributedString.inlineMarkdown(reason))
                    .font(.ui(.sm))
                    .foregroundStyle(theme.mutedForeground)
                    .padding(.top, 10)
            }
            Text(request.kind == .command ? "Allow this command?" : "Apply this edit?")
                .font(.ui(.sm, .medium))
                .padding(.top, 12)
                .padding(.bottom, 6)
            options
            footer.padding(.top, 10)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var options: some View {
        VStack(spacing: 2) {
            ForEach(PermissionChoice.allCases, id: \.self) { c in
                PermissionOptionRow(index: c.rawValue + 1, title: title(c), detail: detail(c),
                                    isSelected: c == choice, isDeny: c == .deny, namespace: namespace,
                                    action: { onChoose(c) })
                    .staggeredAppear(index: c.rawValue)
            }
            HeightCollapse(isOpen: choice == .deny) {
                PermissionFeedbackField(text: $feedback, onSubmit: onSubmit).padding(.top, 6).padding(.bottom, 3)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            KbdGroup { Kbd("↵") }
            Text("confirm").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            KbdGroup { Kbd("esc") }
            Text("deny").font(.ui(.xs)).foregroundStyle(theme.mutedForeground)
            Spacer()
            Button(action: onSubmit) {
                Text(confirmTitle).contentTransition(.interpolate)
            }
            .buttonStyle(.shadcn(choice == .deny ? .destructive : .default, size: .sm))
            .animation(Motion.tween, value: choice)
        }
    }

    private var resolved: some View {
        PermissionResolution(request: request, outcome: outcome ?? .allowedOnce)
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)
    }

    private var confirmTitle: String {
        switch choice {
        case .once: request.kind == .command ? "Allow once" : "Apply"
        case .always: request.kind == .command ? "Always allow" : "Apply all"
        case .deny: "Deny"
        }
    }

    private func title(_ c: PermissionChoice) -> String {
        switch (c, request.kind) {
        case (.once, .command): "Allow once"
        case (.once, .edit): "Yes, apply this edit"
        case (.always, .command): "Always allow `\(request.rule ?? request.subject)` in this repo"
        case (.always, .edit): "Yes, and auto-accept edits this session"
        case (.deny, _): "No, and tell Claude what to do differently"
        }
    }

    private func detail(_ c: PermissionChoice) -> String? {
        switch (c, request.kind) {
        case (.always, .command): "Adds `\(request.tool)(\(request.rule ?? request.subject))` to .claude/settings.json"
        case (.always, .edit): "Switches the mode to auto-accept edits"
        default: nil
        }
    }

    private var borderColor: Color {
        switch outcome {
        case nil: theme.foreground.opacity(0.1)
        case .some(let o): (o.isAllowed ? theme.success : theme.destructive).opacity(0.45)
        }
    }
}

/// PermissionPromptHeader is the tool icon, title and tool badge. The
/// icon swaps to a check or cross when answered, bouncing once on allow.
struct PermissionPromptHeader: View {
    var request: PermissionRequest
    var outcome: PermissionOutcome?
    @State private var allows = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.ui(.sm, .semibold)).contentTransition(.interpolate)
                if let dir = request.directory {
                    Text(dir).font(.code(.xs)).foregroundStyle(theme.mutedForeground)
                }
            }
            Spacer(minLength: 8)
            if request.kind == .edit { PermissionDiffStat(request: request) }
            Badge(request.tool, systemImage: request.kind == .command ? "terminal" : "pencil", variant: .outline)
        }
        .animation(Motion.tween, value: outcome)
        .onChange(of: outcome) { _, o in
            if o?.isAllowed == true && !reduceMotion { allows += 1 }
        }
    }

    private var icon: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.bounce, options: .speed(1.2), value: allows)
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(tint.opacity(theme.isDark ? 0.15 : 0.1)))
    }

    private var title: String {
        switch outcome {
        case nil: request.kind == .command ? "Claude wants to run a command" : "Claude wants to edit a file"
        case .allowedOnce: request.kind == .command ? "Command allowed" : "Edit applied"
        case .allowedAlways: request.kind == .command ? "Command allowed · rule added" : "Edit applied · auto-accept on"
        case .denied: request.kind == .command ? "Command denied" : "Edit rejected"
        }
    }

    private var symbol: String {
        switch outcome {
        case nil: request.kind == .command ? "terminal" : "pencil.line"
        case .some(let o): o.isAllowed ? "checkmark" : "xmark"
        }
    }

    private var tint: Color {
        switch outcome {
        case nil: theme.warning
        case .some(let o): o.isAllowed ? theme.success : theme.destructive
        }
    }
}

/// PermissionDiffStat is the "+12 −3" summary of an edit; the counts roll.
struct PermissionDiffStat: View {
    var request: PermissionRequest
    @Environment(\.theme) private var theme

    var body: some View {
        let s = request.stats
        HStack(spacing: 6) {
            Text("+\(s.added)").foregroundStyle(theme.success).numericRoll(s.added)
            Text("−\(s.removed)").foregroundStyle(theme.destructive).numericRoll(s.removed)
        }
        .font(.code(.xs, .medium))
    }
}

/// PermissionPromptSubject is the command line or the diff.
struct PermissionPromptSubject: View {
    var request: PermissionRequest

    var body: some View {
        switch request.kind {
        case .command:
            CodeBlock("$ " + request.subject, language: .shell, size: .sm)
        case .edit:
            CodeBlock(request.diff ?? "", language: .diff, title: request.subject,
                      systemImage: "doc.text", size: .sm)
        }
    }
}

/// PermissionOptionRow is one numbered answer. The highlight is shared
/// through namespace, so it slides between rows; on deny it turns red.
struct PermissionOptionRow: View {
    var index: Int
    var title: String
    var detail: String?
    var isSelected: Bool
    var isDeny: Bool
    var namespace: Namespace.ID
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(isSelected ? 1 : 0)
                    .offset(x: isSelected ? 0 : -4)
                Text("\(index)").font(.code(.xs, .medium)).foregroundStyle(theme.mutedForeground)
                label
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? tint : theme.foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusMD)
                .fill(theme.muted.opacity(hovering && !isSelected ? (theme.isDark ? 0.5 : 1) : 0)))
            .permissionPill(isSelected, fill: tint.opacity(theme.isDark ? 0.12 : 0.07),
                            stroke: tint.opacity(theme.isDark ? 0.3 : 0.22), in: namespace, id: "option")
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.tween, value: isSelected)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AttributedString.inlineMarkdown(title)).font(.ui(.sm, isSelected ? .medium : .regular))
            if let detail {
                Text(AttributedString.inlineMarkdown(detail, size: .xs))
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
            }
        }
    }

    private var tint: Color { isDeny ? theme.destructive : theme.foreground }
}

/// PermissionFeedbackField is the "what to do instead" text field.
struct PermissionFeedbackField: View {
    @Binding var text: String
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "text.bubble")
                .font(.system(size: 12))
                .foregroundStyle(theme.mutedForeground)
                .padding(.top, 1)
            TextField("Tell Claude what to do instead", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(.sm))
                .lineLimit(1...3)
                .focused($focused)
                .onSubmit(onSubmit)
                .overlay(alignment: .topLeading) { caret }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.isDark ? theme.input.opacity(0.3) : .clear))
        .hairline(radius: Theme.radius, color: theme.input)
        .focusRing(focused || !text.isEmpty)
        .padding(.horizontal, 3)
        .onAppear { focused = true }
    }

    // caret trails text that arrives while the field is unfocused, as
    // when a draft streams in; a focused field draws its own.
    @ViewBuilder private var caret: some View {
        if !focused && !text.isEmpty {
            HStack(spacing: 1) {
                Text(text).font(.ui(.sm)).lineLimit(1).hidden()
                PermissionCaret()
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }
}

/// PermissionCaret is a soft blinking caret, steady under Reduce Motion.
struct PermissionCaret: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            RoundedRectangle(cornerRadius: 1)
                .fill(theme.foreground)
                .frame(width: 2, height: 15)
                .opacity(reduceMotion ? 0.7 : 0.25 + 0.75 * (0.5 + 0.5 * cos(t * 2 * .pi / 1.1)))
        }
        .frame(width: 2, height: 15)
        .accessibilityHidden(true)
    }
}

/// PermissionResolution is the line an answered prompt collapses into.
struct PermissionResolution: View {
    var request: PermissionRequest
    var outcome: PermissionOutcome
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(AttributedString.inlineMarkdown(line))
                    .font(.ui(.sm))
                    .foregroundStyle(theme.mutedForeground)
                Spacer(minLength: 0)
                if case .allowedAlways(let rule) = outcome {
                    Badge(addedRule(rule), systemImage: "plus", variant: .secondary)
                        .transition(Motion.insertion(edge: .trailing, reduceMotion: reduceMotion))
                }
            }
            if case .denied(let feedback) = outcome, !feedback.isEmpty {
                quote(feedback)
            }
        }
    }

    private func quote(_ s: String) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1).fill(theme.destructive.opacity(0.6)).frame(width: 2)
            Text(s).font(.ui(.sm)).foregroundStyle(theme.foreground)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func addedRule(_ rule: String) -> String {
        request.kind == .command ? "\(request.tool)(\(rule))" : "auto-accept edits"
    }

    private var line: String {
        switch (outcome, request.kind) {
        case (.allowedOnce, .command): "Allowed once. Claude will ask again next time."
        case (.allowedOnce, .edit): "Applied to `\(request.subject)`."
        case (.allowedAlways, .command): "Matching commands run without asking in this repo."
        case (.allowedAlways, .edit): "Further edits apply without asking."
        case (.denied, _): "Sent back to Claude with your note:"
        }
    }
}

/// PermissionPrompt is an interactive approval prompt: click or press
/// 1–3 to choose, return to confirm, escape to deny.
///
///	PermissionPrompt(request: .command("go test ./...", rule: "go test *")) { outcome in ... }
struct PermissionPrompt: View {
    var request: PermissionRequest
    var onResolve: (PermissionOutcome) -> Void
    @State private var choice: PermissionChoice = .once
    @State private var feedback = ""
    @State private var outcome: PermissionOutcome?

    init(request: PermissionRequest, onResolve: @escaping (PermissionOutcome) -> Void = { _ in }) {
        self.request = request
        self.onResolve = onResolve
    }

    var body: some View {
        PermissionPromptCard(request: request, choice: choice, feedback: $feedback, outcome: outcome,
                             onChoose: choose, onSubmit: submit)
            .focusable(outcome == nil)
            .focusEffectDisabled()
            .onKeyPress(characters: .decimalDigits) { press in
                guard let n = Int(press.characters), let c = PermissionChoice(rawValue: n - 1) else { return .ignored }
                choose(c)
                return .handled
            }
            .onKeyPress(.return) { submit(); return .handled }
            .onKeyPress(.escape) { choose(.deny); return .handled }
    }

    private func choose(_ c: PermissionChoice) {
        guard outcome == nil else { return }
        withMotion(Motion.snappy) { choice = c }
    }

    private func submit() {
        guard outcome == nil else { return }
        let o: PermissionOutcome = switch choice {
        case .once: .allowedOnce
        case .always: .allowedAlways(rule: request.rule ?? request.subject)
        case .deny: .denied(feedback: feedback)
        }
        withMotion(Motion.smooth) { outcome = o }
        onResolve(o)
    }
}

// MARK: - Rules

/// PermissionRuleKind is the table a rule lives in.
enum PermissionRuleKind: String, CaseIterable, Identifiable, Hashable {
    case allow, ask, deny

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var blurb: String {
        switch self {
        case .allow: "Run without asking."
        case .ask: "Always ask, even in auto-accept."
        case .deny: "Never run. Wins over allow and bypass."
        }
    }

    func tint(_ theme: Theme) -> Color {
        switch self {
        case .allow: theme.success
        case .ask: theme.warning
        case .deny: theme.destructive
        }
    }
}

/// PermissionRule is one pattern: Bash(go test *), Read(./docs/**).
struct PermissionRule: Identifiable, Hashable {
    enum Source: String { case project, local, user }

    var tool: String
    var pattern: String
    var source: Source = .project

    var id: String { "\(tool)(\(pattern))" }

    var systemImage: String {
        switch tool {
        case "Bash": "terminal"
        case "Edit", "Write": "pencil"
        case "Read": "doc.text"
        case "WebFetch": "globe"
        default: "wrench.and.screwdriver"
        }
    }
}

/// PermissionRuleSet is the three tables.
struct PermissionRuleSet: Equatable {
    var allow: [PermissionRule] = []
    var ask: [PermissionRule] = []
    var deny: [PermissionRule] = []

    subscript(kind: PermissionRuleKind) -> [PermissionRule] {
        get {
            switch kind {
            case .allow: allow
            case .ask: ask
            case .deny: deny
            }
        }
        set {
            switch kind {
            case .allow: allow = newValue
            case .ask: ask = newValue
            case .deny: deny = newValue
            }
        }
    }
}

/// PermissionRuleTabs switches tables. The tinted pill slides, and each
/// count rolls when rules are added or removed.
struct PermissionRuleTabs: View {
    @Binding var selection: PermissionRuleKind
    var rules: PermissionRuleSet
    @Namespace private var namespace
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PermissionRuleKind.allCases) { tab($0) }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted.opacity(theme.isDark ? 0.6 : 1)))
        .fixedSize()
        .animation(Motion.snappy, value: selection)
    }

    private func tab(_ kind: PermissionRuleKind) -> some View {
        let on = kind == selection
        let tint = kind.tint(theme)
        let n = rules[kind].count
        return Button { withMotion(Motion.snappy) { selection = kind } } label: {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(kind.title).font(.ui(.sm, .medium))
                Text("\(n)")
                    .font(.code(.xs, .medium))
                    .foregroundStyle(theme.mutedForeground)
                    .numericRoll(n)
            }
            .foregroundStyle(on ? theme.foreground : theme.mutedForeground)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .permissionPill(on, fill: theme.isDark ? theme.input.opacity(0.6) : theme.background,
                            stroke: theme.isDark ? theme.input : theme.border, in: namespace)
        }
        .buttonStyle(.pressable)
    }
}

/// PermissionRuleRow is one rule with its source and a remove button.
/// A just-added row (isNew) flashes its table's tint and fades back.
struct PermissionRuleRow: View {
    var rule: PermissionRule
    var kind: PermissionRuleKind
    var isNew = false
    var onRemove: () -> Void = {}
    @State private var hovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: rule.systemImage)
                .font(.system(size: 11))
                .foregroundStyle(theme.mutedForeground)
                .frame(width: 16)
            pattern
            Spacer(minLength: 8)
            Text(rule.source.rawValue)
                .font(.ui(.xs))
                .foregroundStyle(theme.mutedForeground)
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.shadcn(.ghost, size: .iconXs))
            .opacity(hovering ? 1 : 0.45)
            .help("Remove rule")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(fill))
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(.easeOut(duration: 0.6), value: isNew)
    }

    private var pattern: some View {
        (Text(rule.tool).foregroundStyle(theme.foreground)
            + Text("(").foregroundStyle(theme.mutedForeground)
            + Text(rule.pattern).foregroundStyle(kind.tint(theme))
            + Text(")").foregroundStyle(theme.mutedForeground))
            .font(.code(.sm))
            .lineLimit(1)
    }

    private var fill: Color {
        if isNew { return kind.tint(theme).opacity(theme.isDark ? 0.14 : 0.09) }
        return theme.muted.opacity(hovering ? (theme.isDark ? 0.5 : 1) : 0)
    }
}

/// PermissionRuleComposer is the add-rule row: a tool picker and a
/// pattern field.
struct PermissionRuleComposer: View {
    @Binding var tool: String
    @Binding var pattern: String
    var onAdd: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(["Bash", "Edit", "Read", "WebFetch"], id: \.self) { t in
                    Button(t) { withMotion(Motion.snappy) { tool = t } }
                }
            } label: {
                Text(tool).font(.code(.sm, .medium))
            }
            .menuStyle(.button)
            .buttonStyle(.shadcn(.outline, size: .sm))
            .fixedSize()
            TextField("Pattern, like go build *", text: $pattern)
                .textFieldStyle(.plain)
                .font(.code(.sm))
                .focused($focused)
                .onSubmit(add)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .hairline(radius: Theme.radiusMD, color: theme.input)
                .focusRing(focused, radius: Theme.radiusMD)
            Button(action: add) {
                Label("Add", systemImage: "plus").labelStyle(.titleAndIcon)
            }
            .buttonStyle(.shadcn(.secondary, size: .sm))
            .disabled(pattern.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func add() {
        guard !pattern.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        onAdd()
    }
}

/// PermissionRulesTable draws one table of rules with tabs and an add
/// row. Rows enter with a short lift and stagger when the table changes;
/// removed rows fade while the rest close the gap.
struct PermissionRulesTable: View {
    @Binding var kind: PermissionRuleKind
    var rules: PermissionRuleSet
    var highlighted: PermissionRule.ID?
    @Binding var draftTool: String
    @Binding var draft: String
    var onAdd: () -> Void = {}
    var onRemove: (PermissionRule) -> Void = { _ in }
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Card(padding: 0, spacing: 0) {
            header.padding(14)
            Separator()
            columns
            ZStack(alignment: .top) {
                PermissionRuleList(kind: kind, rules: rules[kind], highlighted: highlighted, onRemove: onRemove)
                    .id(kind)
                    .transition(permissionCrossfade(reduceMotion: reduceMotion))
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
            Separator()
            PermissionRuleComposer(tool: $draftTool, pattern: $draft, onAdd: onAdd).padding(12)
        }
        .animation(Motion.smooth, value: rules)
        .animation(Motion.tween, value: kind)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Permission rules").font(.ui(.base, .semibold))
                ZStack(alignment: .leading) {
                    Text(kind.blurb)
                        .font(.ui(.xs))
                        .foregroundStyle(theme.mutedForeground)
                        .id(kind)
                        .transition(permissionCrossfade(reduceMotion: reduceMotion))
                }
            }
            Spacer()
            PermissionRuleTabs(selection: $kind, rules: rules)
        }
    }

    private var columns: some View {
        HStack {
            Text("RULE")
            Spacer()
            Text("SOURCE").padding(.trailing, 28)
        }
        .font(.ui(.xs, .medium))
        .tracking(0.4)
        .foregroundStyle(theme.mutedForeground.opacity(0.8))
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

/// PermissionRuleList is the rows of one table, or an empty state.
struct PermissionRuleList: View {
    var kind: PermissionRuleKind
    var rules: [PermissionRule]
    var highlighted: PermissionRule.ID?
    var onRemove: (PermissionRule) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rules.enumerated()), id: \.element.id) { i, rule in
                PermissionRuleRow(rule: rule, kind: kind, isNew: rule.id == highlighted,
                                  onRemove: { onRemove(rule) })
                    .staggeredAppear(index: i)
                    .appearTransition(from: .top, distance: 6)
            }
            if rules.isEmpty {
                Text("No \(kind.rawValue) rules")
                    .font(.ui(.sm))
                    .foregroundStyle(theme.mutedForeground)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .transition(.opacity)
            }
        }
    }
}

/// PermissionRulesEditor is an editable rules table.
///
///	PermissionRulesEditor(rules: PermissionRuleSet(allow: [.init(tool: "Bash", pattern: "go test *")]))
struct PermissionRulesEditor: View {
    @State private var rules: PermissionRuleSet
    @State private var kind: PermissionRuleKind = .allow
    @State private var draftTool = "Bash"
    @State private var draft = ""
    @State private var highlighted: PermissionRule.ID?
    var onChange: (PermissionRuleSet) -> Void

    init(rules: PermissionRuleSet, onChange: @escaping (PermissionRuleSet) -> Void = { _ in }) {
        _rules = State(initialValue: rules)
        self.onChange = onChange
    }

    var body: some View {
        PermissionRulesTable(kind: $kind, rules: rules, highlighted: highlighted,
                             draftTool: $draftTool, draft: $draft, onAdd: add, onRemove: remove)
    }

    private func add() {
        let rule = PermissionRule(tool: draftTool, pattern: draft.trimmingCharacters(in: .whitespaces), source: .local)
        guard !rules[kind].contains(rule) else { return }
        withMotion(Motion.smooth) {
            rules[kind].append(rule)
            highlighted = rule.id
            draft = ""
        }
        onChange(rules)
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if highlighted == rule.id { highlighted = nil }
        }
    }

    private func remove(_ rule: PermissionRule) {
        withMotion(Motion.smooth) { rules[kind].removeAll { $0 == rule } }
        onChange(rules)
    }
}

// MARK: - Preview

/// PermissionDemoClock advances step every period seconds from when it
/// appears, so frame captures land on known states and transitions.
private struct PermissionDemoClock<Content: View>: View {
    var period: Double = 1
    @ViewBuilder var content: (Int, Double) -> Content
    @State private var start = Date.now

    var body: some View {
        TimelineView(.periodic(from: start, by: period / 4)) { tl in
            let t = tl.date.timeIntervalSince(start)
            content(Int(t / period + 0.001), t)
        }
    }
}

private struct PermissionModeDemo: View {
    var step: Int
    @State private var mode: PermissionMode = .ask

    var body: some View {
        PermissionModeSwitcher(selection: $mode)
            .onChange(of: step, initial: true) { _, s in
                let m = PermissionMode.allCases[s % PermissionMode.allCases.count]
                if m != mode { withMotion(Motion.snappy) { mode = m } }
            }
    }
}

private let permissionTestRequest = PermissionRequest.command(
    "go test ./internal/pool/... -race -count=1", rule: "go test *", directory: "~/src/pool",
    reason: "Run the pool tests under the race detector to confirm the fix.")

private let permissionEditRequest = PermissionRequest.edit(
    "internal/pool/pool.go",
    diff: """
    @@ -43,6 +43,8 @@ func (p *Pool) Get() *bytes.Buffer {
     \tdefer p.mu.Unlock()
    -\tif len(p.free) == 0 {
    -\t\treturn new(bytes.Buffer)
    +\tif n := len(p.free); n == 0 {
    +\t\tp.misses++
    +\t\treturn bytes.NewBuffer(make([]byte, 0, p.size))
     \t}
    """,
    reason: "Preallocate buffers and count misses so `Stats` can report hit rate.")

/// PermissionPromptDemo walks a prompt through: highlight moves to
/// target, then answers, then resets.
private struct PermissionPromptDemo: View {
    var request: PermissionRequest
    var path: [PermissionChoice]
    var typed: String = ""
    var step: Int
    var time: Double

    var body: some View {
        let cycle = path.count + 3
        let s = step % cycle
        let choice = path[min(s, path.count - 1)]
        PermissionPromptCard(request: request, choice: choice, feedback: .constant(typedText(s)),
                             outcome: s >= path.count + 1 ? outcome(choice) : nil)
            .animation(Motion.snappy, value: choice)
    }

    private func typedText(_ s: Int) -> String {
        guard !typed.isEmpty, s >= path.count - 1 else { return "" }
        if s > path.count - 1 { return typed }
        let into = time - Double(step - (step % (path.count + 3)) + path.count - 1)
        return String(typed.prefix(Int(max(0, into) * 60)))
    }

    private func outcome(_ c: PermissionChoice) -> PermissionOutcome {
        switch c {
        case .once: .allowedOnce
        case .always: .allowedAlways(rule: request.rule ?? request.subject)
        case .deny: .denied(feedback: typed)
        }
    }
}

private let permissionSampleRules = PermissionRuleSet(
    allow: [
        PermissionRule(tool: "Bash", pattern: "go test *"),
        PermissionRule(tool: "Bash", pattern: "go vet ./..."),
        PermissionRule(tool: "Read", pattern: "./**", source: .user),
        PermissionRule(tool: "WebFetch", pattern: "domain:pkg.go.dev", source: .user),
    ],
    ask: [
        PermissionRule(tool: "Bash", pattern: "git push *"),
        PermissionRule(tool: "Edit", pattern: "go.mod"),
    ],
    deny: [
        PermissionRule(tool: "Bash", pattern: "rm -rf *", source: .user),
        PermissionRule(tool: "Read", pattern: "./.env*"),
        PermissionRule(tool: "Bash", pattern: "curl * | sh", source: .user),
    ])

/// PermissionRulesDemo adds a rule, removes one, then visits deny.
private struct PermissionRulesDemo: View {
    var step: Int
    @State private var rules = permissionSampleRules
    @State private var kind: PermissionRuleKind = .allow
    @State private var draft = ""
    @State private var highlighted: PermissionRule.ID?
    private static let added = PermissionRule(tool: "Bash", pattern: "go build ./...", source: .local)

    var body: some View {
        PermissionRulesTable(kind: $kind, rules: rules, highlighted: highlighted,
                             draftTool: .constant("Bash"), draft: $draft)
            .onChange(of: step, initial: true) { _, s in apply(s % 6) }
    }

    private func apply(_ s: Int) {
        withMotion(Motion.smooth) {
            switch s {
            case 0:
                rules = permissionSampleRules
                kind = .allow
                draft = "go build ./..."
                highlighted = nil
            case 1:
                rules.allow.append(Self.added)
                highlighted = Self.added.id
                draft = ""
            case 2:
                highlighted = nil
                rules.allow.removeAll { $0.tool == "WebFetch" }
            case 3, 4:
                kind = .deny
            default:
                kind = .ask
            }
        }
    }
}

#Preview("Permissions") {
    PermissionDemoClock(period: 1.2) { step, _ in PermissionModeDemo(step: step) }
        .previewSurface(height: 380)
}

#Preview("Permissions · Command approval") {
    PermissionDemoClock { step, t in
        PermissionPromptDemo(request: permissionTestRequest, path: [.once, .always], step: step, time: t)
    }
    .previewSurface(height: 400)
}

#Preview("Permissions · Edit approval") {
    PermissionDemoClock { step, t in
        PermissionPromptDemo(request: permissionEditRequest, path: [.always, .once], step: step, time: t)
    }
    .previewSurface(height: 520)
}

#Preview("Permissions · Deny with feedback") {
    PermissionDemoClock { step, t in
        PermissionPromptDemo(request: PermissionRequest.command(
            "git push --force origin main", rule: "git push *", directory: "~/src/pool",
            reason: "Publish the rebased branch."),
            path: [.once, .deny],
            typed: "Don't force-push main. Open a PR from a branch instead.",
            step: step, time: t)
    }
    .previewSurface(height: 440)
}

#Preview("Permissions · Rules") {
    PermissionDemoClock { step, _ in PermissionRulesDemo(step: step) }
        .previewSurface(height: 440)
}

#Preview("Permissions · Interactive") {
    VStack(spacing: 16) {
        PermissionPrompt(request: permissionTestRequest)
    }
    .previewSurface(height: 400)
}
