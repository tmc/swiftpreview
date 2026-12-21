import SwiftUI

struct Handoff: Codable {
    var version: Int
    var timeMS: Int
    var split: Double
    var gutterA: Bool
    var gutterB: Bool
    var moved: Bool

    static func fixture() -> Self {
        #if SWIFT_PACKAGE
        let url = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/handoff.json")
        #else
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/handoff.json")
        #endif
        var value = try! JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        if let ms = ProcessInfo.processInfo.environment["SWIFTPREVIEW_LOGICAL_MS"].flatMap(Int.init) {
            value.timeMS = ms
        }
        return value
    }
}

struct Routes: View {
    let state: Handoff

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Message m1", systemImage: "paperplane.fill")
                Spacer()
                Text("Paused · \(state.timeMS) ms").monospacedDigit()
            }.font(.headline)
            route("A", state.gutterA, .teal)
            route("B", state.gutterB, .indigo)
        }.padding(22)
    }

    private func route(_ label: String, _ gutter: Bool, _ color: Color) -> some View {
        VStack(alignment: .leading) {
            Text("\(label)   ·   \(gutter ? "Gutter" : "Direct")").font(.subheadline.bold())
            Canvas { context, size in
                let start = CGPoint(x: 20, y: 25)
                let end = CGPoint(x: size.width - 20, y: state.moved ? 95 : 25)
                let split = size.width * state.split
                let phase = min(1, max(0, Double(state.timeMS) / 1000))
                var path = Path()
                path.move(to: start)
                if gutter {
                    path.addLine(to: CGPoint(x: split, y: start.y))
                    path.addLine(to: CGPoint(x: split, y: end.y))
                }
                path.addLine(to: end)
                context.stroke(path, with: .color(color.opacity(0.5)), lineWidth: 3)
                for p in [start, end] {
                    context.fill(Path(ellipseIn: CGRect(x: p.x-6, y: p.y-6, width: 12, height: 12)),
                                 with: .color(color))
                }
                let dot = path.trimmedPath(from: 0, to: phase).currentPoint ?? start
                context.fill(Path(ellipseIn: CGRect(x: dot.x-9, y: dot.y-9, width: 18, height: 18)),
                             with: .color(color))
                if let dir = ProcessInfo.processInfo.environment["SWIFTPREVIEW_GEOMETRY"] {
                    let url = URL(fileURLWithPath: dir).appendingPathComponent(label + ".json")
                    let report = ["phase": phase, "x": dot.x, "y": dot.y]
                    try? JSONEncoder().encode(report).write(to: url, options: .atomic)
                }
            }.frame(height: 120).background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
