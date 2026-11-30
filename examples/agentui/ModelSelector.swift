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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
            ModelSelectorTriggerLabel(prefix: prefix, title: current, isOpen: open.isOpen)
        }
        .buttonStyle(.shadcn(variant, size: .sm))
        .background { ModelSelectorOpenFill().opacity(open.isOpen && variant == .ghost ? 1 : 0) }
        .animation(Motion.hover, value: open.isOpen)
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
            .transition(ModelSelectorMenuTransition.make(reduceMotion: reduceMotion))
        }
    }
}

/// ModelSelectorMenuTransition drops a menu 4pt from its trigger while it
/// scales up from 96% and fades; with Reduce Motion it only fades.
enum ModelSelectorMenuTransition {
    static func make(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: -4)).combined(with: .scale(scale: 0.96, anchor: .topLeading)),
            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .topLeading)))
    }
}

struct ModelSelectorOpenFill: View {
    @Environment(\.theme) private var theme
    var body: some View {
        RoundedRectangle(cornerRadius: Theme.radiusMD).fill(theme.muted)
    }
}

/// ModelSelectorTriggerLabel is the trigger's text and chevron. The chevron
/// flips while the menu is open and a new choice crossfades in.
struct ModelSelectorTriggerLabel: View {
    var prefix: String?
    var title: String
    var isOpen = false
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 5) {
            if let prefix { Text(prefix).foregroundStyle(theme.mutedForeground) }
            Text(title)
                .contentTransition(.opacity)
                .animation(Motion.snappy, value: title)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(isOpen ? 180 : 0))
                .animation(Motion.smooth, value: isOpen)
        }
    }
}

/// ModelSelectorMenuContent is the popover: group labels, radio items with
/// a trailing check, and separators between groups. Items cascade in as it
/// opens, and the highlight slides from item to item under the pointer.
struct ModelSelectorMenuContent: View {
    var groups: [ModelSelectorGroup]
    var width: CGFloat
    var selection: String
    var highlighted: String?
    var choose: (String) -> Void
    @State private var hovered: String?
    @Namespace private var highlight
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(groups.indices, id: \.self) { i in
                if i > 0 { Separator().padding(.vertical, 4).padding(.horizontal, -4) }
                ModelSelectorMenuLabel(text: groups[i].label)
                    .staggeredAppear(index: row(i, 0) - 1)
                ForEach(Array(groups[i].options.enumerated()), id: \.element.id) { j, option in
                    item(option)
                        .staggeredAppear(index: row(i, j))
                }
            }
        }
        .animation(Motion.snappy, value: hovered)
        .padding(4)
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.popover))
        .hairline(radius: Theme.radius, color: theme.foreground.opacity(0.1))
        .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.1), radius: 6, y: 3)
    }

    private func item(_ option: ModelSelectorOption) -> some View {
        ModelSelectorMenuItem(title: option.name, selected: option.id == selection,
                              highlighted: option.id == (hovered ?? highlighted), highlight: highlight,
                              onHover: { h in
                                  if h { hovered = option.id } else if hovered == option.id { hovered = nil }
                              }) {
            choose(option.id)
        }
    }

    // row is the item's position in the whole menu, labels included, for the stagger.
    private func row(_ group: Int, _ item: Int) -> Int {
        groups.prefix(group).reduce(0) { $0 + $1.options.count + 1 } + item + 1
    }
}

struct ModelSelectorMenuLabel: View {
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

/// ModelSelectorMenuItem is a radio item. The highlight behind it is one
/// shape shared by the menu (matchedGeometryEffect), so it slides between
/// items; the check scales in when the item is chosen.
struct ModelSelectorMenuItem: View {
    var title: String
    var selected: Bool
    var highlighted: Bool
    var highlight: Namespace.ID
    var onHover: (Bool) -> Void = { _ in }
    var action: () -> Void
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.ui(.sm))
                Spacer(minLength: 8)
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .scaleEffect(selected || reduceMotion ? 1 : 0.5)
                    .opacity(selected ? 1 : 0)
                    .animation(Motion.resolve(Motion.snappy, reduceMotion: reduceMotion), value: selected)
            }
            .foregroundStyle(theme.foreground)
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background {
                if highlighted {
                    RoundedRectangle(cornerRadius: Theme.radiusMD)
                        .fill(theme.accent)
                        .matchedGeometryEffect(id: "highlight", in: highlight)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .onHover(perform: onHover)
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
struct ModelSelectorComposer: View {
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

/// ModelSelectorComposerBody is the composer's chrome. Its border tweens to
/// the ring color and a focus ring grows in while the field is focused.
struct ModelSelectorComposerBody: View {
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
                .focusRing(focused)
                .animation(Motion.hover, value: focused)
        }
        .background { if openMenu != nil { dismissCatcher } }
    }

    /// dismissCatcher closes the open menu on a click outside it.
    private var dismissCatcher: some View {
        Color.black.opacity(0.001)
            .frame(width: 2400, height: 2400)
            .onTapGesture { withMotion(Motion.snappy) { openMenu = nil } }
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
        withMotion(Motion.snappy) { text = "" }
    }
}

/// ModelSelectorRoundButtonStyle is the 32pt rounded-full icon button. It
/// presses in on the snappy spring and fades its fill on hover.
struct ModelSelectorRoundButtonStyle: ButtonStyle {
    var filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        ModelSelectorRoundButton(label: configuration.label, pressed: configuration.isPressed, filled: filled)
    }
}

struct ModelSelectorRoundButton: View {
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
            .pressScale(pressed, scale: 0.94)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .animation(Motion.tween, value: isEnabled)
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
