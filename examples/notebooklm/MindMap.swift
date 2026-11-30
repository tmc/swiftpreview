// MindMap draws a generated mind map as a horizontal tree with
// collapsible branches, zoom, and "ask about this topic".

import SwiftUI

/// MindMapView draws root as a left-to-right tree. Nodes whose IDs are in
/// collapsed hide their children; selected shows the ask action for that
/// node. While state is creating, it shows generation progress instead.
struct MindMapView: View {
    var root: MindNode
    var title = "Mind Map"
    var state: ArtifactState = .ready
    var onAsk: (MindNode) -> Void = { _ in }

    @State private var collapsed: Set<String>
    @State private var selected: String?
    @State private var zoom: Double

    init(root: MindNode, title: String = "Mind Map", state: ArtifactState = .ready,
         collapsed: Set<String> = [], selected: String? = nil, zoom: Double = 1,
         onAsk: @escaping (MindNode) -> Void = { _ in }) {
        self.root = root
        self.title = title
        self.state = state
        self.onAsk = onAsk
        _collapsed = State(initialValue: collapsed)
        _selected = State(initialValue: selected)
        _zoom = State(initialValue: zoom)
    }

    var body: some View {
        VStack(spacing: 0) {
            mapHeader
            Divider()
            Group {
                switch state {
                case .creating(let progress, let stage):
                    MindMapGenerating(progress: progress, stage: stage)
                case .failed(let message):
                    FailureView(failure: Failure(title: "Couldn't create mind map", message: message))
                case .ready, .suggested:
                    canvas
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }

    private var mapHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: ArtifactType.mindMap.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.teal)
                .frame(width: 30, height: 30)
                .background(Color.teal.opacity(0.14), in: .rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                Text(state.isCreating ? "Generating" : "Based on 6 sources · click a topic to ask about it")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Group {
                Button("Expand All") { collapsed = [] }
                    .help("Show every topic")
                Button("Collapse All") { collapsed = Set(root.children.map(\.id)) }
                    .help("Show only the main branches")
                Button {} label: { Image(systemName: "arrow.down.circle") }
                    .buttonStyle(.borderless)
                    .help("Download as PNG")
            }
            .disabled(state != .ready)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var canvas: some View {
        let layout = MindMapLayout(root: root, collapsed: collapsed)
        return ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for n in layout.nodes {
                        guard let p = n.parent, let parent = layout.nodes.first(where: { $0.node.id == p }) else { continue }
                        let a = CGPoint(x: parent.frame.maxX + (parent.hasChildren ? 10 : 0), y: parent.frame.midY)
                        let b = CGPoint(x: n.frame.minX, y: n.frame.midY)
                        var path = Path()
                        path.move(to: a)
                        let mx = (a.x + b.x) / 2
                        path.addCurve(to: b, control1: CGPoint(x: mx, y: a.y), control2: CGPoint(x: mx, y: b.y))
                        ctx.stroke(path, with: .color(n.tint.opacity(0.55)), lineWidth: 1.5)
                    }
                }
                ForEach(layout.nodes, id: \.node.id) { n in
                    MindMapNodeView(item: n, collapsed: collapsed.contains(n.node.id), selected: selected == n.node.id) {
                        selected = selected == n.node.id ? nil : n.node.id
                    } toggle: {
                        if collapsed.contains(n.node.id) { collapsed.remove(n.node.id) } else { collapsed.insert(n.node.id) }
                    }
                    .position(x: n.frame.midX, y: n.frame.midY)
                }
                if let sel = selected, let n = layout.nodes.first(where: { $0.node.id == sel }) {
                    MindMapAskCard(node: n.node, tint: n.tint) { onAsk(n.node) } dismiss: { selected = nil }
                        .offset(x: max(0, n.frame.maxX - 260), y: n.frame.maxY + 8)
                }
            }
            .frame(width: layout.size.width, height: layout.size.height + (selected == nil ? 0 : 90), alignment: .topLeading)
            .scaleEffect(zoom, anchor: .topLeading)
            .frame(width: layout.size.width * zoom, height: (layout.size.height + (selected == nil ? 0 : 90)) * zoom,
                   alignment: .topLeading)
            .padding(24)
        }
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.35))
        .overlay(alignment: .bottomTrailing) { zoomControls }
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            Button { zoom = max(0.5, zoom - 0.25) } label: { Image(systemName: "minus").frame(width: 26, height: 24) }
                .keyboardShortcut("-", modifiers: .command)
                .help("Zoom out")
            Text("\(Int(zoom * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42)
            Button { zoom = min(2, zoom + 0.25) } label: { Image(systemName: "plus").frame(width: 26, height: 24) }
                .keyboardShortcut("+", modifiers: .command)
                .help("Zoom in")
            Divider().frame(height: 16)
            Button { zoom = 1 } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass").frame(width: 28, height: 24) }
                .keyboardShortcut("0", modifiers: .command)
                .help("Actual size")
        }
        .buttonStyle(.borderless)
        .padding(4)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
        .padding(12)
    }
}

/// MindMapPlaced is a node with its computed frame.
private struct MindMapPlaced {
    var node: MindNode
    var parent: String?
    var depth: Int
    var frame: CGRect
    var tint: Color
    var hasChildren: Bool
}

/// MindMapLayout places visible nodes: leaves on successive rows, each
/// parent centered on its children.
private struct MindMapLayout {
    var nodes: [MindMapPlaced] = []
    var size: CGSize = .zero

    static let rowHeight: CGFloat = 44
    static let nodeHeight: CGFloat = 30
    static let columnGap: CGFloat = 56
    static let tints: [Color] = [.blue, .purple, .green, .orange, .pink, .teal]

    init(root: MindNode, collapsed: Set<String>) {
        var nextY: CGFloat = 0
        var widths: [Int: CGFloat] = [:]
        Self.measure(root, depth: 0, into: &widths)
        var xs: [Int: CGFloat] = [0: 0]
        for d in 1...max(1, widths.keys.max() ?? 1) {
            xs[d] = (xs[d - 1] ?? 0) + (widths[d - 1] ?? 0) + Self.columnGap
        }
        _ = place(root, parent: nil, depth: 0, tint: .teal, collapsed: collapsed, xs: xs, widths: widths, nextY: &nextY)
        let maxX = nodes.map { $0.frame.maxX + ($0.hasChildren ? 20 : 0) }.max() ?? 0
        size = CGSize(width: maxX, height: max(nextY, Self.rowHeight) + 36)
    }

    /// width estimates a capsule width for title.
    static func width(_ title: String, depth: Int) -> CGFloat {
        CGFloat(title.count) * (depth == 0 ? 8.2 : 7.2) + 32
    }

    private static func measure(_ n: MindNode, depth: Int, into widths: inout [Int: CGFloat]) {
        widths[depth] = max(widths[depth] ?? 0, width(n.title, depth: depth))
        for c in n.children { measure(c, depth: depth + 1, into: &widths) }
    }

    private mutating func place(_ n: MindNode, parent: String?, depth: Int, tint: Color, collapsed: Set<String>,
                                xs: [Int: CGFloat], widths: [Int: CGFloat], nextY: inout CGFloat) -> CGFloat {
        let visible = collapsed.contains(n.id) ? [] : n.children
        var y: CGFloat
        let insertAt = nodes.count
        if visible.isEmpty {
            y = nextY + Self.rowHeight / 2
            nextY += Self.rowHeight
        } else {
            var ys: [CGFloat] = []
            for (i, c) in visible.enumerated() {
                let t = depth == 0 ? Self.tints[i % Self.tints.count] : tint
                ys.append(place(c, parent: n.id, depth: depth + 1, tint: t, collapsed: collapsed, xs: xs, widths: widths, nextY: &nextY))
            }
            y = ((ys.first ?? 0) + (ys.last ?? 0)) / 2
        }
        let w = Self.width(n.title, depth: depth)
        let frame = CGRect(x: xs[depth] ?? 0, y: y - Self.nodeHeight / 2, width: w, height: Self.nodeHeight)
        nodes.insert(MindMapPlaced(node: n, parent: parent, depth: depth, frame: frame, tint: tint,
                                   hasChildren: !n.children.isEmpty), at: insertAt)
        return y
    }
}

private struct MindMapNodeView: View {
    var item: MindMapPlaced
    var collapsed: Bool
    var selected: Bool
    var select: () -> Void
    var toggle: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Capsule().fill(background)
                MindMapOutline(color: selected ? Color.accentColor : item.tint.opacity(0.45), lineWidth: selected ? 2 : 1)
                Text(item.node.title)
                    .font(item.depth == 0 ? .callout.weight(.semibold) : .callout)
                    .foregroundStyle(item.depth == 0 ? Color.white : Color.primary)
                    .lineLimit(1)
            }
            .frame(width: item.frame.width, height: item.frame.height)
            .contentShape(.capsule)
                .onTapGesture(perform: select)
                .help("Ask about \(item.node.title)")
                .contextMenu {
                    Button("Ask About This Topic", action: select)
                    Button("Copy Topic") {}
                }
            if item.hasChildren {
                Button(action: toggle) {
                    Group {
                        if collapsed {
                            Text("\(item.node.children.count)")
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                        } else {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 8, weight: .bold))
                        }
                    }
                    .foregroundStyle(item.tint)
                    .frame(width: 18, height: 18)
                    .background(Color(nsColor: .textBackgroundColor), in: .circle)
                    .overlay(Circle().strokeBorder(item.tint.opacity(0.6)))
                }
                .buttonStyle(.plain)
                .padding(.leading, 2)
                .help(collapsed ? "Expand \(item.node.title)" : "Collapse \(item.node.title)")
            }
        }
        // Keep the capsule centered on its frame; the chevron hangs off the right.
        .offset(x: item.hasChildren ? 10 : 0)
    }

    private var background: Color {
        if item.depth == 0 { return Color.teal }
        return item.tint.opacity(selected ? 0.24 : item.depth == 1 ? 0.16 : 0.08)
    }
}

/// MindMapOutline strokes a capsule border with Canvas. Shape strokes
/// (Capsule().strokeBorder) draw stray ticks at the straight edges in
/// swiftpreview's offscreen renderer; a Canvas path does not.
private struct MindMapOutline: View {
    var color: Color
    var lineWidth: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            ctx.stroke(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(color), lineWidth: lineWidth)
        }
    }
}

private struct MindMapAskCard: View {
    var node: MindNode
    var tint: Color
    var ask: () -> Void
    var dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(node.title).font(.callout.weight(.semibold))
                Spacer(minLength: 16)
                Button(action: dismiss) { Image(systemName: "xmark").font(.caption) }
                    .buttonStyle(.borderless)
                    .help("Close")
            }
            Text("Discuss what these sources say about \(node.title).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button(action: ask) { Label("Ask About This Topic", systemImage: "bubble.left.and.text.bubble.right") }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
                Button("Copy") {}
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(width: 260, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}

private struct MindMapGenerating: View {
    var progress: Double
    var stage: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: ArtifactType.mindMap.symbol)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.teal)
            Text("Mapping your sources").font(.headline)
            ProgressView(value: progress).frame(width: 240)
            Text("\(stage)… \(Int(progress * 100))%")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("Cancel") {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Previews

#Preview("Mind Map") {
    MindMapView(root: SampleData.mindMap, title: "AGC Mind Map")
        .frame(width: 760, height: 560)
}

#Preview("Mind Map · Collapsed") {
    MindMapView(root: SampleData.mindMap, title: "AGC Mind Map", collapsed: ["hw", "sw", "people"])
        .frame(width: 760, height: 480)
}

#Preview("Mind Map · Selected") {
    MindMapView(root: SampleData.mindMap, title: "AGC Mind Map", selected: "restart")
        .frame(width: 760, height: 560)
}

#Preview("Mind Map · Generating") {
    MindMapView(root: MindNode(id: "root", title: ""), title: "AGC Mind Map",
                state: .creating(progress: 0.7, stage: "Connecting topics"))
        .frame(width: 760, height: 480)
}

#Preview("Mind Map · Failed") {
    MindMapView(root: MindNode(id: "root", title: ""), title: "AGC Mind Map",
                state: .failed("Mind maps need at least one source with text. Select a document source and try again."))
        .frame(width: 760, height: 480)
}
