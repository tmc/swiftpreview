// Studio is the right-hand workspace pane: tiles that create studio
// outputs (Artifacts) and the list of outputs already generated.

import SwiftUI

// MARK: - Studio pane

/// StudioPane lists the notebook's studio outputs and offers a create
/// tile for each ArtifactType. onOpen is called when a ready output is
/// opened.
struct StudioPane: View {
    var workspace: Workspace
    var onOpen: (Artifact) -> Void = { _ in }

    @State private var customizing: ArtifactType?

    private var hasSources: Bool { !workspace.sources.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Studio") {
                Menu {
                    Button("Sort by Date") {}
                    Button("Sort by Type") {}
                    Divider()
                    Button("Show Suggestions") {}
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Studio options")
            }
            Divider()
            StateSwitch(state: workspace.studioState) {
                content
            } empty: {
                content
            } loading: {
                VStack(alignment: .leading, spacing: 0) {
                    studioTiles.redacted(reason: .placeholder).disabled(true)
                        .padding([.horizontal, .top], 14)
                    SkeletonRows(count: 4)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .sheet(item: $customizing) { type in
            CustomizeArtifactView(type: type)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !hasSources {
                    studioNoSourcesNote
                }
                studioTiles
                    .disabled(!hasSources)
                    .opacity(hasSources ? 1 : 0.5)
                Divider()
                if workspace.artifacts.isEmpty {
                    studioEmptyOutputs
                } else {
                    VStack(spacing: 2) {
                        ForEach(workspace.artifacts) { a in
                            StudioArtifactRow(artifact: a, onOpen: onOpen)
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private var studioTiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(ArtifactType.allCases) { type in
                StudioCreateTile(type: type) { customizing = type }
            }
        }
    }

    private var studioNoSourcesNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text("Add at least one source to create Audio Overviews, slide decks, mind maps, and more.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
    }

    private var studioEmptyOutputs: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("Studio output will be saved here")
                .font(.callout.weight(.medium))
            Text("After adding sources, click a tile above to create an Audio Overview, study guide, mind map, and more.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 12)
    }
}

/// StudioCreateTile starts a new output of one type. The pencil opens
/// the customize sheet.
private struct StudioCreateTile: View {
    var type: ArtifactType
    var customize: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {} label: {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: type.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(type.tint)
                        .frame(width: 28, height: 28)
                        .background(type.tint.opacity(0.14), in: .rect(cornerRadius: 7))
                    Text(type.label)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(type.tint.opacity(0.06), in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
                .contentShape(.rect(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .help("Create \(type.label): \(type.blurb)")

            Button(action: customize) {
                Image(systemName: "pencil")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(.background.opacity(0.8), in: .circle)
                    .overlay(Circle().strokeBorder(.separator))
            }
            .buttonStyle(.plain)
            .padding(6)
            .help("Customize \(type.label)")
        }
    }
}

/// StudioArtifactRow is one generated output in any state.
private struct StudioArtifactRow: View {
    var artifact: Artifact
    var onOpen: (Artifact) -> Void

    var body: some View {
        switch artifact.state {
        case .ready: ready
        case .creating(let progress, let stage): creating(progress, stage)
        case .failed(let message): failed(message)
        case .suggested: suggested
        }
    }

    private var icon: some View {
        Image(systemName: artifact.type.symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(artifact.type.tint)
            .frame(width: 30, height: 30)
            .background(artifact.type.tint.opacity(0.14), in: .rect(cornerRadius: 7))
    }

    private var detail: String {
        switch artifact.type {
        case .audio, .video: duration(artifact.length)
        case .slides: "\(Int(artifact.length)) slides"
        case .mindMap: "Mind map"
        case .report: "Report"
        case .app: "Interactive app"
        }
    }

    private var sourcesText: String {
        artifact.sourceCount == 1 ? "1 source" : "\(artifact.sourceCount) sources"
    }

    private var ready: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(artifact.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Text("\(detail) · \(sourcesText) · \(relative(artifact.created))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if artifact.type == .audio {
                Button {} label: { Image(systemName: "play.fill") }
                    .buttonStyle(.borderless)
                    .help("Play")
            }
            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 18, height: 18)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More actions")
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .contentShape(.rect)
        .onTapGesture { onOpen(artifact) }
        .contextMenu { actions }
    }

    @ViewBuilder private var actions: some View {
        Button("Open") { onOpen(artifact) }
        Button("Rename…") {}
        Button("Download") {}
        Button("Share…") {}
        Divider()
        Button("Delete", role: .destructive) {}
    }

    private func creating(_ progress: Double, _ stage: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            icon.opacity(0.7)
            VStack(alignment: .leading, spacing: 5) {
                Text(artifact.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                ProgressView(value: progress)
                    .controlSize(.small)
                    .tint(artifact.type.tint)
                HStack {
                    Text("\(stage)…")
                    Spacer()
                    Text(progress, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Text("You can keep working; this takes a few minutes.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Button("Cancel") {}
                .controlSize(.small)
                .help("Stop generating")
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
    }

    private func failed(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.red)
                .frame(width: 30, height: 30)
                .background(Color.red.opacity(0.12), in: .rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 3) {
                Text(artifact.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button("Retry") {}
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    Button("Remove") {}
                        .controlSize(.small)
                }
                .padding(.top, 3)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .background(Color.red.opacity(0.05), in: .rect(cornerRadius: 8))
    }

    private var suggested: some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(artifact.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                HStack(spacing: 4) {
                    Pill(text: "Suggested", symbol: "sparkles", tint: .accentColor)
                    Text(artifact.instructions.isEmpty ? artifact.type.label : artifact.instructions)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Button("Create") {}
                .controlSize(.small)
                .help("Create this \(artifact.type.label)")
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 6)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .foregroundStyle(.tertiary))
    }
}

// MARK: - Customize sheet

/// CustomizeArtifactView is the sheet that sets options before creating
/// an output of type.
struct CustomizeArtifactView: View {
    var type: ArtifactType

    @Environment(\.dismiss) private var dismiss
    @State private var audioFormat: AudioFormat = .deepDive
    @State private var audioLength: AudioLength = .standard
    @State private var language = "English"
    @State private var videoStyle: VideoStyle = .auto
    @State private var slideFormat: SlideFormat = .detailed
    @State private var appKind: AppKind = .prototype
    @State private var instructions = ""

    private static let languages = ["English", "Deutsch", "Español", "Français", "日本語", "Português"]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: type.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(type.tint)
                    .frame(width: 30, height: 30)
                    .background(type.tint.opacity(0.14), in: .rect(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Customize \(type.label)").font(.headline)
                    Text(type.blurb).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 4)

            Form {
                switch type {
                case .audio: audioOptions
                case .video: videoOptions
                case .slides: slideOptions
                case .app: appOptions
                case .mindMap, .report: focusSection
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Generate") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
    }

    @ViewBuilder private var audioOptions: some View {
        Section("Format") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(AudioFormat.allCases) { f in
                    CustomizeOptionCard(title: f.label, detail: f.detail, selected: audioFormat == f) {
                        audioFormat = f
                    }
                }
            }
            .padding(.vertical, 2)
        }
        Section {
            Picker("Length", selection: $audioLength) {
                ForEach(AudioLength.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Language", selection: $language) {
                ForEach(Self.languages, id: \.self) { Text($0).tag($0) }
            }
        }
        focusSection
    }

    @ViewBuilder private var videoOptions: some View {
        Section("Visual style") {
            Picker("Style", selection: $videoStyle) {
                ForEach(VideoStyle.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Language", selection: $language) {
                ForEach(Self.languages, id: \.self) { Text($0).tag($0) }
            }
        }
        focusSection
    }

    @ViewBuilder private var slideOptions: some View {
        Section("Format") {
            HStack(spacing: 8) {
                CustomizeOptionCard(title: "Detailed deck", detail: "Full sentences on every slide; reads well on its own.",
                                    selected: slideFormat == .detailed) { slideFormat = .detailed }
                CustomizeOptionCard(title: "Presenter slides", detail: "Sparse, visual slides with speaker notes.",
                                    selected: slideFormat == .presenter) { slideFormat = .presenter }
            }
            .padding(.vertical, 2)
        }
        focusSection
    }

    @ViewBuilder private var appOptions: some View {
        Section("App type") {
            Picker("Type", selection: $appKind) {
                ForEach(AppKind.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        Section("What should it do?") {
            TextField("Describe the app", text: $instructions,
                      prompt: Text("A DSKY simulator where I can key in verb–noun pairs and see the registers"),
                      axis: .vertical)
                .lineLimit(3...5)
                .labelsHidden()
        }
    }

    private var focusSection: some View {
        Section {
            TextField("Focus", text: $instructions,
                      prompt: Text("Things to try: focus on the 1202 alarms; explain for a newcomer; skip the hardware details"),
                      axis: .vertical)
                .lineLimit(3...4)
                .labelsHidden()
        } header: {
            Text(type == .audio ? "What should the AI hosts focus on?" : "What should it focus on?")
        }
    }
}

/// CustomizeOptionCard is one selectable format in the customize sheet.
private struct CustomizeOptionCard: View {
    var title: String
    var detail: String
    var selected: Bool
    var select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.callout.weight(.semibold))
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .background(selected ? Color.accentColor.opacity(0.1) : Color.clear, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: selected ? 1.5 : 1))
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Previews

private let studioSuggested = Artifact(
    id: "a-faq", title: "FAQ: Program Alarms", type: .report, state: .suggested,
    sourceCount: 8, created: Sample.now, instructions: "Common questions about 1201 and 1202")

#Preview("Studio") {
    let w = Workspace()
    w.artifacts.append(studioSuggested)
    return StudioPane(workspace: w)
        .frame(width: 340, height: 760)
}

#Preview("Studio · Empty") {
    let w = Workspace()
    w.artifacts = []
    return StudioPane(workspace: w)
        .frame(width: 340, height: 560)
}

#Preview("Studio · No Sources") {
    StudioPane(workspace: .empty)
        .frame(width: 340, height: 560)
}

#Preview("Studio · Loading") {
    let w = Workspace()
    w.studioState = .loading
    return StudioPane(workspace: w)
        .frame(width: 340, height: 560)
}

#Preview("Studio · Error") {
    let w = Workspace()
    w.studioState = .failed(.server)
    return StudioPane(workspace: w)
        .frame(width: 340, height: 560)
}

#Preview("Studio · Customize Audio") {
    CustomizeArtifactView(type: .audio)
        .frame(width: 540, height: 580)
        .background(.background)
}

#Preview("Studio · Customize Video") {
    CustomizeArtifactView(type: .video)
        .frame(width: 500, height: 400)
        .background(.background)
}

#Preview("Studio · Customize Slides") {
    CustomizeArtifactView(type: .slides)
        .frame(width: 500, height: 420)
        .background(.background)
}

#Preview("Studio · Customize App") {
    CustomizeArtifactView(type: .app)
        .frame(width: 500, height: 400)
        .background(.background)
}
