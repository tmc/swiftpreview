// Citations draws the card a citation marker opens and the list of every
// citation in a reply.

import SwiftUI

/// CitationCard is the popover content for a citation marker: the source,
/// the page, the excerpt the answer relied on, and a way to open the
/// passage. A nil source means the source was removed from the notebook.
struct CitationCard: View {
    var citation: Citation
    var source: Source?
    var onOpen: () -> Void = {}

    private var passage: Passage? {
        guard let id = citation.passageID else { return nil }
        return source?.passages.first { $0.id == id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if source == nil {
                Label("This source was removed from the notebook. The excerpt is kept with the reply.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let passage {
                Text(passage.heading)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            citationExcerptText(citation.excerpt)
                .font(.callout)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
                .overlay(alignment: .leading) {
                    Rectangle().fill(Color.accentColor).frame(width: 3)
                        .clipShape(.rect(cornerRadius: 1.5))
                }
                .textSelection(.enabled)
            if citation.confidence < 0.6 {
                Label("This passage may only partly support the cited sentence. Check the source before relying on it.",
                      systemImage: "questionmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                CitationConfidence(value: citation.confidence)
                Spacer()
                Button("Open in Source", systemImage: "arrow.up.forward.square", action: onOpen)
                    .controlSize(.small)
                    .disabled(source == nil)
                    .help(source == nil ? "The source is no longer in this notebook" : "Show this passage in the source viewer")
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            CitationMarker(number: citation.number, active: true)
            if let source {
                SourceIcon(type: source.type, size: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Text(locationLine(source))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Image(systemName: "doc.badge.ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Removed source")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("Citation \(citation.number)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func locationLine(_ s: Source) -> String {
        var parts = [s.type.label]
        if let page = passage?.page { parts.append("Page \(page)") }
        return parts.joined(separator: " · ")
    }
}

/// citationExcerptText joins excerpt segments, bolding and highlighting
/// the emphasized ones.
func citationExcerptText(_ segments: [CitationSegment]) -> Text {
    var s = AttributedString()
    for seg in segments {
        var a = AttributedString(seg.text)
        if seg.emphasized {
            a.font = .callout.weight(.semibold)
            a.backgroundColor = Color.yellow.opacity(0.28)
        } else {
            a.foregroundColor = .secondary
        }
        s += a
    }
    return Text(s)
}

/// CitationConfidence shows how strongly a passage supports the answer.
private struct CitationConfidence: View {
    var value: Double

    private var level: (label: String, tint: Color, bars: Int) {
        switch value {
        case 0.85...: ("Strong match", .green, 3)
        case 0.6..<0.85: ("Good match", .blue, 2)
        default: ("Weak match", .orange, 1)
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(i < level.bars ? level.tint : Color.secondary.opacity(0.25))
                        .frame(width: 3, height: CGFloat(5 + i * 3))
                }
            }
            Text("\(level.label) · \(Int((value * 100).rounded()))%")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .help("How closely this passage matches the cited sentence")
    }
}

/// CitationsList lists every citation of a model reply, grouped in marker
/// order, for the reply's "Sources" disclosure.
struct CitationsList: View {
    var message: ChatMessage
    var workspace: Workspace
    var onSelect: (Citation) -> Void = { _ in }

    private var sourceCount: Int { Set(message.citations.map(\.sourceID)).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(title: "Citations",
                       subtitle: "\(message.citations.count) from \(sourceCount) \(sourceCount == 1 ? "source" : "sources")")
            Divider()
            if message.citations.isEmpty {
                ContentUnavailableView("No Citations", systemImage: "quote.bubble",
                                       description: Text("This reply didn't cite any sources."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(message.citations) { c in
                            row(c)
                            Divider().padding(.leading, 40)
                        }
                    }
                }
            }
        }
    }

    private func row(_ c: Citation) -> some View {
        let source = workspace.source(c.sourceID)
        let page = c.passageID.flatMap { id in source?.passages.first { $0.id == id }?.page }
        return Button { onSelect(c) } label: {
            HStack(alignment: .top, spacing: 10) {
                CitationMarker(number: c.number)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let source {
                            SourceIcon(type: source.type, size: 16)
                            Text(source.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        } else {
                            Text("Removed source").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                        }
                        if let page {
                            Text("p. \(page)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if c.confidence < 0.6 {
                            Pill(text: "Weak", tint: .orange)
                        }
                    }
                    citationExcerptText(c.excerpt)
                        .font(.callout)
                        .lineLimit(3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open in Source") { onSelect(c) }
            Button("Copy Excerpt") {}
        }
    }
}

private let citationsLowConfidence = Citation(
    number: 4, sourceID: "s-transcript", confidence: 0.41,
    excerpt: [
        CitationSegment(text: "CAPCOM: Roger. We got — we're GO on that alarm. "),
        CitationSegment(text: "Same type, we're GO.", emphasized: true),
    ])

#Preview("Citations · Card") {
    let ws = Workspace()
    let c = SampleData.messages[1].citations[0]
    CitationCard(citation: c, source: ws.source(c.sourceID))
        .frame(width: 360, height: 290)
        .background(.background)
}

#Preview("Citations · Card Low Confidence") {
    let ws = Workspace()
    CitationCard(citation: citationsLowConfidence, source: ws.source(citationsLowConfidence.sourceID))
        .frame(width: 360, height: 260)
        .background(.background)
}

#Preview("Citations · Card Removed Source") {
    CitationCard(citation: SampleData.messages[1].citations[2], source: nil)
        .frame(width: 360, height: 290)
        .background(.background)
}

#Preview("Citations · List") {
    var m = SampleData.messages[1]
    m.citations.append(citationsLowConfidence)
    return CitationsList(message: m, workspace: Workspace())
        .frame(width: 420, height: 480)
        .background(.background)
}
