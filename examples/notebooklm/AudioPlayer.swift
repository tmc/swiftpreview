// AudioPlayer plays an Audio Overview: a waveform scrubber, transport
// controls, interactive mode, and the synced transcript.

import SwiftUI

// MARK: - Player

/// AudioOverviewPlayer plays an Audio Overview artifact and shows its
/// transcript with the line at position highlighted. It draws progress
/// while the artifact is creating and the error when it failed.
struct AudioOverviewPlayer: View {
    var artifact: Artifact
    var transcript: [TranscriptLine]
    var position: Double

    @State private var playing: Bool
    @State private var interactive: Bool
    @State private var speed = 1.0

    init(artifact: Artifact, transcript: [TranscriptLine], position: Double, isPlaying: Bool = false, interactive: Bool = false) {
        self.artifact = artifact
        self.transcript = transcript
        self.position = position
        _playing = State(initialValue: isPlaying)
        _interactive = State(initialValue: interactive)
    }

    private var currentLine: Int? {
        transcript.last { $0.start <= position }?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            audioHeader
            Divider()
            Group {
                switch artifact.state {
                case .creating(let progress, let stage):
                    AudioGeneratingView(progress: progress, stage: stage)
                case .failed(let message):
                    FailureView(failure: Failure(title: "Couldn't create Audio Overview", message: message,
                                                 symbol: "waveform.badge.exclamationmark"))
                case .suggested:
                    FailureView(failure: Failure(title: "Not created yet", message: artifact.type.blurb,
                                                 symbol: "waveform", action: "Generate"))
                case .ready:
                    player
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    private var audioHeader: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.purple)
                .frame(width: 34, height: 34)
                .background(Color.purple.opacity(0.14), in: .rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(artifact.title)
                    .font(.headline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Deep Dive · \(artifact.sourceCount) sources · \(relative(artifact.created))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if artifact.state == .ready {
                Button {} label: { Image(systemName: "arrow.down.circle") }
                    .buttonStyle(.borderless)
                    .help("Download")
                Button {} label: { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
                    .help("Share")
            }
        }
        .font(.system(size: 14))
        .padding(14)
    }

    private var player: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                AudioWaveform(fraction: artifact.length > 0 ? position / artifact.length : 0)
                    .frame(height: 44)
                    .help("Drag to scrub")
                HStack {
                    Text(duration(position))
                    Spacer()
                    Text("-" + duration(max(0, artifact.length - position)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                HStack(spacing: 22) {
                    Menu {
                        ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { s in
                            Button { speed = s } label: {
                                if s == speed { Label(speedLabel(s), systemImage: "checkmark") } else { Text(speedLabel(s)) }
                            }
                        }
                    } label: {
                        Text(speedLabel(speed)).font(.callout.monospacedDigit().weight(.medium))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .frame(width: 44)
                    .help("Playback speed")

                    Button {} label: { Image(systemName: "gobackward.10") }
                        .buttonStyle(.borderless)
                        .font(.system(size: 20))
                        .help("Back 10 seconds")
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Button { playing.toggle() } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.purple, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .help(playing ? "Pause" : "Play")
                    .keyboardShortcut(.space, modifiers: [])
                    Button {} label: { Image(systemName: "goforward.10") }
                        .buttonStyle(.borderless)
                        .font(.system(size: 20))
                        .help("Forward 10 seconds")
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    Color.clear.frame(width: 44, height: 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)

            if interactive {
                interactivePanel
            } else {
                Button { interactive = true } label: {
                    Label("Interactive mode — Join", systemImage: "person.wave.2")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .help("Interrupt the hosts and ask a question with your voice")
            }

            Divider()
            transcriptList
        }
        .padding(.top, 14)
    }

    private var interactivePanel: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle().fill(.green).frame(width: 7, height: 7)
                Text("Hosts are listening").font(.callout.weight(.medium))
                Spacer()
                Button("Leave") { interactive = false }
                    .controlSize(.small)
            }
            HStack(spacing: 14) {
                AudioHostAvatar(name: "A", tint: .purple)
                AudioHostAvatar(name: "B", tint: .indigo)
                Spacer()
                Button {} label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.red, in: .circle)
                        .overlay(Circle().strokeBorder(Color.red.opacity(0.3), lineWidth: 6).padding(-6))
                }
                .buttonStyle(.plain)
                .help("Hold to speak")
            }
            Text("Ask a question out loud. The hosts will answer using your sources, then pick up where they left off.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.purple.opacity(0.07), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.purple.opacity(0.25)))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var transcriptList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Transcript")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
                ForEach(transcript) { line in
                    let current = line.id == currentLine
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(duration(line.start))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .frame(width: 34, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.host)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(line.host.hasSuffix("A") ? Color.purple : Color.indigo)
                            Text(line.text)
                                .font(.callout)
                                .foregroundStyle(current ? .primary : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(current ? Color.purple.opacity(0.1) : Color.clear, in: .rect(cornerRadius: 8))
                    .contentShape(.rect)
                    .help("Jump to \(duration(line.start))")
                }
            }
            .padding(14)
        }
    }

    private func speedLabel(_ s: Double) -> String {
        s == 1 ? "1×" : String(format: "%g×", s)
    }
}

/// AudioWaveform draws deterministic bars, filled up to fraction.
private struct AudioWaveform: View {
    var fraction: Double
    var bars = 64
    var tint: Color = .purple
    var playhead = true

    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 2
            let w = (size.width - gap * CGFloat(bars - 1)) / CGFloat(bars)
            for i in 0..<bars {
                let x = Double(i)
                let h = 0.18 + 0.82 * abs(sin(x * 0.71) * cos(x * 0.23 + 1) * 0.8 + sin(x * 2.3) * 0.2)
                let bh = max(3, size.height * h)
                let r = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - bh) / 2, width: w, height: bh)
                let played = (Double(i) + 0.5) / Double(bars) <= fraction
                ctx.fill(Path(roundedRect: r, cornerRadius: w / 2),
                         with: .color(played ? tint : Color.secondary.opacity(0.3)))
            }
            guard playhead else { return }
            let px = size.width * fraction
            ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: size.height)), with: .color(.primary))
        }
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Int(fraction * 100)) percent")
    }
}

private struct AudioHostAvatar: View {
    var name: String
    var tint: Color

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().fill(tint.opacity(0.18))
                Image(systemName: "person.fill").foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)
            Text("Host \(name)").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private struct AudioGeneratingView: View {
    var progress: Double
    var stage: String

    var body: some View {
        VStack(spacing: 14) {
            AudioWaveform(fraction: 0, tint: .purple, playhead: false)
                .frame(width: 220, height: 40)
                .opacity(0.6)
            Text("Generating your Audio Overview")
                .font(.headline)
            ProgressView(value: progress)
                .frame(width: 240)
            Text("\(stage)… \(Int(progress * 100))%")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Text("This can take a few minutes. You can leave this page; we'll let you know when it's ready.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
            Button("Cancel") {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

// MARK: - Mini player

/// AudioMiniPlayer is the compact bar at the bottom of the window while
/// an Audio Overview plays.
struct AudioMiniPlayer: View {
    var artifact: Artifact
    var position: Double
    var isPlaying = true

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in
                Rectangle().fill(Color.purple)
                    .frame(width: g.size.width * (artifact.length > 0 ? position / artifact.length : 0))
            }
            .frame(height: 2)
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .foregroundStyle(.purple)
                    .frame(width: 28, height: 28)
                    .background(Color.purple.opacity(0.14), in: .rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(artifact.title).font(.callout.weight(.medium)).lineLimit(1)
                    Text("\(duration(position)) / \(duration(artifact.length))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {} label: { Image(systemName: "gobackward.10") }
                    .help("Back 10 seconds")
                Button {} label: { Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 18) }
                    .help(isPlaying ? "Pause" : "Play")
                Button {} label: { Image(systemName: "goforward.10") }
                    .help("Forward 10 seconds")
                Divider().frame(height: 20)
                Button {} label: { Image(systemName: "text.quote") }
                    .help("Show transcript")
                Button {} label: { Image(systemName: "xmark") }
                    .help("Close player")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 14))
            .padding(.horizontal, 14)
            .frame(height: 48)
        }
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: - Previews

private let audioSample = SampleData.artifacts[0]

#Preview("Audio · Playing") {
    AudioOverviewPlayer(artifact: audioSample, transcript: SampleData.transcript, position: 21, isPlaying: true)
        .frame(width: 420, height: 720)
}

#Preview("Audio · Paused") {
    AudioOverviewPlayer(artifact: audioSample, transcript: SampleData.transcript, position: 0)
        .frame(width: 420, height: 720)
}

#Preview("Audio · Interactive") {
    AudioOverviewPlayer(artifact: audioSample, transcript: SampleData.transcript, position: 36,
                        isPlaying: false, interactive: true)
        .frame(width: 420, height: 720)
}

#Preview("Audio · Generating") {
    var a = audioSample
    a.state = .creating(progress: 0.35, stage: "Writing the script")
    return AudioOverviewPlayer(artifact: a, transcript: [], position: 0)
        .frame(width: 420, height: 520)
}

#Preview("Audio · Failed") {
    var a = audioSample
    a.state = .failed("Generation failed: you've reached today's limit of 3 Audio Overviews. Try again tomorrow.")
    return AudioOverviewPlayer(artifact: a, transcript: [], position: 0)
        .frame(width: 420, height: 520)
}

#Preview("Audio · Mini Player") {
    VStack(spacing: 0) {
        Color.clear
        AudioMiniPlayer(artifact: audioSample, position: 312)
    }
    .frame(width: 720, height: 120)
    .background(.background)
}
