// Library is the app's home window: every notebook the person owns, has
// starred, or can open because someone shared it, plus the sheets that
// create and rename notebooks.

import SwiftUI

/// LibraryLayout is how NotebookLibraryView arranges notebooks.
enum LibraryLayout: String, Hashable, CaseIterable, Identifiable {
    case grid, list
    var id: Self { self }
    var symbol: String { self == .grid ? "square.grid.2x2" : "list.bullet" }
    var label: String { rawValue.capitalized }
}

/// LibrarySection groups notebooks on the library page. Each notebook
/// appears in exactly one section.
enum LibrarySection: String, Hashable, CaseIterable, Identifiable {
    case starred, recent, shared, featured
    var id: Self { self }

    var title: String {
        switch self {
        case .starred: "Starred"
        case .recent: "Recent"
        case .shared: "Shared with me"
        case .featured: "Featured"
        }
    }

    static func of(_ n: Notebook) -> LibrarySection {
        if n.featured { return .featured }
        if n.starred { return .starred }
        if n.role != .owner { return .shared }
        return .recent
    }
}

/// NotebookLibraryView is the home window content: a grid or table of
/// notebooks grouped into Starred, Recent, Shared with me, and Featured.
struct NotebookLibraryView: View {
    var library: Library
    var onOpen: (Notebook) -> Void = { _ in }
    var onNew: () -> Void = {}

    @State private var layout: LibraryLayout
    @State private var query: String

    init(library: Library, layout: LibraryLayout = .grid, query: String = "",
         onOpen: @escaping (Notebook) -> Void = { _ in }, onNew: @escaping () -> Void = {}) {
        self.library = library
        self.onOpen = onOpen
        self.onNew = onNew
        _layout = State(initialValue: layout)
        _query = State(initialValue: query)
    }

    private var matches: [Notebook] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let all = library.notebooks.sorted { $0.modified > $1.modified }
        if q.isEmpty { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    private var subtitle: String {
        switch library.state {
        case .loading: return "Loading…"
        case .failed: return "Offline"
        case .empty: return "No notebooks yet"
        case .loaded:
            let n = library.notebooks.count
            if !query.isEmpty { return "\(matches.count) of \(n) notebooks" }
            return n == 1 ? "1 notebook" : "\(n) notebooks"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            LibraryHeader(subtitle: subtitle, layout: $layout, query: $query, onNew: onNew)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.background)
        .navigationTitle("Notebooks")
        .searchable(text: $query, prompt: "Search notebooks")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Notebook", systemImage: "plus", action: onNew)
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch library.state {
        case .loading:
            LibraryLoadingGrid()
        case .failed(let f):
            FailureView(failure: f)
        case .empty:
            LibraryFirstRun(onNew: onNew)
        case .loaded:
            if library.notebooks.isEmpty {
                LibraryFirstRun(onNew: onNew)
            } else if matches.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if layout == .grid {
                LibraryGrid(notebooks: matches, showNewCard: query.isEmpty, onOpen: onOpen, onNew: onNew)
            } else {
                LibraryTable(notebooks: matches, onOpen: onOpen)
            }
        }
    }
}

// MARK: - Header

private struct LibraryHeader: View {
    var subtitle: String
    @Binding var layout: LibraryLayout
    @Binding var query: String
    var onNew: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Notebooks").font(.title2.weight(.semibold))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search notebooks", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 7)
            .frame(width: 210, height: 24)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 6))

            Picker("Layout", selection: $layout) {
                ForEach(LibraryLayout.allCases) { l in
                    Image(systemName: l.symbol).help("View as \(l.label)").tag(l)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Button(action: onNew) {
                Label("New Notebook", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("n", modifiers: .command)
            .help("Create a notebook (⌘N)")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

// MARK: - Grid

private struct LibraryGrid: View {
    var notebooks: [Notebook]
    var showNewCard: Bool
    var onOpen: (Notebook) -> Void
    var onNew: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 196, maximum: 260), spacing: 14)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(LibrarySection.allCases) { section in
                    let items = notebooks.filter { LibrarySection.of($0) == section }
                    let withNew = section == .recent && showNewCard
                    if !items.isEmpty || withNew {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(section.title).font(.headline)
                                Text("\(items.count)").font(.subheadline).foregroundStyle(.tertiary)
                            }
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                                if withNew { LibraryNewCard(onNew: onNew) }
                                ForEach(items) { n in
                                    LibraryCard(notebook: n)
                                        .onTapGesture(count: 2) { onOpen(n) }
                                        .contextMenu { LibraryNotebookMenu(notebook: n, onOpen: onOpen) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }
}

private struct LibraryCard: View {
    var notebook: Notebook

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                EmojiTile(notebook: notebook, size: 42)
                Spacer()
                Button {} label: {
                    Image(systemName: notebook.starred ? "star.fill" : "star")
                        .foregroundStyle(notebook.starred ? Color.yellow : Color.secondary.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help(notebook.starred ? "Remove from Starred" : "Add to Starred")
            }
            Text(notebook.title)
                .font(.headline)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                Text("\(notebook.sourceCount) sources · \(relative(notebook.modified))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                LibraryBadge(notebook: notebook)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(notebook.tint.opacity(0.05), in: .rect(cornerRadius: 12))
        .background(.background, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
        .contentShape(.rect(cornerRadius: 12))
        .help(notebook.title)
    }
}

/// LibraryBadge marks notebooks shared by or with the person.
private struct LibraryBadge: View {
    var notebook: Notebook

    var body: some View {
        if notebook.featured {
            Pill(text: "Featured", symbol: "sparkles", tint: .purple)
        } else if notebook.role != .owner {
            Pill(text: notebook.role.label, symbol: notebook.role == .viewer ? "eye" : "pencil", tint: .secondary)
        } else if notebook.sharedWith > 0 {
            Pill(text: "Shared", symbol: "person.2.fill", tint: .blue)
                .help("Shared with \(notebook.sharedWith) people")
        }
    }
}

private struct LibraryNewCard: View {
    var onNew: () -> Void

    var body: some View {
        Button(action: onNew) {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 42, height: 42)
                    .background(Color.accentColor.opacity(0.12), in: .circle)
                Text("New Notebook").font(.headline)
            }
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: 124)
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .foregroundStyle(Color.accentColor.opacity(0.45)))
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help("Create a notebook (⌘N)")
    }
}

private struct LibraryNotebookMenu: View {
    var notebook: Notebook
    var onOpen: (Notebook) -> Void

    var body: some View {
        Button("Open") { onOpen(notebook) }
        Button("Open in New Window") {}
        Divider()
        Button(notebook.starred ? "Remove from Starred" : "Add to Starred") {}
        if notebook.role == .owner {
            Button("Rename…") {}
            Button("Share…") {}
        }
        Button("Copy Link") {}
        Divider()
        if notebook.role == .owner {
            Button("Delete Notebook…", role: .destructive) {}
        } else {
            Button("Remove from Library", role: .destructive) {}
        }
    }
}

// MARK: - List

private struct LibraryTable: View {
    var notebooks: [Notebook]
    var onOpen: (Notebook) -> Void

    var body: some View {
        Table(notebooks) {
            TableColumn("Title") { n in
                HStack(spacing: 8) {
                    EmojiTile(notebook: n, size: 22)
                    Text(n.title).lineLimit(1)
                    if n.starred {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                    }
                    if n.featured {
                        Pill(text: "Featured", symbol: "sparkles", tint: .purple)
                    }
                }
                .contextMenu { LibraryNotebookMenu(notebook: n, onOpen: onOpen) }
            }
            .width(min: 240, ideal: 340)
            TableColumn("Sources") { n in
                Text("\(n.sourceCount)").monospacedDigit().foregroundStyle(.secondary)
            }
            .width(70)
            TableColumn("Role") { n in
                HStack(spacing: 4) {
                    Text(n.role.label)
                    if n.role == .owner && n.sharedWith > 0 {
                        Image(systemName: "person.2.fill").font(.caption).foregroundStyle(.blue)
                            .help("Shared with \(n.sharedWith) people")
                    }
                }
                .foregroundStyle(.secondary)
            }
            .width(90)
            TableColumn("Modified") { n in
                Text(relative(n.modified)).foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 120)
        }
    }
}

// MARK: - Placeholders

private struct LibraryLoadingGrid: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 4).frame(width: 80, height: 12)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 196, maximum: 260), spacing: 14)], spacing: 14) {
                ForEach(0..<8, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 10) {
                        RoundedRectangle(cornerRadius: 10).frame(width: 42, height: 42)
                        RoundedRectangle(cornerRadius: 4).frame(width: [150, 120, 170, 110][i % 4], height: 12)
                        RoundedRectangle(cornerRadius: 4).frame(width: 100, height: 9).opacity(0.6)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
                }
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading notebooks…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.quaternary)
        .padding(20)
        .accessibilityLabel("Loading notebooks")
    }
}

private struct LibraryFirstRun: View {
    var onNew: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: -10) {
                ForEach(Array(["📚", "🚀", "🧬"].enumerated()), id: \.offset) { i, e in
                    Text(e)
                        .font(.system(size: 30))
                        .frame(width: 60, height: 60)
                        .background(.background, in: .rect(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
                        .rotationEffect(.degrees(Double(i - 1) * 8))
                        .zIndex(i == 1 ? 1 : 0)
                }
            }
            VStack(spacing: 6) {
                Text("Create your first notebook").font(.title2.weight(.semibold))
                Text("Add PDFs, Google Docs, websites, and YouTube videos. NotebookLM answers questions about them with citations, and turns them into Audio Overviews, slides, and study guides.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            Button(action: onNew) {
                Label("New Notebook", systemImage: "plus").padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut("n", modifiers: .command)
            HStack(spacing: 18) {
                ForEach([SourceType.localFile, .googleDocs, .webPage, .youtube, .audio], id: \.self) { t in
                    VStack(spacing: 4) {
                        SourceIcon(type: t, size: 28)
                        Text(t.label).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 6)
        }
        .padding(40)
    }
}

// MARK: - Sheets

private let libraryEmojis = [
    "📓", "📚", "🚀", "🧬", "🌍", "🎙️", "🍞", "🐹",
    "🎭", "🧠", "💡", "🔬", "📈", "🏛️", "🎵", "🌱",
    "⚖️", "🧪", "🗺️", "💻", "🩺", "✈️", "🎨", "☕️",
]

/// LibraryEmojiPicker is a grid of notebook emoji.
private struct LibraryEmojiPicker: View {
    @Binding var emoji: String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 8), spacing: 6) {
            ForEach(libraryEmojis, id: \.self) { e in
                Button { emoji = e } label: {
                    Text(e)
                        .font(.system(size: 20))
                        .frame(width: 36, height: 36)
                        .background(e == emoji ? Color.accentColor.opacity(0.16) : Color.clear, in: .rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(e == emoji ? Color.accentColor : Color.clear, lineWidth: 2))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Emoji \(e)")
            }
        }
    }
}

/// NewNotebookSheet is the content of the New Notebook sheet.
struct NewNotebookSheet: View {
    var onCancel: () -> Void
    var onCreate: (_ title: String, _ emoji: String, _ addSources: Bool) -> Void

    @State private var title: String
    @State private var emoji: String
    @State private var addSources: Bool

    init(title: String = "", emoji: String = "📓", addSources: Bool = true,
         onCancel: @escaping () -> Void = {},
         onCreate: @escaping (_ title: String, _ emoji: String, _ addSources: Bool) -> Void = { _, _, _ in }) {
        _title = State(initialValue: title)
        _emoji = State(initialValue: emoji)
        _addSources = State(initialValue: addSources)
        self.onCancel = onCancel
        self.onCreate = onCreate
    }

    private var trimmed: String { title.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Text(emoji)
                    .font(.system(size: 26))
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text("New Notebook").font(.title3.weight(.semibold))
                    Text("Give it a name and an emoji. You can change both later.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    Text("Title:").gridColumnAlignment(.trailing)
                    TextField("Title", text: $title, prompt: Text("Untitled notebook"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                }
                GridRow(alignment: .top) {
                    Text("Emoji:").padding(.top, 9)
                    LibraryEmojiPicker(emoji: $emoji)
                }
                GridRow(alignment: .top) {
                    Text("Then:")
                    Picker("Then", selection: $addSources) {
                        Text("Add sources now").tag(true)
                        Text("Start with an empty notebook").tag(false)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(addSources ? "Create and Add Sources" : "Create") {
                    onCreate(trimmed.isEmpty ? "Untitled notebook" : trimmed, emoji, addSources)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

/// RenameNotebookSheet is the content of the Rename sheet.
struct RenameNotebookSheet: View {
    var notebook: Notebook
    var onCancel: () -> Void
    var onSave: (_ title: String, _ emoji: String) -> Void

    @State private var title: String
    @State private var emoji: String

    init(notebook: Notebook, onCancel: @escaping () -> Void = {},
         onSave: @escaping (_ title: String, _ emoji: String) -> Void = { _, _ in }) {
        self.notebook = notebook
        self.onCancel = onCancel
        self.onSave = onSave
        _title = State(initialValue: notebook.title)
        _emoji = State(initialValue: notebook.emoji)
    }

    private var trimmed: String { title.trimmingCharacters(in: .whitespaces) }
    private var changed: Bool { trimmed != notebook.title || emoji != notebook.emoji }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rename Notebook").font(.title3.weight(.semibold))
            HStack(spacing: 10) {
                Text(emoji)
                    .font(.system(size: 20))
                    .frame(width: 34, height: 34)
                    .background(notebook.tint.opacity(0.16), in: .rect(cornerRadius: 8))
                TextField("Title", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
            }
            LibraryEmojiPicker(emoji: $emoji)
            if trimmed.isEmpty {
                Label("A notebook needs a title.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.red)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save") { onSave(trimmed, emoji) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || !changed)
            }
        }
        .padding(20)
    }
}

// MARK: - Previews

#Preview("Library") {
    NotebookLibraryView(library: Library())
        .frame(width: 1000, height: 780)
}

#Preview("Library · List") {
    NotebookLibraryView(library: Library(), layout: .list)
        .frame(width: 1000, height: 520)
}

#Preview("Library · Search") {
    NotebookLibraryView(library: Library(), query: "apollo")
        .frame(width: 1000, height: 420)
}

#Preview("Library · No Results") {
    NotebookLibraryView(library: Library(), query: "quantum")
        .frame(width: 1000, height: 520)
}

#Preview("Library · Empty") {
    NotebookLibraryView(library: Library(notebooks: [], state: .empty))
        .frame(width: 1000, height: 640)
}

#Preview("Library · Loading") {
    NotebookLibraryView(library: Library(notebooks: [], state: .loading))
        .frame(width: 1000, height: 560)
}

#Preview("Library · Error") {
    NotebookLibraryView(library: Library(notebooks: [], state: .failed(.offline)))
        .frame(width: 1000, height: 560)
}

#Preview("Library · New Notebook") {
    NewNotebookSheet(title: "Moon Landing Oral Histories", emoji: "🚀")
        .frame(width: 500, height: 440)
        .background(.background)
}

#Preview("Library · New Notebook · Blank") {
    NewNotebookSheet(addSources: false)
        .frame(width: 500, height: 440)
        .background(.background)
}

#Preview("Library · Rename") {
    RenameNotebookSheet(notebook: SampleData.notebooks[0])
        .frame(width: 440, height: 340)
        .background(.background)
}

#Preview("Library · Rename · Empty Title") {
    RenameNotebookSheet(notebook: {
        var n = SampleData.notebooks[0]
        n.title = ""
        return n
    }())
    .frame(width: 440, height: 340)
    .background(.background)
}
