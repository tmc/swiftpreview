// ModelSelector ports shadcn/ui AI Elements' Model Selector: two dropdown
// menus in a prompt's footer. One picks the model the agent runs, grouped
// by provider; the other picks how hard it thinks.

import SwiftUI

// MARK: - Data

struct ModelSelectorOption: Identifiable, Hashable {
    let id: String
    let name: String
}

struct ModelSelectorGroup: Identifiable {
    let label: String
    let options: [ModelSelectorOption]
    var id: String { label }
}

let modelSelectorProviders = [
    ModelSelectorGroup(label: "OpenAI", options: [
        ModelSelectorOption(id: "gpt-5", name: "GPT-5"),
        ModelSelectorOption(id: "gpt-5-mini", name: "GPT-5 mini"),
    ]),
    ModelSelectorGroup(label: "Anthropic", options: [
        ModelSelectorOption(id: "claude-sonnet-4-5", name: "Claude Sonnet 4.5"),
        ModelSelectorOption(id: "claude-haiku-4-5", name: "Claude Haiku 4.5"),
    ]),
]

let modelSelectorEfforts = [
    ModelSelectorGroup(label: "Effort", options: [
        ModelSelectorOption(id: "low", name: "Low"),
        ModelSelectorOption(id: "medium", name: "Medium"),
        ModelSelectorOption(id: "high", name: "High"),
    ]),
]

// MARK: - Menu

/// ModelSelectorMenu is a dropdown of radio items under a small button
/// trigger. The menu opens below the trigger, aligned to its start, and
/// closes when an item is chosen.
struct ModelSelectorMenu: View {
    var prefix: String?
    var groups: [ModelSelectorGroup]
    var width: CGFloat
    @Binding var selection: String
    var variant: ButtonVariant
    var highlighted: String?
    private var open: OpenState

    init(prefix: String? = nil, groups: [ModelSelectorGroup], width: CGFloat = 192,
         selection: Binding<String>, variant: ButtonVariant = .outline,
         isOpen: Binding<Bool>? = nil, highlighted: String? = nil) {
        self.prefix = prefix
        self.groups = groups
        self.width = width
        _selection = selection
        self.variant = variant
        self.highlighted = highlighted
        open = OpenState(defaultOpen: false, binding: isOpen)
    }

    private var current: String {
        groups.flatMap(\.options).first { $0.id == selection }?.name ?? selection
    }

    var body: some View {
        Button(action: open.toggle) {
            ModelSelectorTriggerLabel(prefix: prefix, title: current)
        }
        .buttonStyle(.shadcn(variant, size: .sm))
        .background(open.isOpen && variant == .ghost ? ModelSelectorOpenFill() : nil)
        .help(prefix.map { "\($0): \(current)" } ?? "Model: \(current)")
        .overlay(alignment: .bottomLeading) {
            Color.clear
                .frame(height: 0)
                .overlay(alignment: .topLeading) { menu }
        }
        .zIndex(open.isOpen ? 10 : 0)
    }

    @ViewBuilder private var menu: some View {
        if open.isOpen {
            ModelSelectorMenuContent(groups: groups, width: width, selection: selection,
                                     highlighted: highlighted) { id in
                selection = id
                open.toggle()
            }
            .padding(.top, 4)
            .fixedSize()
            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topLeading)))
        }
    }
}

private struct ModelSelectorOpenFill: View {
    @Environment(\.theme) private var theme
    var body: some View {
        RoundedRectangle(cornerRadius: Theme.radiusMD).fill(theme.muted)
    }
}

private struct ModelSelectorTriggerLabel: View {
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

/// ModelSelectorMenuContent is the popover: group labels, radio items with
/// a trailing check, and separators between groups.
struct ModelSelectorMenuContent: View {
    var groups: [ModelSelectorGroup]
    var width: CGFloat
    var selection: String
    var highlighted: String?
    var choose: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups.indices, id: \.self) { i in
                if i > 0 { Separator().padding(.vertical, 4).padding(.horizontal, -4) }
                ModelSelectorMenuLabel(text: groups[i].label)
                ForEach(groups[i].options) { option in
                    ModelSelectorMenuItem(title: option.name, selected: option.id == selection,
                                          highlighted: option.id == highlighted) {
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

private struct ModelSelectorMenuLabel: View {
    var text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(.ui(.xs, .medium))
            .foregroundStyle(theme.mutedForeground)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
    }
}

private struct ModelSelectorMenuItem: View {
    var title: String
    var selected: Bool
    var highlighted: Bool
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
            .background(RoundedRectangle(cornerRadius: Theme.radiusMD)
                .fill(hovering || highlighted ? theme.accent : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// ModelSelector is the pair of menus: model, then effort. openMenu
/// names the open one ("model" or "effort"), so only one is open at a time.
struct ModelSelector: View {
    @Binding var model: String
    @Binding var effort: String
    @Binding var openMenu: String?
    var variant: ButtonVariant = .outline
    var highlighted: String? = nil

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { openMenu == id }, set: { openMenu = $0 ? id : nil })
    }

    var body: some View {
        ModelSelectorMenu(groups: modelSelectorProviders,
                          selection: $model, variant: variant,
                          isOpen: binding("model"), highlighted: highlighted)
        ModelSelectorMenu(prefix: variant == .ghost ? nil : "Effort", groups: modelSelectorEfforts,
                          width: 144, selection: $effort, variant: variant,
                          isOpen: binding("effort"), highlighted: highlighted)
    }
}

// MARK: - Demo

/// ModelSelectorComposer is the docs demo: a text area with an attach
/// button, the two menus and a send button in its footer.
private struct ModelSelectorComposer: View {
    var text = ""
    var model = "gpt-5"
    var effort = "medium"
    var openMenu: String?
    var highlighted: String?
    var ghost = false

    var body: some View {
        ModelSelectorComposerBody(text: text, model: model, effort: effort,
                                  openMenu: openMenu, highlighted: highlighted, ghost: ghost)
            .frame(width: 512)
            .padding(.top, 24)
            .frame(maxWidth: .infinity)
    }
}

private struct ModelSelectorComposerBody: View {
    @State var text: String
    @State var model: String
    @State var effort: String
    @State var openMenu: String?
    var highlighted: String?
    var ghost: Bool
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("", text: $text,
                      prompt: Text("Ask the agent to change your code...").foregroundStyle(theme.mutedForeground),
                      axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(.base))
                .lineLimit(2...6)
                .focused($focused)
                .onSubmit(send)
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: ghost ? 52 : 64, alignment: .topLeading)
            footer
        }
        .background {
            // The border sits behind the content so open menus cover it.
            RoundedRectangle(cornerRadius: Theme.radius)
                .fill(theme.isDark ? Color.white.opacity(0.045) : theme.background)
                .strokeBorder(focused ? theme.ring : theme.input, lineWidth: 1)
        }
        .background { if openMenu != nil { dismissCatcher } }
    }

    /// dismissCatcher closes the open menu on a click outside it.
    private var dismissCatcher: some View {
        Color.black.opacity(0.001)
            .frame(width: 2400, height: 2400)
            .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { openMenu = nil } }
    }

    @ViewBuilder private var footer: some View {
        if ghost {
            HStack(spacing: 4) {
                ModelSelector(model: $model, effort: $effort, openMenu: $openMenu,
                              variant: .ghost, highlighted: highlighted)
                Spacer(minLength: 0)
                Button(action: send) { Image(systemName: "arrow.up") }
                    .buttonStyle(.shadcn(size: .iconXs))
                    .disabled(!canSend)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        } else {
            HStack(spacing: 8) {
                Button {} label: { Image(systemName: "plus") }
                    .buttonStyle(ModelSelectorRoundButtonStyle(filled: false))
                    .help("Attach")
                Spacer(minLength: 0)
                ModelSelector(model: $model, effort: $effort, openMenu: $openMenu, highlighted: highlighted)
                Button(action: send) { Image(systemName: "arrow.up") }
                    .buttonStyle(ModelSelectorRoundButtonStyle(filled: true))
                    .disabled(!canSend)
                    .help("Send")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    private func send() {
        guard canSend else { return }
        text = ""
    }
}

/// ModelSelectorRoundButtonStyle is the 32pt rounded-full icon button.
private struct ModelSelectorRoundButtonStyle: ButtonStyle {
    var filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        ModelSelectorRoundButton(label: configuration.label, pressed: configuration.isPressed, filled: filled)
    }
}

private struct ModelSelectorRoundButton: View {
    let label: ButtonStyleConfiguration.Label
    let pressed: Bool
    let filled: Bool
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        label
            .font(.system(size: 14, weight: .medium))
            .frame(width: 32, height: 32)
            .foregroundStyle(filled ? theme.primaryForeground : theme.foreground)
            .background(Circle().fill(fill))
            .overlay(Circle().strokeBorder(filled ? .clear : (theme.isDark ? theme.input : theme.border)))
            .contentShape(Circle())
            .offset(y: pressed ? 1 : 0)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 }
    }

    private var fill: Color {
        if filled { return theme.primary.opacity(hovering && isEnabled ? 0.8 : 1) }
        if theme.isDark { return Color.white.opacity(hovering ? 0.075 : 0.045) }
        return hovering ? theme.muted : theme.background
    }
}

// MARK: - Previews

#Preview("Model Selector") {
    ModelSelectorComposer()
        .previewSurface(height: 240)
}

#Preview("Model Selector · Model Menu") {
    ModelSelectorComposer(text: "Rename Pool.Get to Pool.Acquire across the repo.",
                          openMenu: "model", highlighted: "claude-sonnet-4-5")
        .previewSurface(height: 380)
}

#Preview("Model Selector · Effort Menu") {
    ModelSelectorComposer(text: "Find every caller that leaks a buffer from the pool.",
                          model: "claude-sonnet-4-5", effort: "high", openMenu: "effort")
        .previewSurface(height: 320)
}

#Preview("Model Selector · Ghost Triggers") {
    ModelSelectorComposer(text: "Summarize what changed in internal/pool since v0.3.0.",
                          model: "gpt-5-mini", effort: "low", ghost: true)
        .previewSurface(height: 240)
}
