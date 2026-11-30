// Primitives is the shared foundation for the AI Elements ports in this
// directory: shadcn/ui (zinc) theme tokens and the small building blocks
// the elements compose — buttons, badges, cards, collapsibles, Trace rows,
// code blocks, shimmer, spinner, kbd, avatar, hover card, message bubble
// and attachment chip.
//
// Element files compile against it with
//
//	swiftpreview render -dep Primitives.swift Element.swift
//
// so every declaration here is internal. Read colors with
//
//	@Environment(\.theme) private var theme
//
// which resolves from the color scheme and needs no setup.

import AppKit
import SwiftUI

// MARK: - Theme

/// Theme holds the shadcn zinc tokens for one color scheme.
struct Theme: Equatable {
    var colorScheme: ColorScheme
    var background: Color
    var foreground: Color
    var card: Color
    var popover: Color
    var muted: Color
    var mutedForeground: Color
    var accent: Color
    var secondary: Color
    var border: Color
    var input: Color
    var primary: Color
    var primaryForeground: Color
    var ring: Color
    var destructive: Color
    var success: Color
    var warning: Color

    /// Corner radii: kbd, small controls, default (buttons, code), cards.
    static let radiusSM: CGFloat = 4
    static let radiusMD: CGFloat = 6
    static let radius: CGFloat = 8
    static let radiusXL: CGFloat = 12

    var isDark: Bool { colorScheme == .dark }

    init(_ scheme: ColorScheme) {
        colorScheme = scheme
        if scheme == .dark {
            background = Color(hex: 0x09090B)
            foreground = Color(hex: 0xFAFAFA)
            card = Color(hex: 0x18181B)
            popover = Color(hex: 0x18181B)
            muted = Color(hex: 0x27272A)
            mutedForeground = Color(hex: 0xA1A1AA)
            accent = Color(hex: 0x27272A)
            secondary = Color(hex: 0x27272A)
            border = Color.white.opacity(0.10)
            input = Color.white.opacity(0.15)
            primary = Color(hex: 0xE4E4E7)
            primaryForeground = Color(hex: 0x18181B)
            ring = Color(hex: 0x71717A)
            destructive = Color(hex: 0xFF6467)
            success = Color(hex: 0x4ADE80)
            warning = Color(hex: 0xFBBF24)
        } else {
            background = Color(hex: 0xFFFFFF)
            foreground = Color(hex: 0x09090B)
            card = Color(hex: 0xFFFFFF)
            popover = Color(hex: 0xFFFFFF)
            muted = Color(hex: 0xF4F4F5)
            mutedForeground = Color(hex: 0x71717A)
            accent = Color(hex: 0xF4F4F5)
            secondary = Color(hex: 0xF4F4F5)
            border = Color(hex: 0xE4E4E7)
            input = Color(hex: 0xE4E4E7)
            primary = Color(hex: 0x18181B)
            primaryForeground = Color(hex: 0xFAFAFA)
            ring = Color(hex: 0xA1A1AA)
            destructive = Color(hex: 0xE7000B)
            success = Color(hex: 0x16A34A)
            warning = Color(hex: 0xD97706)
        }
    }
}

extension EnvironmentValues {
    /// The shadcn theme for the current color scheme.
    var theme: Theme { Theme(colorScheme) }
}

extension Color {
    /// Color(hex: 0x18181B) is an sRGB color from a 24-bit hex literal.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// TextSize is the type scale, in points (shadcn text-xs, text-sm, ...).
enum TextSize: CGFloat {
    case xs = 12, sm = 13, base = 14, lg = 16, xl = 20
}

extension Font {
    /// ui is the system font at a scale step.
    static func ui(_ size: TextSize = .sm, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size.rawValue, weight: weight)
    }

    /// code is the monospaced font, slightly smaller than ui at the same step.
    static func code(_ size: TextSize = .sm, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size.rawValue - 0.5, weight: weight, design: .monospaced)
    }
}

extension AttributedString {
    /// inlineMarkdown parses inline markdown (`code`, **bold**, links) and
    /// sets `code` spans in the monospaced font at the given size.
    static func inlineMarkdown(_ s: String, size: TextSize = .sm) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var a = (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
        for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
            a[run.range][AttributeScopes.SwiftUIAttributes.FontAttribute.self] = .code(size)
        }
        return a
    }
}

// MARK: - Surface helpers

extension View {
    /// hairline strokes a 1px theme border (or color) inside a rounded rect.
    func hairline(radius: CGFloat = Theme.radius, color: Color? = nil, dashed: Bool = false) -> some View {
        modifier(Hairline(radius: radius, color: color, dashed: dashed))
    }

    /// previewSurface sizes a #Preview root to 640 x height on the theme background.
    func previewSurface(height: CGFloat, padding: CGFloat = 20) -> some View {
        modifier(PreviewSurface(height: height, padding: padding))
    }
}

struct Hairline: ViewModifier {
    var radius: CGFloat
    var color: Color?
    var dashed: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius)
                .strokeBorder(color ?? theme.border,
                              style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : []))
        }
    }
}

struct PreviewSurface: ViewModifier {
    var height: CGFloat
    var padding: CGFloat
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.ui(.sm))
            .foregroundStyle(theme.foreground)
            .padding(padding)
            .frame(width: 640, height: height, alignment: .topLeading)
            .background(theme.background)
    }
}

/// Separator is a 1px border-colored rule.
struct Separator: View {
    var vertical = false
    @Environment(\.theme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.border)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

// MARK: - Motion

/// Motion is the shared motion vocabulary. Every state change animates,
/// with restraint: micro-interactions take 120–300 ms and only success
/// confirmations bounce.
///
///	withMotion(Motion.snappy) { isOn.toggle() }           // presses, toggles
///	withMotion(Motion.smooth) { isOpen.toggle() }         // layout, expansion
///	row.appearTransition()                                // insertions
///	Text(count, format: .number).numericRoll(count)      // numbers
///
/// The view helpers read accessibilityReduceMotion and fall back to
/// opacity-only changes; withMotion reads the system setting.
enum Motion {
    /// quick is press feedback and hover-in, in seconds.
    static let quick: Double = 0.12
    /// standard is toggles and color tweens, in seconds.
    static let standard: Double = 0.2
    /// slow is expansion and appearance, in seconds.
    static let slow: Double = 0.3
    /// stagger is the delay between successive list items, in seconds.
    static let stagger: Double = 0.03
    /// maxStaggered caps the stagger so long lists still land quickly.
    static let maxStaggered = 8

    /// snappy is a critically damped spring for presses, toggles and selection.
    static var snappy: Animation { .spring(duration: 0.2, bounce: 0) }
    /// smooth is the spring for layout: expand, collapse, reorder.
    static var smooth: Animation { .spring(duration: 0.3, bounce: 0) }
    /// gentle is a slower, softer spring for things appearing.
    static var gentle: Animation { .spring(duration: 0.35, bounce: 0) }
    /// bouncy is for success confirmations only.
    static var bouncy: Animation { .spring(duration: 0.4, bounce: 0.35) }
    /// hover fades backgrounds and borders under the pointer.
    static var hover: Animation { .easeOut(duration: 0.15) }
    /// tween crossfades colors on status and variant changes.
    static var tween: Animation { .easeInOut(duration: standard) }
    /// reduced replaces movement when Reduce Motion is on.
    static var reduced: Animation { .easeInOut(duration: 0.15) }

    /// staggered delays base by index × stagger, capped at maxStaggered.
    static func staggered(_ index: Int, _ base: Animation = gentle) -> Animation {
        base.delay(Double(min(max(index, 0), maxStaggered)) * stagger)
    }

    /// prefersReducedMotion reports the system Reduce Motion setting.
    static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// resolve returns reduced in place of a when reduceMotion is set.
    static func resolve(_ a: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : a
    }

    /// insertion moves up 6pt and fades in; removal fades out.
    /// For messages, rows and tool calls.
    static func insertion(edge: Edge = .bottom, distance: CGFloat = 6,
                          reduceMotion: Bool = false) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(offset(edge, distance))),
                           removal: .opacity)
    }

    /// toast rises 12pt, scales from 96% and fades in; it shrinks
    /// slightly as it fades out.
    static func toast(edge: VerticalEdge = .bottom, reduceMotion: Bool = false) -> AnyTransition {
        if reduceMotion { return .opacity }
        let anchor: UnitPoint = edge == .bottom ? .bottom : .top
        let dy: CGFloat = edge == .bottom ? 12 : -12
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: dy)).combined(with: .scale(scale: 0.96, anchor: anchor)),
            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: anchor)))
    }

    /// swap scales and fades, for one icon or spinner replacing another.
    static func swap(reduceMotion: Bool = false) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.6))
    }

    private static func offset(_ edge: Edge, _ d: CGFloat) -> CGSize {
        switch edge {
        case .top: CGSize(width: 0, height: -d)
        case .bottom: CGSize(width: 0, height: d)
        case .leading: CGSize(width: -d, height: 0)
        case .trailing: CGSize(width: d, height: 0)
        }
    }
}

/// withMotion is withAnimation that swaps in Motion.reduced when the
/// system Reduce Motion setting is on.
@discardableResult
func withMotion<R>(_ animation: Animation = Motion.smooth, _ body: () throws -> R) rethrows -> R {
    try withAnimation(Motion.resolve(animation, reduceMotion: Motion.prefersReducedMotion), body)
}

/// RevealLayout reports fraction × its child's natural height and pins
/// the child to its top, so animating fraction tweens the height.
struct RevealLayout: Layout {
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let s = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: s.width, height: s.height * fraction)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// HeightCollapse shows content while isOpen, tweening its height and
/// opacity together as it opens and closes, even when isOpen changes
/// outside an animation. Content stays mounted while it collapses and is
/// removed once closed. Closed, it is zero height, but a stack still adds
/// its spacing around it: put spacing inside the content instead.
/// With Reduce Motion the height snaps and only the opacity fades.
///
///	HeightCollapse(isOpen: expanded) { ToolOutput(call).padding(.top, 8) }
struct HeightCollapse<Content: View>: View {
    var isOpen: Bool
    var animation: Animation
    let content: Content
    @State private var mounted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isOpen: Bool, animation: Animation = Motion.smooth, @ViewBuilder content: () -> Content) {
        self.isOpen = isOpen
        self.animation = animation
        self.content = content()
        _mounted = State(initialValue: isOpen)
    }

    var body: some View {
        RevealLayout(fraction: isOpen ? 1 : 0) {
            if isOpen || mounted { content }
        }
        .mask { Rectangle().padding(.horizontal, -24) }
        .animation(reduceMotion ? nil : animation, value: isOpen)
        .opacity(isOpen ? 1 : 0)
        .animation(reduceMotion ? Motion.reduced : animation, value: isOpen)
        .allowsHitTesting(isOpen)
        .accessibilityHidden(!isOpen)
        .task(id: isOpen) {
            if isOpen {
                mounted = true
                return
            }
            try? await Task.sleep(for: .seconds(0.6))
            if !Task.isCancelled { mounted = false }
        }
    }
}

extension View {
    /// appearTransition is the insertion transition for messages, rows,
    /// toasts and tool calls: a short move from edge plus a fade.
    func appearTransition(from edge: Edge = .bottom, distance: CGFloat = 6) -> some View {
        modifier(AppearTransition(edge: edge, distance: distance))
    }

    /// toastTransition rises, scales and fades a toast in from edge.
    func toastTransition(edge: VerticalEdge = .bottom) -> some View {
        modifier(ToastTransition(edge: edge))
    }

    /// staggeredAppear fades and lifts the view in after index × 30 ms,
    /// once on appear and again whenever isVisible turns true.
    ///
    ///	ForEach(rows.indices, id: \.self) { i in Row(rows[i]).staggeredAppear(index: i) }
    func staggeredAppear(index: Int, isVisible: Bool = true) -> some View {
        modifier(StaggeredAppear(index: index, isVisible: isVisible))
    }

    /// pressScale shrinks the view to scale while pressed, on a snappy spring.
    func pressScale(_ isPressed: Bool, scale: CGFloat = 0.97) -> some View {
        modifier(PressScale(isPressed: isPressed, scale: scale))
    }

    /// hoverHighlight fades a muted rounded background in under the
    /// pointer. Pass active to drive it from outside instead.
    func hoverHighlight(radius: CGFloat = Theme.radiusMD, active: Bool? = nil) -> some View {
        modifier(HoverHighlight(radius: radius, active: active))
    }

    /// focusRing animates a 3pt ring in around the view while focused.
    func focusRing(_ isFocused: Bool, radius: CGFloat = Theme.radius) -> some View {
        modifier(FocusRing(isFocused: isFocused, radius: radius))
    }

    /// numericRoll rolls the digits of a Text when value changes.
    ///
    ///	Text("\(tokens) tokens").numericRoll(tokens)
    func numericRoll(_ value: some BinaryInteger, animation: Animation = Motion.snappy) -> some View {
        modifier(NumericRoll(value: Double(value), animation: animation))
    }

    /// numericRoll rolls the digits of a Text when value changes.
    func numericRoll(_ value: some BinaryFloatingPoint, animation: Animation = Motion.snappy) -> some View {
        modifier(NumericRoll(value: Double(value), animation: animation))
    }

    /// selectionPill draws the sliding selection background behind the
    /// selected item; items sharing a namespace slide it between them.
    ///
    ///	Text(tab).selectionPill(tab == selected, in: ns)
    func selectionPill(_ isSelected: Bool, in namespace: Namespace.ID, id: AnyHashable = "selection",
                       radius: CGFloat = Theme.radiusMD) -> some View {
        modifier(SelectionPill(isSelected: isSelected, namespace: namespace, id: id, radius: radius))
    }
}

struct AppearTransition: ViewModifier {
    var edge: Edge
    var distance: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(Motion.insertion(edge: edge, distance: distance, reduceMotion: reduceMotion))
    }
}

struct ToastTransition: ViewModifier {
    var edge: VerticalEdge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(Motion.toast(edge: edge, reduceMotion: reduceMotion))
    }
}

struct StaggeredAppear: ViewModifier {
    var index: Int
    var isVisible: Bool
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = appeared && isVisible
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
            .animation(Motion.resolve(Motion.staggered(index), reduceMotion: reduceMotion), value: shown)
            .onAppear { appeared = true }
    }
}

struct PressScale: ViewModifier {
    var isPressed: Bool
    var scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? scale : 1)
            .opacity(isPressed && reduceMotion ? 0.8 : 1)
            .animation(Motion.snappy, value: isPressed)
    }
}

struct HoverHighlight: ViewModifier {
    var radius: CGFloat
    var active: Bool?
    @State private var hovering = false
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        let on = active ?? hovering
        content
            .background(RoundedRectangle(cornerRadius: radius)
                .fill(theme.muted.opacity(on ? (theme.isDark ? 0.6 : 1) : 0)))
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: on)
    }
}

struct FocusRing: ViewModifier {
    var isFocused: Bool
    var radius: CGFloat
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: radius + 3)
                .strokeBorder(theme.ring.opacity(0.5), lineWidth: 3)
                .padding(-3)
                .scaleEffect(isFocused || reduceMotion ? 1 : 1.04)
                .opacity(isFocused ? 1 : 0)
                .animation(Motion.snappy, value: isFocused)
                .allowsHitTesting(false)
        }
    }
}

struct NumericRoll: ViewModifier {
    var value: Double
    var animation: Animation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .monospacedDigit()
            .contentTransition(reduceMotion ? .opacity : .numericText(value: value))
            .animation(Motion.resolve(animation, reduceMotion: reduceMotion), value: value)
    }
}

struct SelectionPill: ViewModifier {
    var isSelected: Bool
    var namespace: Namespace.ID
    var id: AnyHashable
    var radius: CGFloat
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content.background {
            if isSelected {
                RoundedRectangle(cornerRadius: radius)
                    .fill(theme.isDark ? theme.input.opacity(0.6) : theme.background)
                    .hairline(radius: radius, color: theme.isDark ? theme.input : .clear)
                    .shadow(color: .black.opacity(theme.isDark ? 0 : 0.08), radius: 1.5, y: 1)
                    .matchedGeometryEffect(id: id, in: namespace)
            }
        }
    }
}

/// PressableButtonStyle is a plain button that scales on press, for
/// custom rows and cards: .buttonStyle(.pressable).
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .pressScale(configuration.isPressed, scale: scale)
    }
}

extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

/// PillTabs is a segmented mode switcher whose selection pill slides
/// between options: PillTabs(selection: $mode, options: ["Ask", "Plan", "Act"]).
struct PillTabs<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [Value]
    var title: (Value) -> String
    @Namespace private var namespace
    @Environment(\.theme) private var theme

    init(selection: Binding<Value>, options: [Value], title: @escaping (Value) -> String) {
        _selection = selection
        self.options = options
        self.title = title
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { tab($0) }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.muted))
        .animation(Motion.snappy, value: selection)
        .fixedSize()
    }

    private func tab(_ v: Value) -> some View {
        let on = v == selection
        return Button { withMotion(Motion.snappy) { selection = v } } label: {
            Text(title(v))
                .font(.ui(.sm, .medium))
                .foregroundStyle(on ? theme.foreground : theme.mutedForeground)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .selectionPill(on, in: namespace)
        }
        .buttonStyle(.pressable)
    }
}

extension PillTabs where Value == String {
    init(selection: Binding<String>, options: [String]) {
        self.init(selection: selection, options: options, title: { $0 })
    }
}

/// ActivityStatus is the lifecycle of a step, tool call or upload.
enum ActivityStatus: Hashable {
    case pending, running, success, error

    var systemImage: String {
        switch self {
        case .pending: "circle.dashed"
        case .running: "circle.dotted.circle"
        case .success: "checkmark.circle.fill"
        case .error: "xmark.circle.fill"
        }
    }
}

/// StatusIcon swaps status symbols with a replace effect, pulses (or
/// spins, with spinner) while running, bounces once on success and
/// tweens its color.
///
///	StatusIcon(call.status)
///	StatusIcon(.running, spinner: true)
struct StatusIcon: View {
    var status: ActivityStatus
    var size: CGFloat
    var spinner: Bool
    @State private var successes = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ status: ActivityStatus, size: CGFloat = 13, spinner: Bool = false) {
        self.status = status
        self.size = size
        self.spinner = spinner
    }

    var body: some View {
        ZStack {
            if spinner && status == .running {
                Spinner(size: size + 1).transition(Motion.swap(reduceMotion: reduceMotion))
            } else {
                symbol.transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .frame(width: size + 3, height: size + 3)
        .foregroundStyle(color)
        .animation(Motion.tween, value: status)
        .onChange(of: status) { _, s in
            if s == .success && !reduceMotion { successes += 1 }
        }
        .accessibilityLabel(Text(String(describing: status)))
    }

    private var symbol: some View {
        Image(systemName: status.systemImage)
            .font(.system(size: size, weight: .medium))
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.pulse, options: .repeating, isActive: status == .running && !reduceMotion)
            .symbolEffect(.bounce, options: .speed(1.2), value: successes)
    }

    private var color: Color {
        switch status {
        case .pending, .running: theme.mutedForeground
        case .success: theme.success
        case .error: theme.destructive
        }
    }
}

/// CopyGlyph is the copy icon that morphs into a green check, with one
/// bounce, while copied is true.
struct CopyGlyph: View {
    var copied: Bool
    var size: CGFloat = 11
    @State private var bounces = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: copied ? "checkmark" : "doc.on.doc")
            .font(.system(size: size, weight: .medium))
            .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            .symbolEffect(.bounce, value: bounces)
            .foregroundStyle(copied ? AnyShapeStyle(theme.success) : AnyShapeStyle(.foreground))
            .animation(Motion.snappy, value: copied)
            .onChange(of: copied) { _, c in
                if c && !reduceMotion { bounces += 1 }
            }
    }
}

/// CopyButton copies text to the pasteboard and shows a check for 1.6s.
struct CopyButton: View {
    var text: String
    var variant: ButtonVariant = .ghost
    var size: ButtonSize = .iconXs
    @State private var copied = false

    var body: some View {
        Button(action: copy) { CopyGlyph(copied: copied) }
            .buttonStyle(.shadcn(variant, size: size))
            .help(copied ? "Copied" : "Copy")
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            copied = false
        }
    }
}

// MARK: - Button

enum ButtonVariant { case `default`, secondary, outline, ghost, destructive, link }

enum ButtonSize {
    case xs, sm, `default`, lg, icon, iconSm, iconXs

    var height: CGFloat {
        switch self {
        case .xs, .iconXs: 24
        case .sm, .iconSm: 28
        case .default, .icon: 32
        case .lg: 36
        }
    }

    var isIcon: Bool { self == .icon || self == .iconSm || self == .iconXs }
    var radius: CGFloat { height <= 28 ? Theme.radiusMD : Theme.radius }
    var padding: CGFloat { isIcon ? 0 : (self == .xs ? 8 : 10) }
    var fontSize: CGFloat { height <= 24 ? 12 : (height == 28 ? 12.5 : 13) }
}

/// ShadcnButtonStyle draws shadcn buttons: .buttonStyle(.shadcn(.outline, size: .sm)).
struct ShadcnButtonStyle: ButtonStyle {
    var variant: ButtonVariant = .default
    var size: ButtonSize = .default

    func makeBody(configuration: Configuration) -> some View {
        ShadcnButtonBody(label: configuration.label, isPressed: configuration.isPressed,
                         variant: variant, size: size)
    }
}

extension ButtonStyle where Self == ShadcnButtonStyle {
    static func shadcn(_ variant: ButtonVariant = .default, size: ButtonSize = .default) -> ShadcnButtonStyle {
        ShadcnButtonStyle(variant: variant, size: size)
    }
}

private struct ShadcnButtonBody: View {
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool
    let variant: ButtonVariant
    let size: ButtonSize
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.radius)
        label
            .font(.system(size: size.fontSize, weight: .medium))
            .lineLimit(1)
            .underline(variant == .link && hovering)
            .padding(.horizontal, size.padding)
            .frame(width: size.isIcon ? size.height : nil, height: size.height)
            .foregroundStyle(foreground)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1))
            .contentShape(shape)
            .animation(Motion.hover, value: hovering)
            .animation(Motion.tween, value: isEnabled)
            .focusRing(isFocused && variant != .link, radius: size.radius)
            .pressScale(isPressed && isEnabled)
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch variant {
        case .default: theme.primaryForeground
        case .destructive: theme.destructive
        case .link: theme.primary
        default: theme.foreground
        }
    }

    private var fill: Color {
        let dark = theme.isDark
        switch variant {
        case .default: return theme.primary.opacity(hovering ? 0.8 : 1)
        case .secondary: return hovering ? theme.muted.mix(with: theme.foreground, by: 0.05) : theme.secondary
        case .outline:
            if dark { return Color.white.opacity(hovering ? 0.075 : 0.045) }
            return hovering ? theme.muted : theme.background
        case .ghost: return hovering ? theme.muted.opacity(dark ? 0.5 : 1) : .clear
        case .destructive: return theme.destructive.opacity((dark ? 0.2 : 0.1) + (hovering ? 0.1 : 0))
        case .link: return .clear
        }
    }

    private var stroke: Color {
        guard variant == .outline else { return .clear }
        return theme.isDark ? theme.input : theme.border
    }
}

// MARK: - Badge

enum BadgeVariant { case `default`, secondary, outline, destructive, ghost }

/// Badge is a 20pt capsule label: Badge("go1.25", systemImage: "tag", variant: .outline).
struct Badge: View {
    var text: String
    var systemImage: String?
    var variant: BadgeVariant = .default
    @Environment(\.theme) private var theme

    init(_ text: String, systemImage: String? = nil, variant: BadgeVariant = .default) {
        self.text = text
        self.systemImage = systemImage
        self.variant = variant
    }

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 10, weight: .semibold))
            }
            Text(text)
        }
        .font(.ui(.xs, .medium))
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: 20)
        .foregroundStyle(foreground)
        .contentTransition(.interpolate)
        .background(Capsule().fill(fill))
        .overlay(Capsule().strokeBorder(variant == .outline ? theme.border : .clear, lineWidth: 1))
        .fixedSize()
        .animation(Motion.tween, value: variant)
        .animation(Motion.snappy, value: text)
    }

    private var foreground: Color {
        switch variant {
        case .default: theme.primaryForeground
        case .destructive: theme.destructive
        case .ghost: theme.mutedForeground
        default: theme.foreground
        }
    }

    private var fill: Color {
        switch variant {
        case .default: theme.primary
        case .secondary: theme.secondary
        case .destructive: theme.destructive.opacity(theme.isDark ? 0.2 : 0.1)
        case .outline, .ghost: .clear
        }
    }
}

// MARK: - Card

/// Card is the 12pt rounded container with a hairline ring.
struct Card<Content: View>: View {
    var padding: CGFloat
    var spacing: CGFloat
    let content: Content
    @Environment(\.theme) private var theme

    init(padding: CGFloat = 16, spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
            .hairline(radius: Theme.radiusXL, color: theme.foreground.opacity(0.1))
    }
}

// MARK: - Collapsible

/// Chevron is a chevron.right that rotates 90 degrees when open.
struct Chevron: View {
    var isOpen: Bool
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: size, weight: .semibold))
            .rotationEffect(.degrees(isOpen ? 90 : 0))
            .animation(Motion.smooth, value: isOpen)
    }
}

/// OpenState is the shared open/closed state of the collapsibles: an
/// external binding when one is given, otherwise local state.
struct OpenState: DynamicProperty {
    @State private var local: Bool
    private let external: Binding<Bool>?

    init(defaultOpen: Bool, binding: Binding<Bool>?) {
        _local = State(initialValue: defaultOpen)
        external = binding
    }

    var isOpen: Bool { external?.wrappedValue ?? local }

    func toggle() {
        withMotion(Motion.smooth) {
            if let external { external.wrappedValue.toggle() } else { local.toggle() }
        }
    }
}

/// Collapsible is a trigger row with a trailing rotating chevron that
/// shows content below it. Pass isOpen to control it.
struct Collapsible<Label: View, Content: View>: View {
    private var state: OpenState
    let label: Label
    let content: Content
    @Environment(\.theme) private var theme
    @State private var hovering = false

    init(defaultOpen: Bool = false, isOpen: Binding<Bool>? = nil,
         @ViewBuilder label: () -> Label, @ViewBuilder content: () -> Content) {
        state = OpenState(defaultOpen: defaultOpen, binding: isOpen)
        self.label = label()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: state.toggle) {
                HStack(spacing: 6) {
                    label
                    Chevron(isOpen: state.isOpen)
                }
                .foregroundStyle(hovering ? theme.foreground : theme.mutedForeground)
                .contentShape(Rectangle())
                .animation(Motion.hover, value: hovering)
            }
            .buttonStyle(.pressable)
            .onHover { hovering = $0 }
            HeightCollapse(isOpen: state.isOpen) { content.padding(.top, 8) }
        }
    }
}

// MARK: - Trace

/// TraceStatus marks a step as running (title shimmers), failed, or not started.
/// A nil status means done.
enum TraceStatus: Equatable { case running, error, pending }

extension EnvironmentValues {
    /// traceStatus is the status of the enclosing TraceLine.
    @Entry var traceStatus: TraceStatus? = nil
    /// traceHighlighted is true while the trigger around a TraceLine is hovered.
    @Entry var traceHighlighted: Bool = false
}

struct TraceStatusKey: PreferenceKey {
    static let defaultValue: TraceStatus? = nil
    static func reduce(value: inout TraceStatus?, nextValue: () -> TraceStatus?) {
        value = value ?? nextValue()
    }
}

/// Trace is a vertical list of steps, 8pt apart.
struct Trace<Content: View>: View {
    var spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// TraceLine is one step: icon, title, description, in muted text.
///
///	TraceLine(status: .running) { TraceIcon { Spinner() }; TraceTitle("Running `go test`") }
///	TraceLine("Edited pool.go", systemImage: "pencil", description: "+12 −3")
struct TraceLine<Content: View>: View {
    var status: TraceStatus?
    let content: Content
    @Environment(\.theme) private var theme
    @Environment(\.traceHighlighted) private var highlighted

    init(status: TraceStatus? = nil, @ViewBuilder content: () -> Content) {
        self.status = status
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) { content }
            .font(.ui(.sm))
            .lineLimit(1)
            .foregroundStyle(color)
            .opacity(status == .pending ? 0.6 : 1)
            .environment(\.traceStatus, status)
            .preference(key: TraceStatusKey.self, value: status)
            .animation(Motion.hover, value: highlighted)
            .animation(Motion.tween, value: status)
    }

    private var color: Color {
        if status == .error { return theme.destructive }
        return highlighted ? theme.foreground : theme.mutedForeground
    }
}

/// TraceLineLabel is the content of the string convenience TraceLine.
struct TraceLineLabel: View {
    var title: String
    var systemImage: String?
    var description: String?

    var body: some View {
        if let systemImage { TraceIcon(systemImage) }
        TraceTitle(title)
        if let description { TraceDescription(description) }
    }
}

extension TraceLine where Content == TraceLineLabel {
    init(_ title: String, systemImage: String? = nil, description: String? = nil, status: TraceStatus? = nil) {
        self.init(status: status) {
            TraceLineLabel(title: title, systemImage: systemImage, description: description)
        }
    }
}

/// TraceIcon is a 16pt icon slot. Set trailing for an icon after the title.
struct TraceIcon<Content: View>: View {
    var trailing: Bool
    let content: Content

    init(trailing: Bool = false, @ViewBuilder content: () -> Content) {
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        content
            .font(.system(size: 13))
            .frame(width: 16, height: 16)
            .padding(.leading, trailing ? -4 : 0)
    }
}

extension TraceIcon where Content == Image {
    init(_ systemName: String, trailing: Bool = false) {
        self.init(trailing: trailing) { Image(systemName: systemName) }
    }
}

/// TraceTitle is the step's sentence, truncated, with inline `code`
/// markdown. It shimmers while its line is running.
struct TraceTitle: View {
    var text: AttributedString
    @Environment(\.traceStatus) private var status

    init(_ markdown: String) {
        text = .inlineMarkdown(markdown)
    }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .truncationMode(.tail)
            .shimmer(status == .running)
    }
}

/// TraceDescription is secondary text after the title: a count, duration or diff stat.
struct TraceDescription: View {
    var text: String
    @Environment(\.theme) private var theme

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(theme.mutedForeground.opacity(0.7))
            .fixedSize()
    }
}

/// TraceCollapsible is a TraceLine trigger with a rotating chevron that
/// expands into indented content with a vertical connector.
/// Use defaultOpen, or isOpen for the "open ?? running" pattern.
struct TraceCollapsible<Trigger: View, Content: View>: View {
    private var state: OpenState
    let trigger: Trigger
    let content: Content
    @Environment(\.theme) private var theme
    @State private var hovering = false

    init(defaultOpen: Bool = false, isOpen: Binding<Bool>? = nil,
         @ViewBuilder trigger: () -> Trigger, @ViewBuilder content: () -> Content) {
        state = OpenState(defaultOpen: defaultOpen, binding: isOpen)
        self.trigger = trigger()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: state.toggle) {
                HStack(spacing: 4) {
                    trigger
                    Color.clear.frame(width: 16, height: 16)
                }
                .overlayPreferenceValue(TraceStatusKey.self, alignment: .trailing) { status in
                    TraceIcon { Chevron(isOpen: state.isOpen, size: 10) }
                        .foregroundStyle(chevronColor(status))
                        .animation(Motion.hover, value: hovering)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable)
            .onHover { hovering = $0 }
            .environment(\.traceHighlighted, hovering)
            HeightCollapse(isOpen: state.isOpen) { TraceCollapsibleContent { content } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chevronColor(_ status: TraceStatus?) -> Color {
        if status == .error { return theme.destructive }
        return hovering ? theme.foreground : theme.mutedForeground
    }
}

/// TraceCollapsibleContent is the indented body under a trace trigger,
/// with a 1px connector under the icon's center.
struct TraceCollapsibleContent<Content: View>: View {
    let content: Content
    @Environment(\.theme) private var theme

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .font(.ui(.sm))
            .lineSpacing(3)
            .foregroundStyle(theme.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 16)
            .padding(.trailing, 4)
            .overlay(alignment: .leading) {
                Rectangle().fill(theme.border).frame(width: 1)
            }
            .padding(.leading, 7)
            .padding(.top, 8)
            .padding(.bottom, 4)
    }
}

extension View {
    /// traceHoverable lights up TraceLines inside a link or button on hover.
    func traceHoverable() -> some View { modifier(TraceHover()) }
}

struct TraceHover: ViewModifier {
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .onHover { hovering = $0 }
            .environment(\.traceHighlighted, hovering)
    }
}

// MARK: - Shimmer

extension View {
    /// shimmer sweeps a highlight across text in a 2s loop while active.
    func shimmer(_ active: Bool = true, duration: Double = 2) -> some View {
        modifier(ShimmerModifier(active: active, duration: duration))
    }
}

struct ShimmerModifier: ViewModifier {
    var active: Bool
    var duration: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The overlay fades in and out rather than swapping branches, so the
    // text keeps its identity when a step stops running.
    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    sweep.mask(content).allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: Motion.slow), value: active)
    }

    // With Reduce Motion the highlight breathes in place instead of sweeping.
    private var sweep: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let phase = t.truncatingRemainder(dividingBy: duration) / duration
            if reduceMotion {
                highlight.opacity(0.35 * (1 - cos(phase * 2 * .pi)) / 2)
            } else {
                GeometryReader { g in
                    let band = max(48, g.size.width * 0.4)
                    LinearGradient(colors: [.clear, highlight, .clear],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: band)
                        .offset(x: -band + (g.size.width + band) * easeInOut(phase))
                }
            }
        }
    }

    // easeInOut eases the sweep so it glides rather than ticks across.
    private func easeInOut(_ x: Double) -> Double {
        x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
    }

    // highlight sweeps toward the foreground: lighter on dark, darker on
    // light, so the running text never fades into the background.
    private var highlight: Color {
        scheme == .dark ? Color.white.opacity(0.9) : theme.foreground.opacity(0.9)
    }
}

// MARK: - Spinner

/// Spinner is lucide's loader-2: a three-quarter arc turning once a second
/// (every two seconds with Reduce Motion).
struct Spinner: View {
    var size: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { tl in
            let period = reduceMotion ? 2.0 : 1.0
            let t = tl.date.timeIntervalSinceReferenceDate / period
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(style: StrokeStyle(lineWidth: max(1.25, size / 12), lineCap: .round))
                .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 1) * 360))
                .padding(size * 0.125)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Loading")
    }
}

// MARK: - Kbd

/// Kbd is a keyboard key cap: Kbd("⌘"), Kbd("Esc").
struct Kbd: View {
    var key: String
    @Environment(\.theme) private var theme

    init(_ key: String) { self.key = key }

    var body: some View {
        Text(key)
            .font(.ui(.xs, .medium))
            .foregroundStyle(theme.mutedForeground)
            .padding(.horizontal, 4)
            .frame(minWidth: 20, minHeight: 20)
            .background(RoundedRectangle(cornerRadius: Theme.radiusSM).fill(theme.muted))
            .fixedSize()
    }
}

/// KbdGroup lays out keys 4pt apart: KbdGroup { Kbd("⌘"); Kbd("K") }.
struct KbdGroup<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View { HStack(spacing: 4) { content } }
}

// MARK: - Avatar

/// Avatar is a circle with initials or a symbol: Avatar("RC"), Avatar(systemImage: "sparkles").
struct Avatar: View {
    enum Size { case sm, `default`, lg }

    var initials: String?
    var systemImage: String?
    var size: Size = .default
    var tint: Color?
    @Environment(\.theme) private var theme

    init(_ initials: String, size: Size = .default, tint: Color? = nil) {
        self.initials = initials
        self.size = size
        self.tint = tint
    }

    init(systemImage: String, size: Size = .default, tint: Color? = nil) {
        self.systemImage = systemImage
        self.size = size
        self.tint = tint
    }

    private var diameter: CGFloat {
        switch size {
        case .sm: 24
        case .default: 32
        case .lg: 40
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(tint ?? theme.muted)
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: diameter * 0.42, weight: .medium))
            } else if let initials {
                Text(initials).font(size == .sm ? .ui(.xs, .medium) : .ui(.sm, .medium))
            }
        }
        .foregroundStyle(tint == nil ? theme.mutedForeground : Color.white)
        .frame(width: diameter, height: diameter)
        .overlay(Circle().strokeBorder(theme.border, lineWidth: 1))
    }
}

// MARK: - HoverCard

/// HoverCardContent is the floating card chrome: 256pt wide, popover fill,
/// hairline ring and a soft shadow.
struct HoverCardContent<Content: View>: View {
    var width: CGFloat
    let content: Content
    @Environment(\.theme) private var theme

    init(width: CGFloat = 256, @ViewBuilder content: () -> Content) {
        self.width = width
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .font(.ui(.sm))
            .padding(12)
            .frame(width: width, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.popover))
            .hairline(radius: Theme.radius, color: theme.foreground.opacity(0.1))
            .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.1), radius: 8, y: 4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// hoverCard shows a card below (or above) the view while it is hovered,
    /// or while isPresented is true.
    func hoverCard<C: View>(isPresented: Bool = false, edge: VerticalEdge = .bottom,
                            width: CGFloat = 256, @ViewBuilder content: () -> C) -> some View {
        modifier(HoverCardModifier(pinned: isPresented, edge: edge, width: width, card: content()))
    }
}

struct HoverCardModifier<Card: View>: ViewModifier {
    var pinned: Bool
    var edge: VerticalEdge
    var width: CGFloat
    var card: Card
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shown = pinned || hovering
        content
            .onHover { h in withMotion(Motion.hover) { hovering = h } }
            .overlay(alignment: edge == .bottom ? .bottomLeading : .topLeading) {
                // A zero-height anchor on the trigger's edge; the card hangs off it.
                Color.clear
                    .frame(height: 0)
                    .overlay(alignment: edge == .bottom ? .topLeading : .bottomLeading) {
                        if shown {
                            HoverCardContent(width: width) { card }
                                .padding(edge == .bottom ? .top : .bottom, 6)
                                .fixedSize()
                                .transition(.opacity
                                    .combined(with: .offset(y: edge == .bottom ? -4 : 4))
                                    .combined(with: .scale(scale: 0.98, anchor: edge == .bottom ? .top : .bottom)))
                        }
                    }
            }
            .zIndex(shown ? 10 : 0)
    }
}

// MARK: - Message bubble

enum BubbleVariant { case `default`, secondary, muted, tinted, ghost }

/// MessageBubble is a 12pt rounded bubble: MessageBubble("Fix the flake", variant: .secondary).
/// The string form reads inline markdown.
struct MessageBubble<Content: View>: View {
    var variant: BubbleVariant
    let content: Content
    @Environment(\.theme) private var theme

    init(variant: BubbleVariant = .default, @ViewBuilder content: () -> Content) {
        self.variant = variant
        self.content = content()
    }

    var body: some View {
        content
            .font(.ui(.sm))
            .lineSpacing(3)
            .foregroundStyle(variant == .default ? theme.primaryForeground : theme.foreground)
            .padding(.horizontal, variant == .ghost ? 0 : 12)
            .padding(.vertical, variant == .ghost ? 0 : 8)
            .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(fill))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var fill: Color {
        switch variant {
        case .default: theme.primary
        case .secondary: theme.secondary
        case .muted: theme.muted
        case .tinted: theme.isDark ? Color(hex: 0x2E2E33) : Color(hex: 0xEBEBEE)
        case .ghost: .clear
        }
    }
}

extension MessageBubble where Content == Text {
    init(_ markdown: String, variant: BubbleVariant = .default) {
        self.init(variant: variant) { Text(AttributedString.inlineMarkdown(markdown)) }
    }
}

/// EndAligned proposes a fraction of the width (Bubble's max-w-[80%]) to
/// its child and places it at the trailing edge. Unlike a Spacer, it lets a
/// short bubble keep its natural width and a long one wrap at 80%.
struct EndAligned: Layout {
    var fraction: CGFloat = 0.8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 480
        let h = subviews.map { $0.sizeThatFits(.init(width: w * fraction, height: nil)).height }.max() ?? 0
        return CGSize(width: w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews {
            let s = v.sizeThatFits(.init(width: bounds.width * fraction, height: nil))
            v.place(at: CGPoint(x: bounds.maxX - s.width, y: bounds.minY), proposal: .init(s))
        }
    }
}

/// FlowLayout lays subviews out left to right in rows that wrap, for chip
/// and badge rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            var row = rows[rows.count - 1]
            if !row.indices.isEmpty, row.width + spacing + size.width > width {
                rows.append(Row())
                row = Row()
            }
            row.width += row.indices.isEmpty ? size.width : size.width + spacing
            row.height = max(row.height, size.height)
            row.indices.append(i)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

enum MessageAlign { case start, end }

/// MessageRow places a message at the start (assistant) or end (user),
/// with an optional bottom-aligned avatar and small header.
struct MessageRow<Content: View>: View {
    var align: MessageAlign
    var avatar: Avatar?
    var header: String?
    let content: Content
    @Environment(\.theme) private var theme

    init(align: MessageAlign = .start, avatar: Avatar? = nil, header: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.align = align
        self.avatar = avatar
        self.header = header
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if align == .end { Spacer(minLength: 48) }
            if align == .start, let avatar { avatar }
            VStack(alignment: align == .end ? .trailing : .leading, spacing: 6) {
                if let header {
                    Text(header)
                        .font(.ui(.xs, .medium))
                        .foregroundStyle(theme.mutedForeground)
                        .padding(.horizontal, 12)
                }
                content
            }
            .layoutPriority(1)
            if align == .end, let avatar { avatar }
            if align == .start { Spacer(minLength: 48) }
        }
    }
}

// MARK: - Attachment

enum AttachmentState { case idle, uploading, processing, done, error }

/// AttachmentChip is a file chip: media square, name, detail, optional remove.
struct AttachmentChip: View {
    var name: String
    var detail: String?
    var systemImage: String
    var state: AttachmentState
    var compact: Bool
    var onRemove: (() -> Void)?
    @Environment(\.theme) private var theme

    init(_ name: String, detail: String? = nil, systemImage: String = "doc.text",
         state: AttachmentState = .done, compact: Bool = false, onRemove: (() -> Void)? = nil) {
        self.name = name
        self.detail = detail
        self.systemImage = systemImage
        self.state = state
        self.compact = compact
        self.onRemove = onRemove
    }

    private var busy: Bool { state == .uploading || state == .processing }
    private var failed: Bool { state == .error }

    // State changes swap the spinner and icon, tween the colors and
    // roll the detail; finishing an upload bounces the icon once.
    var body: some View {
        HStack(spacing: compact ? 8 : 10) {
            AttachmentMedia(systemImage: systemImage, state: state)
                .frame(width: compact ? 32 : 40, height: compact ? 32 : 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.ui(compact ? .xs : .sm, .medium))
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .shimmer(busy)
                if let detail {
                    Text(detail)
                        .font(.ui(.xs))
                        .foregroundStyle(failed ? theme.destructive.opacity(0.8) : theme.mutedForeground)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                        .animation(Motion.snappy, value: detail)
                }
            }
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.shadcn(.ghost, size: .iconXs))
                .foregroundStyle(theme.mutedForeground)
            }
        }
        .padding(compact ? 6 : 8)
        .padding(.trailing, 4)
        .background(RoundedRectangle(cornerRadius: Theme.radiusXL).fill(theme.card))
        .hairline(radius: Theme.radiusXL,
                  color: failed ? theme.destructive.opacity(0.3) : theme.border,
                  dashed: state == .idle)
        .fixedSize(horizontal: false, vertical: true)
        .animation(Motion.tween, value: state)
    }
}

/// AttachmentMedia is the chip's media square: a spinner while busy,
/// otherwise the file icon (or a warning when failed).
struct AttachmentMedia: View {
    var systemImage: String
    var state: AttachmentState
    @State private var finished = 0
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var busy: Bool { state == .uploading || state == .processing }
    private var failed: Bool { state == .error }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.radius)
                .fill(failed ? theme.destructive.opacity(0.1) : theme.muted)
            if busy {
                Spinner(size: 15).transition(Motion.swap(reduceMotion: reduceMotion))
            } else {
                Image(systemName: failed ? "exclamationmark.triangle" : systemImage)
                    .font(.system(size: 13))
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: finished)
                    .transition(Motion.swap(reduceMotion: reduceMotion))
            }
        }
        .foregroundStyle(failed ? theme.destructive : theme.foreground)
        .animation(Motion.tween, value: state)
        .onChange(of: state) { old, new in
            let wasBusy = old == .uploading || old == .processing
            if wasBusy && new == .done && !reduceMotion { finished += 1 }
        }
    }
}

// MARK: - Code block

enum CodeLanguage: String {
    case go, swift, shell, json, typescript, diff, plain

    /// init(name:) maps a fence tag such as "sh", "ts" or "tsx".
    init(name: String) {
        switch name.lowercased() {
        case "go", "golang": self = .go
        case "swift": self = .swift
        case "sh", "bash", "zsh", "shell", "console", "terminal": self = .shell
        case "json", "jsonc": self = .json
        case "ts", "tsx", "typescript", "js", "jsx", "javascript": self = .typescript
        case "diff", "patch": self = .diff
        default: self = .plain
        }
    }
}

enum CodeTokenKind { case plain, keyword, string, comment, number, function, type, property, prompt, added, removed, meta }

struct CodeToken: Equatable {
    var text: String
    var kind: CodeTokenKind
}

/// SyntaxHighlighter is a small single-line scanner for Go, Swift, shell,
/// JSON, TypeScript and diffs, colored with GitHub's light and dark palettes.
enum SyntaxHighlighter {
    /// highlight returns code as one colored AttributedString.
    static func highlight(_ code: String, language: CodeLanguage, theme: Theme) -> AttributedString {
        var out = AttributedString()
        for (i, line) in tokenizeLines(code, language: language).enumerated() {
            if i > 0 { out.append(AttributedString("\n")) }
            out.append(attributed(line, theme: theme))
        }
        return out
    }

    /// tokenizeLines tokenizes each line of code. In shell code that has
    /// "$ " prompts, lines without one are output and stay plain.
    static func tokenizeLines(_ code: String, language: CodeLanguage) -> [[CodeToken]] {
        let lines = code.components(separatedBy: "\n")
        let prompted = language == .shell && lines.contains { $0.hasPrefix("$ ") }
        return lines.map { line in
            if prompted && !line.hasPrefix("$ ") { return [CodeToken(text: line, kind: .plain)] }
            return tokenize(line, language: language)
        }
    }

    /// attributed colors one line of tokens.
    static func attributed(_ tokens: [CodeToken], theme: Theme) -> AttributedString {
        var out = AttributedString()
        for t in tokens {
            var a = AttributedString(t.text)
            a[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = color(t.kind, theme: theme)
            out.append(a)
        }
        return out
    }

    static func color(_ kind: CodeTokenKind, theme: Theme) -> Color {
        let d = theme.isDark
        switch kind {
        case .plain: return theme.foreground
        case .keyword: return Color(hex: d ? 0xFF7B72 : 0xCF222E)
        case .string: return Color(hex: d ? 0xA5D6FF : 0x0A3069)
        case .comment: return Color(hex: d ? 0x8B949E : 0x6E7781)
        case .number, .property: return Color(hex: d ? 0x79C0FF : 0x0550AE)
        case .function: return Color(hex: d ? 0xD2A8FF : 0x8250DF)
        case .type: return Color(hex: d ? 0xFFA657 : 0x953800)
        case .prompt, .meta: return theme.mutedForeground
        case .added: return theme.success
        case .removed: return theme.destructive
        }
    }

    private static let keywords: [CodeLanguage: Set<String>] = [
        .go: ["break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough",
              "for", "func", "go", "goto", "if", "import", "interface", "map", "package", "range",
              "return", "select", "struct", "switch", "type", "var", "nil", "true", "false", "iota"],
        .swift: ["let", "var", "func", "struct", "class", "enum", "protocol", "extension", "import",
                 "return", "if", "else", "guard", "switch", "case", "default", "for", "in", "while",
                 "do", "try", "catch", "throw", "throws", "async", "await", "some", "any", "self",
                 "Self", "init", "nil", "true", "false", "private", "public", "internal", "static",
                 "where", "inout", "defer"],
        .typescript: ["const", "let", "var", "function", "return", "if", "else", "for", "while",
                      "import", "from", "export", "default", "async", "await", "new", "class",
                      "interface", "type", "extends", "implements", "true", "false", "null",
                      "undefined", "typeof", "as", "of", "in", "throw", "try", "catch"],
        .json: ["true", "false", "null"],
        .shell: ["if", "then", "else", "fi", "for", "do", "done", "while", "case", "esac", "export", "in"],
    ]

    private static let builtinTypes: Set<String> = [
        "string", "int", "int64", "int32", "uint", "uint64", "float64", "bool", "byte", "rune",
        "error", "any", "number", "boolean", "void",
    ]

    /// tokenize splits one line into colored tokens.
    static func tokenize(_ line: String, language: CodeLanguage) -> [CodeToken] {
        switch language {
        case .plain: return [CodeToken(text: line, kind: .plain)]
        case .diff: return [CodeToken(text: line, kind: diffKind(line))]
        default: break
        }
        let c = Array(line)
        let n = c.count
        let kw = keywords[language] ?? []
        var out: [CodeToken] = []
        var i = 0
        var commandPos = language == .shell

        func push(_ s: String, _ k: CodeTokenKind) {
            if let last = out.last, last.kind == k {
                out[out.count - 1].text += s
            } else {
                out.append(CodeToken(text: s, kind: k))
            }
        }
        func nextNonSpace(_ j: Int) -> Character? {
            var j = j
            while j < n, c[j] == " " { j += 1 }
            return j < n ? c[j] : nil
        }

        if language == .shell, line.hasPrefix("$ ") {
            push("$ ", .prompt)
            i = 2
        }
        while i < n {
            let ch = c[i]
            let rest = n - i
            // Comments.
            if language == .shell, ch == "#", i == 0 || c[i - 1] == " " {
                push(String(c[i...]), .comment)
                break
            }
            if language != .shell, language != .json, ch == "/", rest > 1, c[i + 1] == "/" {
                push(String(c[i...]), .comment)
                break
            }
            if language != .shell, ch == "/", rest > 1, c[i + 1] == "*" {
                var j = i + 2
                while j < n - 1, !(c[j] == "*" && c[j + 1] == "/") { j += 1 }
                j = min(n, j + 2)
                push(String(c[i..<j]), .comment)
                i = j
                continue
            }
            // Strings.
            if ch == "\"" || ch == "'" || ch == "`" {
                var j = i + 1
                while j < n, c[j] != ch {
                    if c[j] == "\\", ch != "`" { j += 1 }
                    j += 1
                }
                j = min(n, j + 1)
                let kind: CodeTokenKind = language == .json && nextNonSpace(j) == ":" ? .property : .string
                push(String(c[i..<j]), kind)
                i = j
                commandPos = false
                continue
            }
            // Shell flags, variables and operators.
            if language == .shell {
                if ch == "-", i == 0 || c[i - 1] == " " {
                    var j = i
                    while j < n, c[j] != " " { j += 1 }
                    push(String(c[i..<j]), .number)
                    i = j
                    continue
                }
                if ch == "$", rest > 1, c[i + 1].isLetter || c[i + 1] == "{" || c[i + 1] == "(" {
                    var j = i + 1
                    while j < n, c[j].isLetter || c[j].isNumber || "_{}".contains(c[j]) { j += 1 }
                    push(String(c[i..<j]), .type)
                    i = j
                    continue
                }
                if "|&;".contains(ch) {
                    push(String(ch), .keyword)
                    commandPos = true
                    i += 1
                    continue
                }
                if ch != " " {
                    var j = i
                    while j < n, c[j] != " ", !"|&;\"'".contains(c[j]) { j += 1 }
                    let word = String(c[i..<j])
                    let kind: CodeTokenKind = kw.contains(word) ? .keyword : (commandPos ? .function : .plain)
                    if !kw.contains(word) { commandPos = false }
                    push(word, kind)
                    i = j
                    continue
                }
            }
            // Numbers.
            if ch.isNumber {
                var j = i
                while j < n, c[j].isHexDigit || "._xXoObB".contains(c[j]) { j += 1 }
                push(String(c[i..<j]), .number)
                i = j
                continue
            }
            // Identifiers and Swift attributes.
            if ch.isLetter || ch == "_" || (ch == "@" && language == .swift) {
                var j = i + 1
                while j < n, c[j].isLetter || c[j].isNumber || c[j] == "_" { j += 1 }
                let word = String(c[i..<j])
                let prev: Character? = i > 0 ? c[i - 1] : nil
                let kind: CodeTokenKind
                if word.hasPrefix("@") || kw.contains(word) {
                    kind = .keyword
                } else if nextNonSpace(j) == "(" && !(word.first?.isUppercase ?? false) {
                    kind = .function
                } else if builtinTypes.contains(word) || (word.first?.isUppercase ?? false) {
                    kind = .type
                } else if prev == "." {
                    kind = .property
                } else {
                    kind = .plain
                }
                push(word, kind)
                i = j
                continue
            }
            push(String(ch), .plain)
            i += 1
        }
        return out
    }

    private static func diffKind(_ line: String) -> CodeTokenKind {
        if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("@@") { return .meta }
        if line.hasPrefix("+") { return .added }
        if line.hasPrefix("-") { return .removed }
        return .plain
    }
}

enum CodeBlockVariant { case `default`, destructive }
enum CodeBlockSize { case `default`, sm }

/// CodeBlock is a bordered monospaced block with an optional header
/// (title, icon, copy button), line numbers and syntax highlighting.
/// Without a title the copy button appears on hover.
///
///	CodeBlock(src, language: .go, title: "internal/pool/pool.go", lineNumbers: true)
///	CodeBlock("$ go test ./...\nok  example.com/pool 0.412s", language: .shell, size: .sm)
struct CodeBlock: View {
    var code: String
    var language: CodeLanguage
    var title: String?
    var systemImage: String?
    var lineNumbers: Bool
    var size: CodeBlockSize
    var variant: CodeBlockVariant
    var wrap: Bool
    private let lines: [[CodeToken]]
    @Environment(\.theme) private var theme
    @State private var hovering = false

    init(_ code: String, language: CodeLanguage = .plain, title: String? = nil,
         systemImage: String? = nil, lineNumbers: Bool = false, size: CodeBlockSize = .default,
         variant: CodeBlockVariant = .default, wrap: Bool = false) {
        self.code = code
        self.language = language
        self.title = title
        self.systemImage = systemImage
        self.lineNumbers = lineNumbers
        self.size = size
        self.variant = variant
        self.wrap = wrap || language == .diff
        lines = SyntaxHighlighter.tokenizeLines(code, language: language)
    }

    private var pad: CGFloat { size == .sm ? 10 : 12 }
    private var destructive: Bool { variant == .destructive }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title { header(title) }
            codeBody
                .padding(.top, title == nil ? pad : pad - 4)
                .padding(.bottom, pad)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius)
            .fill(theme.isDark && !destructive ? Color.white.opacity(0.045) : .clear))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .hairline(radius: Theme.radius,
                  color: destructive ? theme.destructive.opacity(theme.isDark ? 0.4 : 0.3) : theme.input)
        .overlay(alignment: .topTrailing) {
            if title == nil {
                copyButton
                    .padding(size == .sm ? 6 : 8)
                    .opacity(hovering ? 1 : 0)
            }
        }
        .onHover { h in withMotion(Motion.hover) { hovering = h } }
    }

    private func header(_ title: String) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 12))
                }
                Text(title)
                    .font(.ui(size == .sm ? .xs : .sm, .medium))
                    .foregroundStyle(destructive ? theme.destructive : theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            copyButton.padding(.vertical, -4).padding(.trailing, -6)
        }
        .foregroundStyle(destructive ? theme.destructive : theme.mutedForeground)
        .padding(.horizontal, pad)
        .padding(.top, pad)
    }

    private var copyButton: some View {
        CopyButton(text: code, variant: title == nil ? .outline : .ghost)
            .foregroundStyle(theme.mutedForeground)
    }

    @ViewBuilder private var codeBody: some View {
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { i in row(i) }
        }
        if wrap {
            rows
        } else {
            ScrollView(.horizontal, showsIndicators: false) { rows }
        }
    }

    private func row(_ i: Int) -> some View {
        let tokens = lines[i]
        let kind = tokens.first?.kind
        let text = tokens.isEmpty || (tokens.count == 1 && tokens[0].text.isEmpty)
            ? AttributedString(" ")
            : SyntaxHighlighter.attributed(tokens, theme: theme)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            if lineNumbers {
                Text("\(i + 1)")
                    .foregroundStyle(theme.mutedForeground)
                    .frame(minWidth: 18, alignment: .trailing)
            }
            Text(text)
                .foregroundStyle(destructive ? theme.destructive : theme.foreground)
                .fixedSize(horizontal: !wrap, vertical: true)
        }
        .font(.code(size == .sm ? .xs : .sm))
        .padding(.vertical, size == .sm ? 2 : 2.5)
        .padding(.horizontal, pad)
        .frame(maxWidth: wrap ? .infinity : nil, alignment: .leading)
        .background(rowFill(kind))
    }

    private func rowFill(_ kind: CodeTokenKind?) -> Color {
        guard language == .diff else { return .clear }
        switch kind {
        case .added: return theme.success.opacity(0.1)
        case .removed: return theme.destructive.opacity(0.1)
        default: return .clear
        }
    }
}

// MARK: - Preview

private let poolSource = """
// Get returns a buffer from the pool, allocating one if empty.
func (p *Pool) Get() *bytes.Buffer {
\tif b, ok := p.free.Load().(*bytes.Buffer); ok {
\t\treturn b
\t}
\treturn bytes.NewBuffer(make([]byte, 0, 4096))
}
"""

private struct ButtonsSection: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("Run tests") {}.buttonStyle(.shadcn())
                Button("Branch") {}.buttonStyle(.shadcn(.secondary))
                Button {} label: { Label("Review diff", systemImage: "doc.text.magnifyingglass") }
                    .buttonStyle(.shadcn(.outline))
            }
            HStack(spacing: 8) {
                Button("Cancel") {}.buttonStyle(.shadcn(.ghost))
                Button("Revert") {}.buttonStyle(.shadcn(.destructive))
                Button("Approve") {}.buttonStyle(.shadcn(.outline, size: .sm))
                Button {} label: { Image(systemName: "arrow.up") }.buttonStyle(.shadcn(size: .icon))
                Button {} label: { Image(systemName: "paperclip") }.buttonStyle(.shadcn(.ghost, size: .iconSm))
            }
        }
    }
}

private struct BadgesSection: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Badge("go1.25")
                Badge("internal/pool", variant: .secondary)
                Badge("race", systemImage: "bolt", variant: .outline)
                Badge("2 failing", variant: .destructive)
            }
            HStack(spacing: 10) {
                Avatar("RC").hoverCard { ReviewerCard() }
                Avatar(systemImage: "sparkles")
                Avatar("AL", size: .sm)
                Spacer(minLength: 0)
                Text("Send").foregroundStyle(theme.mutedForeground).font(.ui(.xs))
                KbdGroup { Kbd("⌘"); Kbd("↩") }
            }
        }
    }
}

private struct ReviewerCard: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Avatar("RC")
            VStack(alignment: .leading, spacing: 3) {
                Text("@rsc").font(.ui(.sm, .semibold))
                Text("Reviewing internal/pool")
                    .font(.ui(.xs))
                    .foregroundStyle(theme.mutedForeground)
            }
        }
    }
}

private struct ReviewerRow: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text("@rsc")
                .font(.ui(.sm, .medium))
                .underline(pattern: .dot)
                .hoverCard(isPresented: true) { ReviewerCard() }
            Text("was requested to review").foregroundStyle(theme.mutedForeground)
        }
    }
}

private struct StatusSection: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Spinner().foregroundStyle(theme.mutedForeground)
                Text("Thinking about the race in pool.go…")
                    .foregroundStyle(theme.mutedForeground)
                    .shimmer()
            }
            Collapsible {
                Text("Show 3 more files").font(.ui(.sm, .medium))
            } content: {
                Text("pool.go, pool_test.go, doc.go").foregroundStyle(theme.mutedForeground)
            }
            AttachmentChip("pool_test.go", detail: "Go · 4.2 KB", systemImage: "doc.text", onRemove: {})
            AttachmentChip("trace.out", detail: "Uploading · 61%", systemImage: "waveform.path",
                           state: .uploading, compact: true)
        }
    }
}

private struct MessagesSection: View {
    var body: some View {
        Card(padding: 12, spacing: 10) {
            MessageRow(align: .end) {
                MessageBubble("Why does `TestPoolGet` flake?", variant: .secondary)
            }
            MessageRow(avatar: Avatar(systemImage: "sparkles", size: .sm)) {
                MessageBubble("A data race on `p.free`. Switching to `atomic.Pointer`.", variant: .muted)
            }
        }
    }
}

private struct TraceSection: View {
    var body: some View {
        Trace {
            TraceLine("Searched for `p.free`", systemImage: "magnifyingglass", description: "8 results")
            TraceCollapsible(defaultOpen: true) {
                TraceLine("Ran `go test ./internal/pool`", systemImage: "terminal", description: "1.2s")
            } content: {
                CodeBlock("$ go test ./internal/pool\nok  \texample.com/cache/internal/pool\t1.204s",
                          language: .shell, size: .sm)
            }
            TraceLine("Edited internal/pool/pool.go", systemImage: "pencil", description: "+12 −3")
            TraceLine("Failed to run `go vet ./...`", systemImage: "exclamationmark.circle", status: .error)
            TraceLine(status: .running) {
                TraceIcon { Spinner(size: 14) }
                TraceTitle("Running `go test -race ./...`")
            }
            TraceLine("Commit the fix", systemImage: "circle.dashed", status: .pending)
        }
    }
}

private struct PrimitivesGallery: View {
    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                ButtonsSection()
                BadgesSection().zIndex(1)
                StatusSection()
                MessagesSection()
            }
            .frame(width: 288)
            VStack(alignment: .leading, spacing: 16) {
                TraceSection()
                CodeBlock(poolSource, language: .go, title: "internal/pool/pool.go",
                          systemImage: "doc.text", lineNumbers: true, size: .sm)
                ReviewerRow()
            }
            .frame(width: 288)
        }
    }
}

#Preview("Primitives") {
    PrimitivesGallery()
        .previewSurface(height: 520)
}

// MARK: - Motion preview

/// MotionDemo advances a step every period seconds from when it appears,
/// so frame captures land on known states and transitions.
private struct MotionDemo: View {
    static let period = 1.2
    @State private var start = Date.now

    var body: some View {
        TimelineView(.periodic(from: start, by: Self.period)) { tl in
            MotionBoard(step: max(0, Int((tl.date.timeIntervalSince(start) / Self.period).rounded())))
        }
    }
}

private struct MotionBoard: View {
    var step: Int

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 16) {
                MotionSection("Press · hover · focus") { MotionInteractions(step: step) }
                MotionSection("Selection") {
                    PillTabs(selection: .constant(["Ask", "Plan", "Act"][step % 3]),
                             options: ["Ask", "Plan", "Act"])
                }
                MotionSection("Status") { MotionStatusRow(step: step) }
                MotionSection("Numbers") { MotionNumbers(step: step) }
                MotionSection("Copy · badge · attachment") { MotionStates(step: step) }
            }
            .frame(width: 288, alignment: .leading)
            VStack(alignment: .leading, spacing: 16) {
                MotionSection("Expand") { MotionExpand(step: step) }
                MotionSection("Staggered insert") { MotionStagger(visible: step % 4 != 3) }
                Spacer(minLength: 0)
                MotionToastSlot(shown: step % 4 == 1 || step % 4 == 2)
            }
            .frame(width: 288, alignment: .leading)
        }
    }
}

private struct MotionSection<Content: View>: View {
    var title: String
    let content: Content
    @Environment(\.theme) private var theme

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.ui(.xs, .medium))
                .tracking(0.4)
                .foregroundStyle(theme.mutedForeground.opacity(0.8))
            content
        }
    }
}

/// MotionKey is a button face driven by explicit flags, since offscreen
/// renders have no pointer.
private struct MotionKey: View {
    var title: String
    var pressed = false
    var hovered = false
    var focused = false
    @Environment(\.theme) private var theme

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 32)
            .hoverHighlight(radius: Theme.radius, active: hovered || pressed)
            .hairline(radius: Theme.radius, color: theme.input)
            .focusRing(focused)
            .pressScale(pressed)
    }
}

private struct MotionInteractions: View {
    var step: Int

    var body: some View {
        HStack(spacing: 10) {
            MotionKey(title: "Press", pressed: step % 2 == 1)
            MotionKey(title: "Hover", hovered: step % 2 == 1)
            MotionKey(title: "Focus", focused: step % 2 == 1)
        }
    }
}

private struct MotionStatusRow: View {
    var step: Int
    private static let cycle: [ActivityStatus] = [.pending, .running, .success, .running, .error]

    var body: some View {
        let status = Self.cycle[step % Self.cycle.count]
        HStack(spacing: 10) {
            StatusIcon(status, size: 15)
            StatusIcon(status, size: 15, spinner: true)
            TraceLine(status: status == .running ? .running : (status == .error ? .error : nil)) {
                TraceTitle(statusTitle(status))
            }
        }
    }

    private func statusTitle(_ s: ActivityStatus) -> String {
        switch s {
        case .pending: "Queued `go test`"
        case .running: "Running `go test ./...`"
        case .success: "Passed 42 tests"
        case .error: "2 tests failed"
        }
    }
}

private struct MotionNumbers: View {
    var step: Int
    @Environment(\.theme) private var theme

    var body: some View {
        let tokens = 12_480 + step * 1_337
        let cost = 0.42 + Double(step) * 0.07
        HStack(spacing: 12) {
            Text("\(tokens.formatted()) tokens").numericRoll(tokens)
            Text(cost, format: .currency(code: "USD")).numericRoll(cost)
            HStack(spacing: 4) {
                Text("+\(12 + step * 3)").foregroundStyle(theme.success).numericRoll(12 + step * 3)
                Text("−\(3 + step)").foregroundStyle(theme.destructive).numericRoll(3 + step)
            }
        }
        .font(.ui(.sm, .medium))
    }
}

private struct MotionStates: View {
    var step: Int
    @Environment(\.theme) private var theme
    private static let badges: [(String, BadgeVariant)] = [
        ("queued", .secondary), ("running", .outline), ("passed", .default), ("failed", .destructive),
    ]
    private static let uploads: [(AttachmentState, String)] = [
        (.uploading, "Uploading · 24%"), (.uploading, "Uploading · 61%"),
        (.processing, "Processing"), (.done, "Go · 4.2 KB"),
    ]

    var body: some View {
        let badge = Self.badges[step % Self.badges.count]
        let upload = Self.uploads[step % Self.uploads.count]
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CopyGlyph(copied: step % 3 == 1)
                    .foregroundStyle(theme.mutedForeground)
                    .frame(width: 24, height: 24)
                    .hairline(radius: Theme.radiusMD, color: theme.input)
                Badge(badge.0, variant: badge.1)
            }
            AttachmentChip("pool_test.go", detail: upload.1, state: upload.0, compact: true)
        }
    }
}

private struct MotionExpand: View {
    var step: Int
    @State private var open = false

    var body: some View {
        TraceCollapsible(isOpen: $open) {
            TraceLine("Ran `go test ./internal/pool`", systemImage: "terminal", description: "1.2s")
        } content: {
            CodeBlock("$ go test ./internal/pool\nok   internal/pool  1.204s",
                      language: .shell, size: .sm)
        }
        .onChange(of: step, initial: true) { open = step % 2 == 1 }
    }
}

private struct MotionStagger: View {
    var visible: Bool
    private static let rows = [
        ("Searched for `p.free`", "magnifyingglass"),
        ("Read internal/pool/pool.go", "doc.text"),
        ("Edited internal/pool/pool.go", "pencil"),
        ("Ran `go vet ./...`", "terminal"),
    ]

    var body: some View {
        Trace {
            ForEach(Self.rows.indices, id: \.self) { i in
                TraceLine(Self.rows[i].0, systemImage: Self.rows[i].1)
                    .staggeredAppear(index: i, isVisible: visible)
            }
        }
    }
}

private struct MotionToastSlot: View {
    var shown: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.frame(height: 52)
            if shown {
                HStack(spacing: 8) {
                    StatusIcon(.success, size: 14)
                    Text("Committed `a1b2c3d` to main").font(.ui(.sm, .medium))
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.popover))
                .hairline(radius: Theme.radius, color: theme.foreground.opacity(0.1))
                .shadow(color: .black.opacity(theme.isDark ? 0.4 : 0.1), radius: 8, y: 4)
                .toastTransition()
            }
        }
        .animation(Motion.gentle, value: shown)
    }
}

#Preview("Motion") {
    MotionDemo()
        .previewSurface(height: 520)
}
