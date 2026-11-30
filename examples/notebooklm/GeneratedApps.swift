// GeneratedApps frames an interactive app NotebookLM generated from the
// notebook's sources, and the form that creates one. The sample app is a
// working DSKY simulator for the "DSKY Simulator" artifact.

import SwiftUI

// MARK: - App frame

/// GeneratedAppView shows a generated app artifact: its kind, the
/// instructions it was built from, and the running app in a sandbox frame.
struct GeneratedAppView: View {
    var artifact: Artifact
    var kind: AppKind = .prototype

    var body: some View {
        VStack(spacing: 0) {
            appHeader
            Divider()
            Group {
                switch artifact.state {
                case .creating(let progress, let stage):
                    GeneratedAppProgress(progress: progress, stage: stage)
                case .failed(let message):
                    FailureView(failure: Failure(title: "Couldn't build the app", message: message,
                                                 symbol: "hammer", action: "Regenerate"))
                case .ready, .suggested:
                    appFrame
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }

    private var appHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: ArtifactType.app.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.indigo)
                    .frame(width: 30, height: 30)
                    .background(Color.indigo.opacity(0.14), in: .rect(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(artifact.title).font(.headline).lineLimit(1)
                        Pill(text: kind.label, symbol: "app.dashed", tint: .indigo)
                    }
                    Text(artifact.state.isCreating
                         ? "Building from \(artifact.sourceCount) sources"
                         : "Built from \(artifact.sourceCount) sources · \(relative(artifact.created))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {} label: { Label("Regenerate", systemImage: "arrow.clockwise") }
                    .help("Build the app again from the same instructions")
                    .disabled(artifact.state.isCreating)
                Button {} label: { Label("Open in Browser", systemImage: "safari") }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                    .help("Open the app in your default browser")
                    .disabled(artifact.state != .ready)
            }
            if !artifact.instructions.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "text.quote").foregroundStyle(.tertiary)
                    Text(artifact.instructions)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .font(.callout)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var appFrame: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 9))
                Text("sandbox.notebooklm.app/dsky-simulator")
                    .font(.caption.monospaced())
                Spacer()
                Text("Generated content · runs in a sandbox")
                    .font(.caption2)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(.quinary)
            Divider()
            ScrollView {
                DSKYSimulator()
                    .padding(20)
                    .frame(maxWidth: .infinity)
            }
            .background(Color(red: 0.16, green: 0.17, blue: 0.18))
        }
        .clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
        .padding(14)
    }
}

private struct GeneratedAppProgress: View {
    var progress: Double
    var stage: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "hammer")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.indigo)
            Text("Building your app").font(.headline)
            ProgressView(value: progress).frame(width: 260)
            Text("\(stage)… \(Int(progress * 100))%")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Text("Apps take a few minutes. NotebookLM writes, tests, and sandboxes the code.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Cancel") {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - DSKY simulator

/// DSKYSimulator is the Apollo display and keyboard: status lights, the
/// electroluminescent PROG/VERB/NOUN and register display, and the
/// 19-key verb–noun keypad. Keying VERB or NOUN, two digits, and ENTR
/// updates the display.
struct DSKYSimulator: View {
    @State private var prog = "63"
    @State private var verb = "16"
    @State private var noun = "68"
    @State private var registers = ["+01530", "-00327", "+00142"]
    @State private var entering: DSKYField?
    @State private var buffer = ""
    @State private var operatorError = false
    var alarm: Bool

    /// alarm lights PROG, as during the Apollo 11 1202 alarms.
    init(alarm: Bool = false) {
        self.alarm = alarm
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                lights
                display
            }
            .fixedSize()
            keypad
        }
        .padding(14)
        .background(Color(red: 0.55, green: 0.56, blue: 0.55), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.5), lineWidth: 2))
        .fixedSize()
        .environment(\.colorScheme, .dark)
    }

    // Status lights.

    private var lights: some View {
        let names = ["UPLINK\nACTY", "TEMP", "NO ATT", "GIMBAL\nLOCK", "STBY", "PROG", "KEY REL", "RESTART",
                     "OPR ERR", "TRACKER", "", "ALT", "", "VEL"]
        return LazyVGrid(columns: [GridItem(.fixed(74), spacing: 6), GridItem(.fixed(74), spacing: 6)], spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                let lit = (name == "PROG" && alarm) || (name == "OPR ERR" && operatorError) || (name == "KEY REL" && entering != nil)
                let amber = name == "PROG" || name == "TEMP" || name == "GIMBAL\nLOCK" || name == "RESTART"
                    || name == "TRACKER" || name == "ALT" || name == "VEL"
                Text(name)
                    .font(.system(size: 8.5, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(lit ? Color.black : Color.white.opacity(0.35))
                    .frame(width: 74, height: 30)
                    .background(lit ? (amber ? Color.orange : Color.white) : Color(white: 0.24), in: .rect(cornerRadius: 3))
            }
        }
        .padding(8)
        .frame(width: 170)
        .background(Color(white: 0.12), in: .rect(cornerRadius: 4))
    }

    // Electroluminescent display.

    private var display: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(alignment: .top) {
                Text("COMP\nACTY")
                    .font(.system(size: 8.5, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
                    .frame(width: 50, height: 44)
                    .background(DSKYPalette.green, in: .rect(cornerRadius: 3))
                Spacer()
                labeled("PROG", prog)
            }
            HStack {
                labeled("VERB", entering == .verb ? buffer.padding(toLength: 2, withPad: " ", startingAt: 0) : verb)
                Spacer()
                labeled("NOUN", entering == .noun ? buffer.padding(toLength: 2, withPad: " ", startingAt: 0) : noun)
            }
            ForEach(0..<3, id: \.self) { i in
                VStack(spacing: 4) {
                    Rectangle().fill(DSKYPalette.green.opacity(0.7)).frame(height: 2)
                    DSKYDigits(text: registers[i])
                        .frame(height: 30)
                }
            }
        }
        .padding(10)
        .frame(width: 210)
        .background(Color(red: 0.05, green: 0.07, blue: 0.06), in: .rect(cornerRadius: 4))
    }

    private func labeled(_ label: String, _ value: String) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 50, height: 12)
                .background(DSKYPalette.green, in: .rect(cornerRadius: 2))
            DSKYDigits(text: value).frame(height: 26)
        }
    }

    // Keypad.

    private var keypad: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(spacing: 6) {
                key("VERB") { begin(.verb) }
                key("NOUN") { begin(.noun) }
            }
            VStack(spacing: 6) {
                key("+") { type("+") }
                key("−") { type("-") }
                key("0") { type("0") }
            }
            ForEach([["7", "4", "1"], ["8", "5", "2"], ["9", "6", "3"]], id: \.self) { col in
                VStack(spacing: 6) {
                    ForEach(col, id: \.self) { d in key(d) { type(d) } }
                }
            }
            VStack(spacing: 6) {
                key("CLR") { buffer = "" }
                key("PRO") {}
                key("KEY\nREL") { entering = nil; buffer = "" }
            }
            VStack(spacing: 6) {
                key("ENTR") { enter() }
                key("RSET") { operatorError = false }
            }
        }
    }

    private func key(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: label.count > 2 ? 10 : 15, weight: .bold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .frame(width: 50, height: 42)
                .background(
                    LinearGradient(colors: [Color(white: 0.32), Color(white: 0.2)], startPoint: .top, endPoint: .bottom),
                    in: .rect(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.black.opacity(0.6)))
                .shadow(color: .black.opacity(0.4), radius: 1, y: 1)
        }
        .buttonStyle(.plain)
        .help(label.replacingOccurrences(of: "\n", with: " "))
    }

    private func begin(_ f: DSKYField) {
        entering = f
        buffer = ""
    }

    private func type(_ c: String) {
        guard entering != nil, c.allSatisfy(\.isNumber) else {
            operatorError = true
            return
        }
        if buffer.count < 2 { buffer += c }
    }

    private func enter() {
        switch entering {
        case .verb where buffer.count == 2: verb = buffer
        case .noun where buffer.count == 2: noun = buffer
        default: operatorError = true
        }
        entering = nil
        buffer = ""
    }
}

private enum DSKYField { case verb, noun }

private enum DSKYPalette {
    static let green = Color(red: 0.36, green: 1.0, blue: 0.52)
}

/// DSKYDigits draws text ("+01530", "16") as seven-segment digits. Unlit
/// segments show faintly, as on the real electroluminescent panel.
private struct DSKYDigits: View {
    var text: String

    // Segments per character: a b c d e f g (top, top-right, bottom-right,
    // bottom, bottom-left, top-left, middle).
    private static let segments: [Character: [Bool]] = [
        "0": [true, true, true, true, true, true, false],
        "1": [false, true, true, false, false, false, false],
        "2": [true, true, false, true, true, false, true],
        "3": [true, true, true, true, false, false, true],
        "4": [false, true, true, false, false, true, true],
        "5": [true, false, true, true, false, true, true],
        "6": [true, false, true, true, true, true, true],
        "7": [true, true, true, false, false, false, false],
        "8": [true, true, true, true, true, true, true],
        "9": [true, true, true, true, false, true, true],
        "-": [false, false, false, false, false, false, true],
        " ": [false, false, false, false, false, false, false],
    ]

    var body: some View {
        Canvas { ctx, size in
            let chars = Array(text)
            let gap = size.height * 0.16
            let w = size.height * 0.52
            let total = CGFloat(chars.count) * w + CGFloat(max(0, chars.count - 1)) * gap
            var x = size.width - total
            for c in chars {
                draw(c, in: CGRect(x: x, y: 0, width: w, height: size.height), ctx: ctx)
                x += w + gap
            }
        }
        .frame(width: CGFloat(text.count) * 20)
        .accessibilityLabel(text)
    }

    private func draw(_ c: Character, in r: CGRect, ctx: GraphicsContext) {
        let t = r.height * 0.11
        let h = r.height / 2
        let lit = Self.segments[c] ?? Self.segments[" "]!
        let rects = [
            CGRect(x: r.minX + t / 2, y: r.minY, width: r.width - t, height: t),                // a
            CGRect(x: r.maxX - t, y: r.minY + t / 2, width: t, height: h - t / 2),            // b
            CGRect(x: r.maxX - t, y: r.minY + h, width: t, height: h - t / 2),                // c
            CGRect(x: r.minX + t / 2, y: r.maxY - t, width: r.width - t, height: t),          // d
            CGRect(x: r.minX, y: r.minY + h, width: t, height: h - t / 2),                    // e
            CGRect(x: r.minX, y: r.minY + t / 2, width: t, height: h - t / 2),                // f
            CGRect(x: r.minX + t / 2, y: r.minY + h - t / 2, width: r.width - t, height: t),  // g
        ]
        for (i, rect) in rects.enumerated() {
            let on = lit[i]
            ctx.fill(Path(roundedRect: rect.insetBy(dx: 0.6, dy: 0.6), cornerRadius: t / 2),
                     with: .color(on ? DSKYPalette.green : DSKYPalette.green.opacity(0.07)))
        }
        if c == "+" {
            let v = CGRect(x: r.midX - t / 2, y: r.minY + h * 0.45, width: t, height: h * 1.1)
            ctx.fill(Path(roundedRect: v, cornerRadius: t / 2), with: .color(DSKYPalette.green))
            ctx.fill(Path(roundedRect: rects[6].insetBy(dx: 0.6, dy: 0.6), cornerRadius: t / 2), with: .color(DSKYPalette.green))
        }
    }
}

// MARK: - Create form

/// CreateAppForm is the sheet that creates a generated app: its kind,
/// what it should do, and which sources it may use.
struct CreateAppForm: View {
    var workspace: Workspace

    @Environment(\.dismiss) private var dismiss
    @State private var kind: AppKind = .prototype
    @State private var instructions = "A DSKY simulator: let me key in verb–noun pairs like V16N68 and see the registers update, with the 1202 alarm lights."
    @State private var selected: Set<String>

    init(workspace: Workspace) {
        self.workspace = workspace
        _selected = State(initialValue: workspace.selectedSources)
    }

    private func detail(_ k: AppKind) -> String {
        switch k {
        case .prototype: "A small working app or simulator."
        case .mindmap: "An explorable, clickable concept map."
        case .canvas: "A visual explainer with interactive diagrams."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Create App")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 18)
            Form {
                Section {
                    Picker("Type", selection: $kind) {
                        ForEach(AppKind.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(detail(kind)).font(.caption).foregroundStyle(.secondary)
                }
                Section("What should the app do?") {
                    TextField("Instructions", text: $instructions, axis: .vertical)
                        .lineLimit(3...5)
                        .labelsHidden()
                }
                Section {
                    ForEach(workspace.sources) { s in
                        let usable = s.status == .enabled
                        Toggle(isOn: Binding(
                            get: { selected.contains(s.id) },
                            set: { on in if on { selected.insert(s.id) } else { selected.remove(s.id) } })) {
                            HStack(spacing: 8) {
                                SourceIcon(type: s.type, size: 20)
                                Text(s.title).lineLimit(1)
                                Spacer(minLength: 4)
                                if case .processing = s.status {
                                    Text("Processing").font(.caption).foregroundStyle(.secondary)
                                } else if s.status.isError {
                                    Text("Unavailable").font(.caption).foregroundStyle(.red)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(!usable)
                    }
                } header: {
                    HStack {
                        Text("Sources")
                        Spacer()
                        Text("\(selected.count) of \(workspace.sources.count) selected")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create App") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || instructions.isEmpty)
            }
            .padding(16)
        }
    }
}

// MARK: - Previews

private let appSample: Artifact = {
    var a = SampleData.artifacts[5]
    a.instructions = "A DSKY simulator: key in verb–noun pairs like V16N68 and watch the registers update."
    return a
}()

#Preview("App") {
    GeneratedAppView(artifact: appSample)
        .frame(width: 760, height: 620)
}

#Preview("App · Generating") {
    var a = appSample
    a.state = .creating(progress: 0.64, stage: "Testing the keypad")
    return GeneratedAppView(artifact: a)
        .frame(width: 760, height: 480)
}

#Preview("App · Failed") {
    var a = appSample
    a.state = .failed("The generated app didn't pass its checks: the keypad handler threw an error on ENTR. Regenerate to try again.")
    return GeneratedAppView(artifact: a)
        .frame(width: 760, height: 480)
}

#Preview("App · Create") {
    CreateAppForm(workspace: Workspace())
        .frame(width: 520, height: 640)
        .background(.background)
}

#Preview("App · DSKY Alarm") {
    DSKYSimulator(alarm: true)
        .padding(20)
        .frame(width: 520, height: 460)
        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
}
