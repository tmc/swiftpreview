// SwarmGraph draws who talks to whom. The busiest agent sits in the middle
// and the rest ring it, grouped by repository. Edge width grows with
// messages sent; an edge carrying only screen reads is dashed. Wait-for
// edges are overlaid in color: red where the chain is a deadlock. Clicking
// an agent selects it and dims everything it is not connected to.
//
//	swiftpreview render -dep ../agentui/Primitives.swift -dep SwarmModel.swift SwarmGraph.swift

import SwiftUI

/// SwarmGraphLayout places nodes: the highest-degree node at the center,
/// the others on a ring ordered by repository then name.
struct SwarmGraphLayout {
    var points: [String: CGPoint] = [:]
    var hub: String?

    init(view: SwarmView, size: CGSize) {
        guard !view.nodes.isEmpty else { return }
        var degree: [String: Int] = [:]
        for l in view.links {
            degree[l.source, default: 0] += l.count + (l.watch ?? 0)
            degree[l.target, default: 0] += l.count + (l.watch ?? 0)
        }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let hub = view.nodes.max { degree[$0.id, default: 0] < degree[$1.id, default: 0] }!
        self.hub = hub.id
        points[hub.id] = center
        let ring = view.nodes.filter { $0.id != hub.id }
            .sorted { ($0.repo, $0.name) < ($1.repo, $1.name) }
        let r = max(40, min(size.width, size.height) / 2 - 34)
        for (i, n) in ring.enumerated() {
            let a = Double(i) / Double(max(ring.count, 1)) * 2 * .pi - .pi / 2
            points[n.id] = CGPoint(x: center.x + r * cos(a) * (size.width / max(size.height, 1) > 1.3 ? 1.35 : 1),
                                   y: center.y + r * sin(a))
        }
    }

    func nearest(_ p: CGPoint, within d: CGFloat = 16) -> String? {
        points.min { hypot($0.value.x - p.x, $0.value.y - p.y) < hypot($1.value.x - p.x, $1.value.y - p.y) }
            .flatMap { hypot($0.value.x - p.x, $0.value.y - p.y) <= d ? $0.key : nil }
    }
}

/// SwarmGraph is the communication graph with selection and hover.
struct SwarmGraph: View {
    var view: SwarmView
    @Binding var selection: String?
    var showLabels: Bool? = nil
    @State private var hover: String?
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { geo in
            let layout = SwarmGraphLayout(view: view, size: geo.size)
            let focus = selection ?? hover
            let near = neighbors(of: focus)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    drawLinks(ctx, layout, focus: focus)
                    drawWaits(ctx, layout)
                    drawNodes(ctx, layout, focus: focus, near: near)
                }
                if let h = hover, let n = view.node(h), let p = layout.points[h] {
                    SwarmNodeTip(node: n)
                        .fixedSize()
                        .offset(x: min(p.x + 14, geo.size.width - 240), y: max(p.y - 50, 0))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { hover = layout.nearest(p) } else { hover = nil }
            }
            .gesture(SpatialTapGesture().onEnded { t in
                let id = layout.nearest(t.location)
                selection = id == selection ? nil : id
            })
        }
    }

    private func neighbors(of id: String?) -> Set<String> {
        guard let id else { return [] }
        var s: Set<String> = [id]
        for l in view.links where l.source == id || l.target == id {
            s.insert(l.source)
            s.insert(l.target)
        }
        return s
    }

    private func drawLinks(_ ctx: GraphicsContext, _ layout: SwarmGraphLayout, focus: String?) {
        for l in view.links {
            guard let a = layout.points[l.source], let b = layout.points[l.target] else { continue }
            let on = focus == nil || l.source == focus || l.target == focus
            let width = l.count > 0 ? 0.8 + log2(Double(l.count) + 1) : 1
            let color = (l.count > 0 ? theme.foreground : theme.mutedForeground).opacity(on ? 0.55 : 0.08)
            // Bend each direction to its own side so A→B and B→A do not overlap.
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let dx = b.x - a.x, dy = b.y - a.y, len = max(hypot(dx, dy), 1)
            let ctrl = CGPoint(x: mid.x - dy / len * 14, y: mid.y + dx / len * 14)
            var path = Path()
            path.move(to: a)
            path.addQuadCurve(to: b, control: ctrl)
            let style = l.count > 0 ? StrokeStyle(lineWidth: width, lineCap: .round)
                                    : StrokeStyle(lineWidth: 1, lineCap: .round, dash: [3, 3])
            ctx.stroke(path, with: .color(color), style: style)
            // Arrowhead just short of the target node.
            let tx = b.x - ctrl.x, ty = b.y - ctrl.y, tl = max(hypot(tx, ty), 1)
            let tip = CGPoint(x: b.x - tx / tl * 9, y: b.y - ty / tl * 9)
            var head = Path()
            head.move(to: tip)
            head.addLine(to: CGPoint(x: tip.x - tx / tl * 6 - ty / tl * 3.5, y: tip.y - ty / tl * 6 + tx / tl * 3.5))
            head.addLine(to: CGPoint(x: tip.x - tx / tl * 6 + ty / tl * 3.5, y: tip.y - ty / tl * 6 - tx / tl * 3.5))
            head.closeSubpath()
            ctx.fill(head, with: .color(color))
        }
    }

    private func drawWaits(_ ctx: GraphicsContext, _ layout: SwarmGraphLayout) {
        for w in view.waits {
            let color = w.kind == .deadlock ? theme.destructive : w.kind == .deadEnd ? theme.warning : theme.mutedForeground
            for (a, b) in zip(w.chain, w.chain.dropFirst()) {
                guard let p = layout.points[a], let q = layout.points[b] else { continue }
                var path = Path()
                path.move(to: p)
                path.addLine(to: q)
                ctx.stroke(path, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
    }

    private func drawNodes(_ ctx: GraphicsContext, _ layout: SwarmGraphLayout, focus: String?, near: Set<String>) {
        let labels = showLabels ?? (view.nodes.count <= 16)
        for n in view.nodes {
            guard let p = layout.points[n.id] else { continue }
            let dim = focus != nil && !near.contains(n.id)
            let color = (n.attentionState?.color(theme) ?? theme.mutedForeground).opacity(dim ? 0.25 : 1)
            let r = 5 + min(7, sqrt(Double(n.sent + n.rcvd)))
            let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            ctx.fill(Path(ellipseIn: rect), with: .color(n.isLive ? color : theme.background))
            ctx.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: n.isLive ? 1 : 1.5)
            if n.id == selection {
                ctx.stroke(Path(ellipseIn: rect.insetBy(dx: -4, dy: -4)), with: .color(theme.ring), lineWidth: 2)
            }
            if labels || n.id == focus || n.id == layout.hub {
                let label = n.name.count > 24 && n.id != focus ? String(n.name.prefix(23)) + "…" : n.name
                let text = Text(label).font(.system(size: 10, weight: n.id == focus ? .semibold : .regular))
                    .foregroundStyle(theme.foreground.opacity(dim ? 0.3 : 0.85))
                ctx.draw(text, at: CGPoint(x: p.x, y: p.y + r + 8), anchor: .top)
            }
        }
    }
}

/// SwarmNodeTip is the hover card for an agent in the graph.
struct SwarmNodeTip: View {
    var node: SwarmNode
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(node.name).fontWeight(.semibold)
            Text("\(node.id.prefix(8)) · \(node.repo) · \(node.harness ?? node.state)")
                .foregroundStyle(theme.mutedForeground)
            if let a = node.attentionState {
                Label(a.label, systemImage: a.systemImage).foregroundStyle(a.color(theme))
            }
            if let act = node.act {
                Text("\(act.tool) \(act.target ?? "")").lineLimit(1).truncationMode(.middle)
                    .font(.system(size: 11, design: .monospaced)).frame(maxWidth: 220, alignment: .leading)
            }
            Text("sent \(node.sent) · received \(node.rcvd)").foregroundStyle(theme.mutedForeground).monospacedDigit()
        }
        .font(.ui(.xs))
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(theme.popover))
        .hairline()
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}

/// SwarmGraphLegend explains the marks.
struct SwarmGraphLegend: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            ForEach([SwarmAttention.needsHuman, .stalled, .awaitPeer, .working], id: \.self) { a in
                HStack(spacing: 4) {
                    Circle().fill(a.color(theme)).frame(width: 7, height: 7)
                    Text(a.label)
                }
            }
            HStack(spacing: 4) { Circle().stroke(theme.mutedForeground).frame(width: 7, height: 7); Text("Dormant") }
            HStack(spacing: 4) {
                Rectangle().fill(theme.destructive).frame(width: 14, height: 2)
                Text("Deadlock")
            }
        }
        .font(.ui(.xs))
        .foregroundStyle(theme.mutedForeground)
    }
}

// MARK: - Previews

private struct GraphPreview: View {
    var sample: SwarmSample
    @State var selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SwarmGraph(view: sample.view, selection: $selection)
            SwarmGraphLegend()
        }
    }
}

#Preview("Graph") {
    GraphPreview(sample: .small)
        .previewSurface(height: 460)
}

#Preview("Graph · Selected") {
    GraphPreview(sample: .small, selection: "C3BEEF02")
        .previewSurface(height: 460)
}

#Preview("Graph · 52 agents") {
    GraphPreview(sample: .large)
        .previewSurface(height: 520)
}
