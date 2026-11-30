// Checkpoint is the AI Elements Checkpoint: a point in the conversation
// you can return to. It is a separator Marker after a turn with a Restore
// button; Restore keeps that turn and drops every message after it.
//
// See https://ui.shadcn.com/docs/ai-elements/base/checkpoint and
// https://ui.shadcn.com/docs/components/base/marker.

import SwiftUI

/// CheckpointMarkerVariant is the Marker layout: an inline note, a row with
/// a bottom border, or a label centered between two rules.
enum CheckpointMarkerVariant { case inline, border, separator }

/// CheckpointMarker is shadcn's Marker: muted small text with an optional
/// 16pt icon, laid out by variant. Highlighted, its text and rules fade
/// toward the foreground.
struct CheckpointMarker<Content: View>: View {
    var variant: CheckpointMarkerVariant
    var systemImage: String?
    var highlighted: Bool
    let content: Content
    @Environment(\.theme) private var theme

    init(_ variant: CheckpointMarkerVariant = .inline, systemImage: String? = nil,
         highlighted: Bool = false, @ViewBuilder content: () -> Content) {
        self.variant = variant
        self.systemImage = systemImage
        self.highlighted = highlighted
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 8) {
            if variant == .separator { rule.padding(.trailing, 4) }
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 13))
                    .frame(width: 16, height: 16)
            }
            content.fixedSize(horizontal: variant == .separator, vertical: false)
            if variant == .separator { rule.padding(.leading, 4) }
        }
        .font(.ui(.sm))
        .foregroundStyle(highlighted ? theme.foreground : theme.mutedForeground)
        .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
        .padding(.bottom, variant == .border ? 8 : 0)
        .overlay(alignment: .bottom) {
            if variant == .border { Separator() }
        }
        .animation(Motion.hover, value: highlighted)
    }

    private var rule: some View {
        Rectangle()
            .fill(highlighted ? theme.mutedForeground.opacity(0.5) : theme.border)
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }
}

/// Checkpoint is a separator marker with a label and a Restore button.
/// Hovering it brightens the label and rules.
struct Checkpoint: View {
    var label: String
    var restore: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        CheckpointMarker(.separator, highlighted: hovering && isEnabled) {
            HStack(spacing: 8) {
                Text(label)
                Button("Restore", action: restore)
                    .buttonStyle(.shadcn(.outline, size: .xs))
                    .help("Keep this turn and drop every message after it")
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

// MARK: - Thread

/// CheckpointTurn is one message, optionally followed by a checkpoint.
struct CheckpointTurn: Identifiable {
    enum Role { case user, assistant }

    var id: Int
    var role: Role
    var text: String
    var checkpoint: String?
}

/// CheckpointThread is a conversation whose checkpoints restore it in place.
/// Turns fade in one after another; on Restore the dropped turns fade
/// out, the rest close up, and a note with the removed count slides in.
struct CheckpointThread: View {
    @State private var turns: [CheckpointTurn]
    @State private var restored: String?
    @State private var removed = 0
    private let original: [CheckpointTurn]
    @Environment(\.theme) private var theme

    init(_ turns: [CheckpointTurn]) {
        _turns = State(initialValue: turns)
        original = turns
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(turns.enumerated()), id: \.element.id) { i, turn in
                CheckpointTurnView(turn: turn)
                    .staggeredAppear(index: i)
                if let label = turn.checkpoint {
                    Checkpoint(label: label) { restore(to: turn) }
                        .disabled(turn.id == turns.last?.id)
                        .staggeredAppear(index: i)
                }
            }
            if let restored {
                CheckpointRestoredNote(label: restored, removed: removed, undo: undo)
                    .appearTransition(from: .top)
            }
        }
    }

    private func restore(to turn: CheckpointTurn) {
        withMotion(Motion.smooth) {
            let kept = turns.prefix { $0.id <= turn.id }
            removed += turns.count - kept.count
            turns = Array(kept)
            restored = turn.checkpoint
        }
    }

    private func undo() {
        withMotion(Motion.smooth) {
            turns = original
            restored = nil
            removed = 0
        }
    }
}

/// CheckpointRestoredNote is the marker after a restore: where the thread
/// went back to, how many messages it dropped, and Undo.
struct CheckpointRestoredNote: View {
    var label: String
    var removed: Int
    var undo: () -> Void

    var body: some View {
        CheckpointMarker(systemImage: "arrow.uturn.backward") {
            HStack(spacing: 6) {
                Text("Restored to \(label). \(removed) \(removed == 1 ? "message" : "messages") removed.")
                    .numericRoll(removed)
                Button("Undo", action: undo).buttonStyle(.shadcn(.link, size: .xs))
            }
        }
    }
}

/// CheckpointTurnView draws a user bubble or the assistant's plain reply.
struct CheckpointTurnView: View {
    var turn: CheckpointTurn
    @Environment(\.theme) private var theme

    var body: some View {
        switch turn.role {
        case .user:
            MessageRow(align: .end) { MessageBubble(turn.text, variant: .secondary) }
        case .assistant:
            Text(AttributedString.inlineMarkdown(turn.text))
                .lineSpacing(3)
                .foregroundStyle(theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Demo content

private let renameTurns = [
    CheckpointTurn(id: 0, role: .user, text: "Rename the `Store` interface to `Repository`."),
    CheckpointTurn(id: 1, role: .assistant,
                   text: "Renamed `Store` to `Repository` in `internal/store/store.go` and its 14 callers.",
                   checkpoint: "Store renamed"),
    CheckpointTurn(id: 2, role: .user, text: "Update the docs to match."),
    CheckpointTurn(id: 3, role: .assistant, text: "Updated `doc.go` and `README.md` to say `Repository`."),
]

private let migrationTurns = [
    CheckpointTurn(id: 0, role: .user, text: "Move the cache from `sync.Map` to a sharded map."),
    CheckpointTurn(id: 1, role: .assistant,
                   text: "Added `shardedMap` with 32 shards in `internal/cache/shard.go`. `BenchmarkGet` dropped from 41 to 18\u{00A0}ns/\u{2060}op.",
                   checkpoint: "Sharded map added"),
    CheckpointTurn(id: 2, role: .user, text: "Now make the shard count configurable."),
    CheckpointTurn(id: 3, role: .assistant,
                   text: "Added `WithShards(n int)`; it rounds `n` up to a power of two.",
                   checkpoint: "Shard count option"),
    CheckpointTurn(id: 4, role: .user, text: "Drop the power-of-two rounding."),
    CheckpointTurn(id: 5, role: .assistant,
                   text: "Removed it. The shard index is `hash % n` instead of a mask; `BenchmarkGet` is at 23\u{00A0}ns/\u{2060}op."),
]

/// CheckpointMarkers shows the Marker variants Checkpoint is built from.
struct CheckpointMarkers: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            CheckpointMarker(systemImage: "arrow.triangle.branch") {
                Text("Switched to branch `fix/pool-race`")
            }
            CheckpointMarker(.border, systemImage: "magnifyingglass") {
                Text("Explored 4 files")
            }
            CheckpointMarker { HStack(spacing: 8) { Spinner(size: 14); Text("Running `go test ./...`").shimmer() } }
            CheckpointMarker(.separator) { Text("Today") }
            CheckpointMarker(.separator) { Text("Conversation compacted") }
            CheckpointMarker(.separator) { Text("Worked for 42s") }
            Checkpoint(label: "Store renamed") {}
        }
    }
}

// MARK: - Previews

#Preview("Checkpoint") {
    CheckpointThread(renameTurns)
        .previewSurface(height: 260)
}

#Preview("Checkpoint · Several") {
    CheckpointThread(migrationTurns)
        .previewSurface(height: 380)
}

#Preview("Checkpoint · Restored") {
    VStack(alignment: .leading, spacing: 16) {
        ForEach(renameTurns.prefix(2)) { CheckpointTurnView(turn: $0) }
        Checkpoint(label: "Store renamed") {}.disabled(true)
        CheckpointMarker(systemImage: "arrow.uturn.backward") {
            Text("Restored to Store renamed. 2 messages removed.")
        }
    }
    .previewSurface(height: 240)
}

#Preview("Checkpoint · Markers") {
    CheckpointMarkers()
        .previewSurface(height: 300)
}
