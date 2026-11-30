// Slides shows a generated slide deck: a thumbnail rail, the current
// slide, export, and presenting. SlideFace draws one slide and is also
// used by the Video Overview player.

import SwiftUI

// MARK: - Slide face

/// SlideFace draws slide as a 16:9 page. It lays the slide out at a fixed
/// design size and scales it to fit, so thumbnails and full-size slides
/// match.
struct SlideFace: View {
    var slide: Slide
    var number: Int
    var total: Int

    private static let design = CGSize(width: 640, height: 360)

    var body: some View {
        GeometryReader { g in
            page
                .frame(width: Self.design.width, height: Self.design.height)
                .scaleEffect(g.size.width / Self.design.width, anchor: .topLeading)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityElement(children: .combine)
    }

    private var page: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.10, green: 0.13, blue: 0.28), Color(red: 0.18, green: 0.12, blue: 0.36)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: slide.symbol)
                .font(.system(size: 120, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.14))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 44)
                .padding(.bottom, 58)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: slide.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color(red: 0.98, green: 0.72, blue: 0.30))
                    Rectangle()
                        .fill(Color(red: 0.98, green: 0.72, blue: 0.30))
                        .frame(width: 40, height: 3)
                }
                .padding(.bottom, 16)
                Text(slide.title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .padding(.bottom, 22)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(slide.bullets, id: \.self) { b in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle()
                                .fill(Color(red: 0.98, green: 0.72, blue: 0.30))
                                .frame(width: 7, height: 7)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(b)
                                .font(.system(size: 19))
                                .foregroundStyle(.white.opacity(0.88))
                        }
                    }
                }
                .frame(maxWidth: 400, alignment: .leading)
                Spacer(minLength: 0)
                HStack {
                    Text("Apollo Guidance Computer")
                    Spacer()
                    Text("\(number) / \(total)").monospacedDigit()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.horizontal, 44)
            .padding(.vertical, 36)
        }
    }
}

// MARK: - Deck

/// SlideDeckView shows a slide deck artifact: thumbnails on the left and
/// the selected slide at full size.
struct SlideDeckView: View {
    var artifact: Artifact
    var slides: [Slide]

    @State private var current: Int

    init(artifact: Artifact, slides: [Slide], current: Int = 0) {
        self.artifact = artifact
        self.slides = slides
        _current = State(initialValue: current)
    }

    var body: some View {
        VStack(spacing: 0) {
            deckHeader
            Divider()
            Group {
                switch artifact.state {
                case .creating(let progress, let stage):
                    SlidesGenerating(progress: progress, stage: stage, count: slides.count)
                case .failed(let message):
                    FailureView(failure: Failure(title: "Couldn't create slides", message: message,
                                                 symbol: "rectangle.on.rectangle.slash"))
                case .ready, .suggested:
                    if slides.isEmpty {
                        ContentUnavailableView {
                            Label("No slides", systemImage: "rectangle.on.rectangle.angled")
                        } description: {
                            Text("This deck has no slides. Regenerate it with more sources selected, or describe what the deck should cover.")
                        } actions: {
                            Button("Regenerate") {}
                        }
                    } else {
                        deck
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }

    private var deckSubtitle: String {
        let detail = artifact.state.isCreating ? "Generating" : "\(slides.count) slides"
        return "\(detail) · \(artifact.sourceCount) sources · \(relative(artifact.created))"
    }

    private var deckHeader: some View {
        HStack(spacing: 10) {
            Image(systemName: ArtifactType.slides.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.orange)
                .frame(width: 30, height: 30)
                .background(Color.orange.opacity(0.14), in: .rect(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text(artifact.title).font(.headline).lineLimit(1)
                Text(deckSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Menu {
                Button("PDF Document (.pdf)") {}
                Button("PowerPoint (.pptx)") {}
                Divider()
                Button("Copy to Google Slides") {}
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .fixedSize()
            .help("Export the deck")
            Button {} label: {
                Label("Present", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: [.command, .option])
            .help("Present from the current slide")
        }
        .disabled(artifact.state != .ready || slides.isEmpty)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var deck: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(Array(slides.enumerated()), id: \.element.id) { i, s in
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(i + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(i == current ? .primary : .secondary)
                                .frame(width: 14, alignment: .trailing)
                            SlideFace(slide: s, number: i + 1, total: slides.count)
                                .overlay(RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(i == current ? Color.accentColor : Color.secondary.opacity(0.25),
                                                  lineWidth: i == current ? 3 : 1))
                        }
                        .contentShape(.rect)
                        .onTapGesture { current = i }
                        .contextMenu {
                            Button("Ask About This Slide") {}
                            Button("Copy Text") {}
                        }
                    }
                }
                .padding(12)
            }
            .frame(width: 168)
            .background(.quinary)

            Divider()

            VStack(spacing: 12) {
                Spacer(minLength: 0)
                SlideFace(slide: slides[current], number: current + 1, total: slides.count)
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                Spacer(minLength: 0)
                HStack {
                    Button {} label: { Image(systemName: "chevron.left") }
                        .disabled(current == 0)
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .help("Previous slide")
                    Text("Slide \(current + 1) of \(slides.count)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 110)
                    Button {} label: { Image(systemName: "chevron.right") }
                        .disabled(current == slides.count - 1)
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .help("Next slide")
                }
                .buttonStyle(.borderless)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct SlidesGenerating: View {
    var progress: Double
    var stage: String
    var count: Int

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Double(i) / 4 < progress ? Color.orange.opacity(0.35) : Color.secondary.opacity(0.15))
                        .frame(width: 64, height: 36)
                }
            }
            Text("Building your slide deck").font(.headline)
            ProgressView(value: progress).frame(width: 260)
            Text("\(stage)… \(Int(progress * 100))%")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Text("Slides usually take 2–4 minutes. You can keep chatting in the meantime.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Cancel") {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Previews

private let slidesSample = SampleData.artifacts[2]

#Preview("Slides") {
    SlideDeckView(artifact: slidesSample, slides: SampleData.slides, current: 2)
        .frame(width: 760, height: 520)
}

#Preview("Slides · Generating") {
    var a = slidesSample
    a.state = .creating(progress: 0.55, stage: "Designing slide 7 of 12")
    return SlideDeckView(artifact: a, slides: [])
        .frame(width: 760, height: 520)
}

#Preview("Slides · Failed") {
    var a = slidesSample
    a.state = .failed("The selected sources didn't contain enough text to build slides. Select at least one document source and try again.")
    return SlideDeckView(artifact: a, slides: [])
        .frame(width: 760, height: 520)
}

#Preview("Slides · Empty") {
    SlideDeckView(artifact: slidesSample, slides: [])
        .frame(width: 760, height: 520)
}

#Preview("Slides · Face") {
    SlideFace(slide: SampleData.slides[0], number: 1, total: 5)
        .padding(20)
        .frame(width: 680, height: 420)
        .background(.background)
}
