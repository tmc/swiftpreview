// Video plays a Video Overview: narrated slides with chapters. The player
// surface draws the current slide with SlideFace (Slides.swift).

import SwiftUI

/// VideoOverviewView plays a Video Overview artifact. Each slide is a
/// chapter of equal length; position is the playback time in seconds.
struct VideoOverviewView: View {
    var artifact: Artifact
    var slides: [Slide]

    @State private var position: Double
    @State private var playing: Bool

    init(artifact: Artifact, slides: [Slide], position: Double = 0, isPlaying: Bool = false) {
        self.artifact = artifact
        self.slides = slides
        _position = State(initialValue: position)
        _playing = State(initialValue: isPlaying)
    }

    private var chapterLength: Double {
        slides.isEmpty ? 0 : artifact.length / Double(slides.count)
    }

    private var currentChapter: Int {
        guard chapterLength > 0 else { return 0 }
        return min(slides.count - 1, Int(position / chapterLength))
    }

    var body: some View {
        VStack(spacing: 0) {
            videoHeader
            Divider()
            Group {
                switch artifact.state {
                case .creating(let progress, let stage):
                    VideoGenerating(progress: progress, stage: stage)
                case .failed(let message):
                    FailureView(failure: Failure(title: "Couldn't create Video Overview", message: message,
                                                 symbol: "play.slash"))
                case .ready, .suggested:
                    if slides.isEmpty {
                        ContentUnavailableView("No video", systemImage: "play.rectangle",
                                               description: Text("This Video Overview has no chapters."))
                    } else {
                        player
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }

    private var videoHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: ArtifactType.video.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.pink)
                .frame(width: 30, height: 30)
                .background(Color.pink.opacity(0.14), in: .rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text(artifact.title).font(.headline).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if artifact.state == .ready {
                Button {} label: { Image(systemName: "arrow.down.circle") }
                    .buttonStyle(.borderless)
                    .help("Download video")
                Button {} label: { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
                    .help("Share")
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var subtitle: String {
        let detail = artifact.state.isCreating ? "Generating" : duration(artifact.length)
        return "\(detail) · \(artifact.sourceCount) sources · \(relative(artifact.created))"
    }

    private var player: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 10) {
                ZStack(alignment: .bottom) {
                    SlideFace(slide: slides[currentChapter], number: currentChapter + 1, total: slides.count)
                    if !playing {
                        Image(systemName: "play.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white)
                            .frame(width: 64, height: 64)
                            .background(.black.opacity(0.45), in: .circle)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Text(caption)
                        .font(.callout)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.6), in: .rect(cornerRadius: 5))
                        .padding(.bottom, 48)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)

                controls
            }
            .padding(16)
            .frame(maxWidth: .infinity)

            Divider()
            chapters
                .frame(width: 220)
        }
    }

    private var caption: String {
        let s = slides[currentChapter]
        return s.bullets.first.map { "\(s.title): \($0)." } ?? s.title
    }

    private var controls: some View {
        VStack(spacing: 6) {
            VideoScrubber(fraction: artifact.length > 0 ? position / artifact.length : 0, chapters: slides.count)
                .frame(height: 14)
            HStack(spacing: 16) {
                Button { playing.toggle() } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 18)
                }
                .keyboardShortcut(.space, modifiers: [])
                .help(playing ? "Pause" : "Play")
                Button {} label: { Image(systemName: "gobackward.10") }
                    .help("Back 10 seconds")
                Button {} label: { Image(systemName: "goforward.10") }
                    .help("Forward 10 seconds")
                Text("\(duration(position)) / \(duration(artifact.length))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Menu("1×") {
                    Button("0.75×") {}
                    Button("1×") {}
                    Button("1.5×") {}
                    Button("2×") {}
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Playback speed")
                Button {} label: { Image(systemName: "captions.bubble.fill") }
                    .help("Hide captions")
                Button {} label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .keyboardShortcut("f", modifiers: [.command, .control])
                    .help("Enter full screen")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 14))
        }
    }

    private var chapters: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("Chapters")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                ForEach(Array(slides.enumerated()), id: \.element.id) { i, s in
                    let current = i == currentChapter
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: s.symbol)
                            .font(.system(size: 12))
                            .foregroundStyle(current ? Color.pink : Color.secondary)
                            .frame(width: 22, height: 22)
                            .background((current ? Color.pink : Color.secondary).opacity(0.12), in: .rect(cornerRadius: 5))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title)
                                .font(.callout.weight(current ? .semibold : .regular))
                                .lineLimit(2)
                            Text(duration(Double(i) * chapterLength))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(current ? Color.pink.opacity(0.1) : Color.clear, in: .rect(cornerRadius: 7))
                    .contentShape(.rect)
                    .onTapGesture { position = Double(i) * chapterLength }
                    .help("Jump to \(s.title)")
                }
            }
            .padding(10)
        }
    }
}

/// VideoScrubber is the timeline with a tick at each chapter start.
private struct VideoScrubber: View {
    var fraction: Double
    var chapters: Int

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25)).frame(height: 4)
                Capsule().fill(Color.pink).frame(width: w * fraction, height: 4)
                ForEach(1..<max(chapters, 1), id: \.self) { i in
                    Rectangle()
                        .fill(Color(nsColor: .windowBackgroundColor))
                        .frame(width: 2, height: 4)
                        .offset(x: w * Double(i) / Double(chapters) - 1)
                }
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
                    .frame(width: 12, height: 12)
                    .offset(x: w * fraction - 6)
            }
            .frame(maxHeight: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel("Playback position")
    }
}

private struct VideoGenerating: View {
    var progress: Double
    var stage: String

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: [.pink.opacity(0.25), .purple.opacity(0.25)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "film.stack")
                    .font(.system(size: 30))
                    .foregroundStyle(.pink)
            }
            .frame(width: 192, height: 108)
            Text("Generating your Video Overview").font(.headline)
            ProgressView(value: progress).frame(width: 260)
            Text("\(stage)… \(Int(progress * 100))%")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Text("Videos take up to 10 minutes. We'll notify you when it's ready.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Cancel") {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Previews

private let videoReady = Artifact(
    id: "a-video-ready", title: "Inside the Apollo Guidance Computer", type: .video, state: .ready,
    sourceCount: 6, created: Sample.ago(hours: 1), length: 412)

#Preview("Video") {
    VideoOverviewView(artifact: videoReady, slides: SampleData.slides, position: 180, isPlaying: true)
        .frame(width: 760, height: 480)
}

#Preview("Video · Paused") {
    VideoOverviewView(artifact: videoReady, slides: SampleData.slides)
        .frame(width: 760, height: 480)
}

#Preview("Video · Generating") {
    VideoOverviewView(artifact: SampleData.artifacts[1], slides: [])
        .frame(width: 760, height: 480)
}

#Preview("Video · Failed") {
    var a = videoReady
    a.state = .failed("Video generation timed out. Your sources are fine; this is usually temporary.")
    return VideoOverviewView(artifact: a, slides: [])
        .frame(width: 760, height: 480)
}
