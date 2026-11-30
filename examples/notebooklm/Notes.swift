// Notes lists a notebook's notes and edits one: notes a person wrote,
// chat replies saved as notes, and studio outputs saved as notes.

import SwiftUI

/// NotesPane lists the workspace's notes, newest first.
struct NotesPane: View {
    var workspace: Workspace
    var onOpen: (Note) -> Void = { _ in }

    @State private var selection = Set<String>()
    @State private var confirmingDelete = false

    private var notes: [Note] { workspace.notes.sorted { $0.modified > $1.modified } }
    private var state: ScreenState {
        workspace.notesState == .loaded && workspace.notes.isEmpty ? .empty : workspace.notesState
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Notes", subtitle: state == .loaded ? "\(workspace.notes.count)" : nil) {
                Button("Add Note", systemImage: "square.and.pencil") {}
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .help("Add a note (⇧⌘N)")
                    .disabled(state == .loading)
            }
            Divider()
            StateSwitch(state: state) {
                List(selection: $selection) {
                    ForEach(notes) { note in
                        HStack { NoteRow(note: note) }
                            .tag(note.id)
                            .contextMenu { menu(note) }
                    }
                }
                .listStyle(.inset)
                .onDeleteCommand { confirmingDelete = !selection.isEmpty }
                .confirmationDialog("Delete \(selection.count) notes?", isPresented: $confirmingDelete) {
                    Button("Delete", role: .destructive) {}
                }
            } empty: {
                ContentUnavailableView {
                    Label("No Notes Yet", systemImage: "note.text")
                } description: {
                    Text("Save a chat reply or write a note. Notes stay with this notebook and can become sources.")
                } actions: {
                    Button("Add Note", systemImage: "square.and.pencil") {}
                        .buttonStyle(.borderedProminent)
                }
            } loading: {
                SkeletonRows(count: 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
    }

    @ViewBuilder
    private func menu(_ note: Note) -> some View {
        Button("Open", systemImage: "arrow.up.forward.app") { onOpen(note) }
        Button("Convert to Source", systemImage: "doc.badge.plus") {}
        Button("Copy", systemImage: "doc.on.doc") {}
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) {}
    }
}

private struct NoteRow: View {
    var note: Note

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            NoteKindIcon(kind: note.kind)
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(note.content)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(relative(note.modified))
                    if note.kind == .savedResponse && note.citations > 0 {
                        Pill(text: "\(note.citations) citations", symbol: "quote.bubble", tint: .accentColor)
                    } else if note.kind == .studio {
                        Pill(text: note.kind.label, symbol: "sparkles", tint: .purple)
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct NoteKindIcon: View {
    var kind: NoteKind
    var size: CGFloat = 26

    private var tint: Color {
        switch kind {
        case .written: .yellow
        case .savedResponse: .blue
        case .studio: .purple
        }
    }

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.48, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.14), in: .rect(cornerRadius: size * 0.27))
            .help(kind.label)
    }
}

/// NoteEditor edits a note. Saved responses and studio notes are read-only
/// because their citations point into the reply that produced them.
struct NoteEditor: View {
    @Binding var note: Note
    var onConvert: () -> Void = {}
    var onDelete: () -> Void = {}

    private var readOnly: Bool { note.kind != .written }
    private var words: Int { note.content.split { $0.isWhitespace || $0.isNewline }.count }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                NoteKindIcon(kind: note.kind, size: 28)
                Group {
                    if readOnly {
                        Text(note.title).textSelection(.enabled)
                    } else {
                        TextField("Title", text: $note.title).textFieldStyle(.plain)
                    }
                }
                .font(.title2.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 10)

            if readOnly {
                Label(readOnlyNotice, systemImage: "lock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                ScrollView {
                    Text(note.content)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                }
            } else {
                TextEditor(text: $note.content)
                    .font(.body)
                    .lineSpacing(3)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 15)
                    .accessibilityLabel("Note text")
            }

            Divider()
            HStack(spacing: 8) {
                Text(footerText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Convert to Source", systemImage: "doc.badge.plus", action: onConvert)
                    .help("Add this note to the notebook's sources so chat can cite it")
                Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                    .labelStyle(.iconOnly)
                    .help("Delete note")
                    .keyboardShortcut(.delete, modifiers: .command)
            }
            .controlSize(.small)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.background)
    }

    private var readOnlyNotice: String {
        switch note.kind {
        case .savedResponse:
            "Saved responses can't be edited, so their \(note.citations) citations stay linked to the passages they quote. Convert it to a source to reuse the text."
        default:
            "Generated in Studio. Regenerate it in Studio to change it."
        }
    }

    private var footerText: String {
        "\(note.kind.label) · Edited \(relative(note.modified)) · \(words) words"
    }
}

/// NoteDeleteConfirmation is the content of the confirmation shown before
/// deleting several selected notes.
struct NoteDeleteConfirmation: View {
    var notes: [Note]
    var onDelete: () -> Void = {}
    var onCancel: () -> Void = {}

    private var savedCount: Int { notes.filter { $0.kind == .savedResponse }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "trash")
                    .font(.title2)
                    .foregroundStyle(.red)
                    .frame(width: 36, height: 36)
                    .background(Color.red.opacity(0.12), in: .rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Delete \(notes.count) notes?").font(.headline)
                    Text(savedCount > 0
                         ? "This can't be undone. \(savedCount) saved \(savedCount == 1 ? "response loses its" : "responses lose their") citations."
                         : "This can't be undone.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(notes) { n in
                    HStack(spacing: 8) {
                        NoteKindIcon(kind: n.kind, size: 20)
                        Text(n.title).lineLimit(1)
                        Spacer()
                        Text(relative(n.modified)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Delete \(notes.count) Notes", role: .destructive, action: onDelete)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

private func notesWorkspace(_ configure: (Workspace) -> Void = { _ in }) -> Workspace {
    let ws = Workspace()
    configure(ws)
    return ws
}

#Preview("Notes") {
    NotesPane(workspace: Workspace())
        .frame(width: 360, height: 520)
}

#Preview("Notes · Empty") {
    NotesPane(workspace: notesWorkspace { $0.notes = [] })
        .frame(width: 360, height: 520)
}

#Preview("Notes · Loading") {
    NotesPane(workspace: notesWorkspace { $0.notesState = .loading })
        .frame(width: 360, height: 520)
}

#Preview("Notes · Error") {
    NotesPane(workspace: notesWorkspace { $0.notesState = .failed(.server) })
        .frame(width: 360, height: 520)
}

#Preview("Notes · Editor") {
    @Previewable @State var note = SampleData.notes[0]
    NoteEditor(note: $note)
        .frame(width: 520, height: 460)
}

#Preview("Notes · Editor Saved Response") {
    @Previewable @State var note = Note(
        id: "n2", title: "1202 alarm: cause and recovery",
        content: SampleData.messages[1].text,
        kind: .savedResponse, modified: Sample.ago(hours: 3), citations: 3)
    NoteEditor(note: $note)
        .frame(width: 520, height: 460)
}

#Preview("Notes · Delete Confirmation") {
    NoteDeleteConfirmation(notes: Array(SampleData.notes.prefix(3)))
        .frame(width: 440, height: 300)
        .background(.background)
}
