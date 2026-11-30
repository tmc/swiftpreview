// PromptInput ports shadcn/ui AI Elements' Prompt Input: an input group
// with attachment chips, a growing text field, an attach button, the
// model and effort menus, and a round send button that turns into a
// spinner or stop button while the agent works.
//
// Enter sends and Shift+Enter adds a new line.

import SwiftUI
import UniformTypeIdentifiers

// MARK: - Data

struct PromptInputOption: Identifiable, Hashable {
    let id: String
    let name: String
}

struct PromptInputOptionGroup: Identifiable {
    let label: String
    let options: [PromptInputOption]
    var id: String { label }
}

private let promptInputProviders = [
    PromptInputOptionGroup(label: "OpenAI", options: [
        PromptInputOption(id: "gpt-5", name: "GPT-5"),
        PromptInputOption(id: "gpt-5-mini", name: "GPT-5 mini"),
    ]),
    PromptInputOptionGroup(label: "Anthropic", options: [
        PromptInputOption(id: "claude-sonnet-4-5", name: "Claude Sonnet 4.5"),
        PromptInputOption(id: "claude-haiku-4-5", name: "Claude Haiku 4.5"),
    ]),
]

private let promptInputEfforts = [
    PromptInputOptionGroup(label: "Effort", options: [
        PromptInputOption(id: "low", name: "Low"),
        PromptInputOption(id: "medium", name: "Medium"),
        PromptInputOption(id: "high", name: "High"),
    ]),
]

/// PromptInputFile is one attached file.
struct PromptInputFile: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var detail: String?
    var systemImage = "doc.text"
    var state: AttachmentState = .done

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// PromptInputStatus is the chat status that drives the send button.
enum PromptInputStatus { case ready, submitted, streaming, error }

// MARK: - Group

/// PromptInputGroup is the input group chrome: an 8pt rounded box with an
/// input-colored border that turns to the ring color while focused.
struct PromptInputGroup<Content: View>: View {
    var focused: Bool
    let content: Content
    @Environment(\.theme) private var theme

    init(focused: Bool = false, @ViewBuilder content: () -> Content) {
        self.focused = focused
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.radius)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // The border sits behind the content so open menus cover it.
                shape.fill(theme.isDark ? Color.white.opacity(0.045) : theme.background)
                    .strokeBorder(focused ? theme.ring : theme.input, lineWidth: 1)
            }
            .background(shape.stroke(theme.ring.opacity(focused ? 0.5 : 0), lineWidth: 6))
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

// MARK: - Buttons

/// PromptInputRoundButtonStyle is a 32pt rounded-full icon button.
struct PromptInputRoundButtonStyle: ButtonStyle {
    var variant: ButtonVariant = .default

    func makeBody(configuration: Configuration) -> some View {
        PromptInputRoundButton(label: configuration.label, pressed: configuration.isPressed, variant: variant)
    }
}

private struct PromptInputRoundButton: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let variant: ButtonVariant
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        label
            .font(.system(size: 14, weight: .medium))
            .frame(width: 32, height: 32)
            .foregroundStyle(variant == .default ? theme.primaryForeground : theme.foreground)
            .background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(variant == .outline ? stroke : .clear, lineWidth: 1))
            .contentShape(Circle())
            .offset(y: pressed ? 1 : 0)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var stroke: Color { theme.isDark ? theme.input : theme.border }

    private var fill: Color {
        if variant == .default { return theme.primary.opacity(hovering && isEnabled ? 0.8 : 1) }
        if theme.isDark { return Color.white.opacity(hovering ? 0.075 : 0.045) }
        return hovering ? theme.muted : theme.background
    }
}

/// PromptInputSubmit is the send button: an arrow while ready, a spinner
/// once submitted, a stop square while streaming and an x after an error.
struct PromptInputSubmit: View {
    var status: PromptInputStatus
    var canSend: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) { icon }
            .buttonStyle(PromptInputRoundButtonStyle())
            .disabled(status == .ready && !canSend)
            .help(help)
            .animation(.easeOut(duration: 0.15), value: status)
    }

    @ViewBuilder private var icon: some View {
        switch status {
        case .ready: Image(systemName: "arrow.up")
        case .submitted: Spinner(size: 16)
        case .streaming: Image(systemName: "square.fill").font(.system(size: 10))
        case .error: Image(systemName: "xmark")
        }
    }

    private var help: String {
        switch status {
        case .ready: "Send"
        case .submitted: "Sending"
        case .streaming: "Stop"
        case .error: "Retry"
        }
    }
}

// MARK: - Menu

/// PromptInputMenu is a dropdown menu with radio items, opened from an
/// outline button. It drops below its trigger, aligned to the start.
struct PromptInputMenu: View {
    var prefix: String?
    var groups: [PromptInputOptionGroup]
    var width: CGFloat
    @Binding var selection: String
    var variant: ButtonVariant
    private var open: OpenState

    init(prefix: String? = nil, groups: [PromptInputOptionGroup], width: CGFloat,
         selection: Binding<String>, variant: ButtonVariant = .outline, isOpen: Binding<Bool>? = nil) {
        self.prefix = prefix
        self.groups = groups
        self.width = width
        _selection = selection
        self.variant = variant
        open = OpenState(defaultOpen: false, binding: isOpen)
    }

    private var current: String {
        groups.flatMap(\.options).first { $0.id == selection }?.name ?? selection
    }

    var body: some View {
        Button(action: open.toggle) {
            PromptInputMenuLabel(prefix: prefix, title: current)
        }
        .buttonStyle(.shadcn(variant, size: .sm))
        .overlay(alignment: .bottomLeading) {
            Color.clear
                .frame(height: 0)
                .overlay(alignment: .topLeading) {
                    if open.isOpen {
                        PromptInputMenuContent(groups: groups, width: width, selection: selection) { id in
                            selection = id
                            open.toggle()
                        }
                        .padding(.top, 4)
                        .fixedSize()
                        .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topLeading)))
                    }
                }
        }
        .zIndex(open.isOpen ? 10 : 0)
    }
}

private struct PromptInputMenuLabel: View {
    var prefix: String?
    var title: String
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            if let prefix { Text(prefix).foregroundStyle(theme.mutedForeground) }
            Text(title)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
    }
}

private struct PromptInputMenuContent: View {
    var groups: [PromptInputOptionGroup]
    var width: CGFloat
    var selection: String
    var choose: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups.indices, id: \.self) { i in
                if i > 0 { Separator().padding(.vertical, 4).padding(.horizontal, -4) }
                Text(groups[i].label)
                    .font(.ui(.xs, .medium))
                    .foregroundStyle(theme.mutedForeground)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                ForEach(groups[i].options) { option in
                    PromptInputMenuItem(title: option.name, selected: option.id == selection) {
                        choose(option.id)
                    }
                }
            }
        }
        .padding(4)
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.popover))
        .hairline(radius: Theme.radius, color: theme.foreground.opacity(0.1))
        .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.1), radius: 6, y: 3)
    }
}

private struct PromptInputMenuItem: View {
    var title: String
    var selected: Bool
    var action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.ui(.sm))
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(selected ? 1 : 0)
            }
            .foregroundStyle(theme.foreground)
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Theme.radiusMD).fill(hovering ? theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Prompt input

/// PromptInput is the message field: attachments, text, attach button,
/// model and effort menus, and the send button.
struct PromptInput: View {
    var placeholder = "Ask the agent to change your code..."
    @State var text = ""
    @State var files: [PromptInputFile] = []
    @State var model = "gpt-5"
    @State var effort = "medium"
    @State var status: PromptInputStatus = .ready
    @State var openMenu: String?
    var onSend: (String) -> Void = { _ in }

    @State private var importing = false
    @FocusState private var focused: Bool
    @State private var run: Task<Void, Never>?

    init(placeholder: String = "Ask the agent to change your code...", text: String = "",
         files: [PromptInputFile] = [], model: String = "gpt-5", effort: String = "medium",
         status: PromptInputStatus = .ready, openMenu: String? = nil,
         onSend: @escaping (String) -> Void = { _ in }) {
        self.placeholder = placeholder
        _text = State(initialValue: text)
        _files = State(initialValue: files)
        _model = State(initialValue: model)
        _effort = State(initialValue: effort)
        _status = State(initialValue: status)
        _openMenu = State(initialValue: openMenu)
        self.onSend = onSend
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        PromptInputGroup(focused: focused) {
            if !files.isEmpty { attachments }
            field
            footer
        }
        .background { if openMenu != nil { dismissCatcher } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                files += urls.map { PromptInputFile(name: $0.lastPathComponent) }
            }
        }
    }

    /// dismissCatcher closes an open menu on a click outside it.
    private var dismissCatcher: some View {
        Color.black.opacity(0.001)
            .frame(width: 2400, height: 2400)
            .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { openMenu = nil } }
    }

    private func menuBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { openMenu == id }, set: { openMenu = $0 ? id : nil })
    }

    private var attachments: some View {
        PromptInputAttachments(files: files) { file in
            withAnimation(.easeOut(duration: 0.15)) { files.removeAll { $0.id == file.id } }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }

    private var field: some View {
        PromptInputTextField(placeholder: placeholder, text: $text, focused: $focused, submit: submit)
            .disabled(status == .submitted)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button { importing = true } label: { Image(systemName: "plus") }
                .buttonStyle(PromptInputRoundButtonStyle(variant: .outline))
                .help("Attach files")
            Spacer(minLength: 0)
            PromptInputMenu(groups: promptInputProviders, width: 192, selection: $model,
                            isOpen: menuBinding("model"))
            PromptInputMenu(prefix: "Effort", groups: promptInputEfforts, width: 144,
                            selection: $effort, isOpen: menuBinding("effort"))
            PromptInputSubmit(status: status, canSend: canSend, action: submit)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .zIndex(1)
    }

    private func submit() {
        switch status {
        case .submitted:
            return
        case .streaming, .error:
            run?.cancel()
            withAnimation { status = .ready }
            return
        case .ready:
            guard canSend else { return }
        }
        onSend(text)
        text = ""
        withAnimation(.easeOut(duration: 0.15)) { files = [] }
        status = .submitted
        run = Task {
            try? await Task.sleep(for: .seconds(0.9))
            guard !Task.isCancelled else { return }
            status = .streaming
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            status = .ready
        }
    }
}

/// PromptInputTextField is the borderless growing text area. Enter
/// submits; Shift+Enter inserts a new line.
struct PromptInputTextField: View {
    var placeholder: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var submit: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(theme.mutedForeground),
                  axis: .vertical)
            .textFieldStyle(.plain)
            .font(.ui(.base))
            .lineSpacing(3)
            .lineLimit(2...8)
            .focused(focused)
            .onKeyPress(.return, phases: .down) { press in
                if press.modifiers.contains(.shift) {
                    text += "\n"
                } else {
                    submit()
                }
                return .handled
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
    }
}

/// PromptInputAttachments is the block-start addon: small attachment chips
/// that wrap, each with a remove button.
struct PromptInputAttachments: View {
    var files: [PromptInputFile]
    var remove: (PromptInputFile) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(files) { file in
                AttachmentChip(file.name, detail: file.detail, systemImage: file.systemImage,
                               state: file.state, compact: true) { remove(file) }
                    .fixedSize()
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
    }
}

// MARK: - Previews

private let promptInputAttached = [
    PromptInputFile(name: "pool.go", systemImage: "doc.text"),
    PromptInputFile(name: "pool_test.go", systemImage: "doc.text"),
    PromptInputFile(name: "race.log", systemImage: "doc.plaintext", state: .uploading),
]

/// PromptInputStage centers a 512pt-wide prompt input, like the docs demo.
private struct PromptInputStage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .frame(width: 512)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
    }
}

private struct PromptInputStreamingDemo: View {
    @Environment(\.theme) private var theme

    var body: some View {
        PromptInputStage {
            MessageRow(align: .end) {
                MessageBubble("Fix the data race in `internal/pool` and add a regression test.",
                              variant: .secondary)
            }
            Trace {
                TraceLine("Read `internal/pool/pool.go`", systemImage: "doc.text", description: "212 lines")
                TraceLine("Edited `internal/pool/pool.go`", systemImage: "pencil", description: "+14 −6")
                TraceLine(status: .running) {
                    TraceIcon { Spinner(size: 14) }
                    TraceTitle("Running `go test -race ./internal/pool`")
                }
            }
            PromptInput(placeholder: "Reply to the agent...", status: .streaming)
        }
    }
}

private struct PromptInputStatesDemo: View {
    @Environment(\.theme) private var theme

    private let states: [(String, PromptInputStatus, Bool)] = [
        ("Empty", .ready, false),
        ("Ready", .ready, true),
        ("Submitted", .submitted, true),
        ("Streaming", .streaming, true),
        ("Error", .error, true),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(states.indices, id: \.self) { i in
                VStack(spacing: 10) {
                    PromptInputSubmit(status: states[i].1, canSend: states[i].2) {}
                    Text(states[i].0)
                        .font(.ui(.xs, .medium))
                        .foregroundStyle(theme.mutedForeground)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(16)
        .hairline(radius: Theme.radiusXL)
    }
}

#Preview("Prompt Input") {
    PromptInputStage {
        PromptInput()
    }
    .previewSurface(height: 240)
}

#Preview("Prompt Input · Attachments") {
    PromptInputStage {
        PromptInput(text: "Fix the data race in internal/pool and add a regression test that runs with -race.",
                    files: promptInputAttached, model: "claude-sonnet-4-5", effort: "high")
    }
    .previewSurface(height: 260)
}

#Preview("Prompt Input · Streaming") {
    PromptInputStreamingDemo()
        .previewSurface(height: 360)
}

#Preview("Prompt Input · Model Menu") {
    PromptInputStage {
        PromptInput(text: "Explain why TestPoolGet flakes under -race.", openMenu: "model")
    }
    .previewSurface(height: 400)
}

#Preview("Prompt Input · Submit States") {
    PromptInputStatesDemo()
        .previewSurface(height: 240, padding: 40)
}
