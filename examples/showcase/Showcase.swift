// Showcase previews for the swiftpreview gallery: animated, interactive
// views built from Canvas, TimelineView, MeshGradient, and gestures.
// Each view fills the space it is offered.

import SwiftUI

// MARK: - Galaxy

// A spiral galaxy of 1,800 stars drawn in one Canvas per frame.
// Drag horizontally to change the arm twist.
struct GalaxyView: View {
    @State private var twist: Double = 3.2
    @State private var dragStart: Double?

    private static let stars: [(r: Double, a: Double, s: Double, hue: Double)] = {
        var g = SystemRandomNumberGenerator()
        return (0..<1800).map { i in
            let arm = Double(i % 3) * 2 * .pi / 3
            let r = pow(Double.random(in: 0...1, using: &g), 0.6)
            let jitter = Double.random(in: -0.3...0.3, using: &g) * (1.2 - r)
            return (r, arm + jitter, Double.random(in: 0.6...2.4, using: &g),
                    0.55 + 0.25 * r + Double.random(in: -0.05...0.05, using: &g))
        }
    }()

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let R = min(size.width, size.height) * 0.46
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - R * 0.18, y: c.y - R * 0.18,
                                                width: R * 0.36, height: R * 0.36)),
                         with: .radialGradient(Gradient(colors: [.white, .orange.opacity(0.6), .clear]),
                                               center: c, startRadius: 0, endRadius: R * 0.18))
                for s in Self.stars {
                    // Rigid rotation: t is seconds since 2001, so per-radius
                    // speeds would have smeared the arms long ago.
                    let ang = s.a + twist * s.r - (t * 0.12).truncatingRemainder(dividingBy: 2 * .pi)
                    let p = CGPoint(x: c.x + cos(ang) * s.r * R,
                                    y: c.y + sin(ang) * s.r * R * 0.62)
                    let rect = CGRect(x: p.x - s.s / 2, y: p.y - s.s / 2, width: s.s, height: s.s)
                    ctx.fill(Path(ellipseIn: rect),
                             with: .color(Color(hue: s.hue.truncatingRemainder(dividingBy: 1),
                                                saturation: 0.5, brightness: 1)
                                .opacity(0.35 + 0.65 * (1 - s.r))))
                }
            }
        }
        .background(Color.black)
        .overlay(alignment: .bottomLeading) {
            Text(String(format: "twist %.1f · drag to wind", twist))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
                .padding(12)
        }
        .gesture(DragGesture()
            .onChanged { v in
                if dragStart == nil { dragStart = twist }
                twist = max(0, min(9, (dragStart ?? twist) + v.translation.width / 60))
            }
            .onEnded { _ in dragStart = nil })
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Aurora Mesh

// A 3x3 MeshGradient whose interior points drift on their own.
// Drag to pull the center point.
struct AuroraMeshView: View {
    @State private var pull: CGPoint?

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                let center: SIMD2<Float> = pull.map {
                    SIMD2(Float($0.x / max(geo.size.width, 1)), Float($0.y / max(geo.size.height, 1)))
                } ?? SIMD2(0.5 + 0.18 * Float(sin(t * 0.7)), 0.5 + 0.18 * Float(cos(t * 0.9)))
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [0.5 + 0.1 * Float(sin(t)), 0], [1, 0],
                        [0, 0.5 + 0.1 * Float(cos(t * 1.3))], center, [1, 0.5 + 0.1 * Float(sin(t * 1.1))],
                        [0, 1], [0.5 + 0.1 * Float(cos(t * 0.8)), 1], [1, 1],
                    ],
                    colors: [
                        .indigo, .purple, .pink,
                        .teal, .mint, .orange,
                        .blue, .cyan, .yellow,
                    ],
                    smoothsColors: true
                )
            }
            .overlay {
                if let p = pull {
                    Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2)
                        .frame(width: 28, height: 28)
                        .position(p)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text("MeshGradient · drag to pull the center")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(12)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { pull = $0.location }
                .onEnded { _ in withAnimation(.spring(duration: 0.8)) { pull = nil } })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Metaballs

// Liquid blobs: blurred circles passed through an alpha threshold.
// One blob follows the pointer.
struct MetaballsView: View {
    @State private var pointer: CGPoint?

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                ctx.addFilter(.alphaThreshold(min: 0.5, color: Color(red: 0x76 / 255, green: 0xB9 / 255, blue: 0)))  // NVIDIA green
                ctx.addFilter(.blur(radius: 18))
                ctx.drawLayer { layer in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    for i in 0..<7 {
                        let k = Double(i)
                        let p = CGPoint(x: c.x + cos(t * (0.4 + k * 0.13) + k) * size.width * 0.3,
                                        y: c.y + sin(t * (0.5 + k * 0.11) + k * 2) * size.height * 0.3)
                        let r = 34 + 10 * sin(t + k)
                        layer.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                                   with: .color(.white))
                    }
                    if let p = pointer {
                        layer.fill(Path(ellipseIn: CGRect(x: p.x - 46, y: p.y - 46, width: 92, height: 92)),
                                   with: .color(.white))
                    }
                }
            }
        }
        .background(LinearGradient(colors: [Color(white: 0.06), Color(red: 0.02, green: 0.08, blue: 0.14)],
                                   startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottomLeading) {
            Text("Canvas alphaThreshold + blur · hover to merge")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .padding(12)
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let p): pointer = p
            case .ended: pointer = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Activity Rings

// Three rings that spring to new values. Click to randomize.
struct ActivityRingsView: View {
    @State private var values: [Double] = [0.72, 0.45, 0.9]
    private let colors: [Color] = [.pink, .green, .cyan]
    private let labels = ["Move", "Exercise", "Stand"]

    var body: some View {
        HStack(spacing: 40) {
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let inset = CGFloat(i) * 34
                    Circle()
                        .stroke(colors[i].opacity(0.18), lineWidth: 28)
                        .padding(inset)
                    Circle()
                        .trim(from: 0, to: values[i])
                        .stroke(AngularGradient(colors: [colors[i].opacity(0.7), colors[i]], center: .center),
                                style: StrokeStyle(lineWidth: 28, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(inset)
                        .shadow(color: colors[i].opacity(0.6), radius: 6)
                }
            }
            .frame(width: 220, height: 220)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(0..<3, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(labels[i]).font(.headline).foregroundStyle(colors[i])
                        Text("\(Int(values[i] * 100))%")
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                            .foregroundStyle(.white)
                    }
                }
                Text("click to randomize").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.65)) {
                values = values.map { _ in Double.random(in: 0.15...1) }
            }
        }
    }
}

// MARK: - Card Stack

// A deck of cards you can fling off the top; it refills when empty.
struct CardStackView: View {
    private struct Card: Identifiable { let id: Int; let hue: Double }
    @State private var cards: [Card] = (0..<6).map { Card(id: $0, hue: Double($0) / 6) }
    @State private var drag: CGSize = .zero
    @State private var next = 6

    var body: some View {
        ZStack {
            ForEach(Array(cards.enumerated()), id: \.element.id) { i, card in
                let top = i == cards.count - 1
                let depth = Double(cards.count - 1 - i)
                RoundedRectangle(cornerRadius: 22)
                    .fill(LinearGradient(colors: [Color(hue: card.hue, saturation: 0.7, brightness: 0.95),
                                                  Color(hue: card.hue + 0.08, saturation: 0.8, brightness: 0.6)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Text("#\(card.id + 1)").font(.system(size: 44, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9)))
                    .frame(width: 220, height: 300)
                    .shadow(radius: 10, y: 6)
                    .scaleEffect(1 - depth * 0.04)
                    .offset(y: -depth * 12)
                    .offset(top ? drag : .zero)
                    .rotationEffect(.degrees(top ? drag.width / 14 : 0))
                    .gesture(top ? DragGesture()
                        .onChanged { drag = $0.translation }
                        .onEnded { v in
                            if abs(v.translation.width) > 120 {
                                withAnimation(.easeIn(duration: 0.25)) {
                                    drag = CGSize(width: v.translation.width * 4, height: v.translation.height * 4)
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    cards.removeLast()
                                    drag = .zero
                                    if cards.isEmpty {
                                        withAnimation(.spring) {
                                            cards = (0..<6).map { Card(id: next + $0, hue: Double(next + $0) / 6) }
                                        }
                                        next += 6
                                    }
                                }
                            } else {
                                withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { drag = .zero }
                            }
                        } : nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.08))
        .overlay(alignment: .bottomLeading) {
            Text("drag a card off the stack").font(.caption).foregroundStyle(.secondary).padding(12)
        }
    }
}

#Preview("Galaxy") { GalaxyView() }

#Preview("Aurora Mesh") { AuroraMeshView() }

#Preview("Metaballs") { MetaballsView() }

#Preview("Activity Rings") { ActivityRingsView() }

#Preview("Card Stack") { CardStackView() }
