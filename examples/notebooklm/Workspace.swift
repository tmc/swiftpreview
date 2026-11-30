// Workspace is the app shell: the scene, the menu bar commands, and the
// notebook window, a three-pane NavigationSplitView of notebooks, sources,
// and chat or notes, with the studio in an inspector.

import SwiftUI

// MARK: - Scene

/// NotebookLMApp declares the app's scenes. The example has no @main; a
/// real target adds it.
struct NotebookLMApp: App {
    @State private var library = Library()
    @State private var workspace = Workspace()

    var body: some Scene {
        WindowGroup("NotebookLM", id: "notebook") {
            NotebookWindow(library: library, workspace: workspace)
                .frame(minWidth: 980, minHeight: 620)
        }
        .commands { NotebookCommands() }

        Window("Notebooks", id: "library") {
            NotebookLibraryView(library: library)
        }
        .keyboardShortcut("0", modifiers: [.command, .shift])

        Settings {
            SettingsView(account: library.account)
        }
    }
}

// MARK: - Commands

/// Shortcut is one menu command and its key equivalent. The menu bar and
/// the shortcuts sheet share this table.
struct Shortcut: Identifiable {
    var menu: String
    var title: String
    var key: KeyEquivalent
    var modifiers: EventModifiers = .command
    var symbol: String
    var id: String { menu + title }

    /// keys renders the shortcut as it appears in menus ("⇧⌘A").
    var keys: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        switch key {
        case .return: s += "↩"
        case .delete: s += "⌫"
        case .escape: s += "⎋"
        default: s += String(key.character).uppercased()
        }
        return s
    }

    static let all: [Shortcut] = [
        Shortcut(menu: "File", title: "New Notebook", key: "n", symbol: "plus.rectangle.on.rectangle"),
        Shortcut(menu: "File", title: "Add Source…", key: "a", modifiers: [.command, .shift], symbol: "doc.badge.plus"),
        Shortcut(menu: "File", title: "Show All Notebooks", key: "0", modifiers: [.command, .shift], symbol: "square.grid.2x2"),
        Shortcut(menu: "Notebook", title: "Share…", key: "s", modifiers: [.command, .shift], symbol: "person.crop.circle.badge.plus"),
        Shortcut(menu: "Notebook", title: "Rename…", key: "r", modifiers: [.command, .shift], symbol: "pencil"),
        Shortcut(menu: "Notebook", title: "Configure Chat…", key: "c", modifiers: [.command, .option], symbol: "slider.horizontal.3"),
        Shortcut(menu: "Notebook", title: "Generate Audio Overview", key: "g", modifiers: [.command, .option], symbol: "waveform"),
        Shortcut(menu: "Chat", title: "Send Message", key: .return, symbol: "paperplane"),
        Shortcut(menu: "Chat", title: "Stop Responding", key: ".", symbol: "stop.circle"),
        Shortcut(menu: "Chat", title: "Save Reply to Note", key: "s", modifiers: [.command, .option], symbol: "pin"),
        Shortcut(menu: "Chat", title: "Clear Conversation", key: .delete, modifiers: [.command, .shift], symbol: "trash"),
        Shortcut(menu: "View", title: "Chat", key: "1", symbol: "bubble.left.and.bubble.right"),
        Shortcut(menu: "View", title: "Notes", key: "2", symbol: "note.text"),
        Shortcut(menu: "View", title: "Show Studio", key: "i", modifiers: [.command, .option], symbol: "sidebar.right"),
        Shortcut(menu: "View", title: "Select All Sources", key: "a", modifiers: [.command, .option], symbol: "checklist"),
    ]

    static func menu(_ name: String) -> [Shortcut] { all.filter { $0.menu == name } }
}

/// NotebookCommands adds the File, Notebook, Chat, and View items to the
/// menu bar.
struct NotebookCommands: Commands {
    @FocusedValue(\.workspaceActions) private var actions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            ForEach(Shortcut.menu("File")) { item(for: $0) }
        }
        CommandMenu("Notebook") {
            ForEach(Shortcut.menu("Notebook")) { item(for: $0) }
        }
        CommandMenu("Chat") {
            ForEach(Shortcut.menu("Chat")) { item(for: $0) }
        }
        CommandGroup(before: .sidebar) {
            ForEach(Shortcut.menu("View")) { item(for: $0) }
            Divider()
        }
    }

    private func item(for s: Shortcut) -> some View {
        Button(s.title) { actions?.perform(s) }
            .keyboardShortcut(s.key, modifiers: s.modifiers)
            .disabled(actions == nil)
    }
}

/// WorkspaceActions routes menu commands to the focused notebook window.
struct WorkspaceActions {
    var perform: (Shortcut) -> Void
}

extension FocusedValues {
    @Entry var workspaceActions: WorkspaceActions?
}

/// KeyboardShortcutsView lists every command and its key equivalent
/// (Help ▸ Keyboard Shortcuts).
struct KeyboardShortcutsView: View {
    private let menus = ["File", "Notebook", "Chat", "View"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Keyboard Shortcuts")
                .font(.title2.weight(.semibold))
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 12)
            Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 18) {
                GridRow {
                    section(menus[0])
                    section(menus[1])
                }
                GridRow {
                    section(menus[2])
                    section(menus[3])
                }
            }
            .padding(.horizontal, 20)
            Spacer(minLength: 16)
            HStack {
                Spacer()
                Button("Done") {}
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .background(.background)
    }

    private func section(_ menu: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(menu).font(.headline)
            ForEach(Shortcut.menu(menu)) { s in
                HStack(spacing: 8) {
                    Image(systemName: s.symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(s.title)
                    Spacer(minLength: 12)
                    Text(s.keys)
                        .font(.system(.callout, design: .rounded).monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 4))
                }
                .font(.callout)
            }
        }
        .frame(width: 270, alignment: .leading)
    }
}

// MARK: - Sidebar

/// SidebarItem is a row of the notebook sidebar.
enum SidebarItem: Hashable {
    case allNotebooks
    case notebook(String)
}

/// NotebookSidebar lists the notebooks, starred first, with the account
/// at the bottom.
struct NotebookSidebar: View {
    var library: Library
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Label("All Notebooks", systemImage: "square.grid.2x2")
                .tag(SidebarItem.allNotebooks)
            section("Starred", library.notebooks.filter { $0.starred })
            section("Recent", library.notebooks.filter { !$0.starred && $0.role == .owner })
            section("Shared with Me", library.notebooks.filter { !$0.starred && $0.role != .owner && !$0.featured })
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            accountRow
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ notebooks: [Notebook]) -> some View {
        if !notebooks.isEmpty {
            Section(title) {
                ForEach(notebooks) { nb in
                    // The HStack keeps .tag off the custom view; see GAPS.md.
                    HStack { NotebookSidebarRow(notebook: nb) }
                        .tag(SidebarItem.notebook(nb.id))
                }
            }
        }
    }

    private var accountRow: some View {
        HStack(spacing: 8) {
            Text(library.account.name.split(separator: " ").compactMap(\.first).map(String.init).joined())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.indigo.gradient, in: .circle)
            VStack(alignment: .leading, spacing: 0) {
                Text(library.account.name).font(.callout)
                Text(library.account.plan == .plus ? "NotebookLM Plus" : "Standard plan")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "gearshape")
                .foregroundStyle(.secondary)
                .help("Settings (⌘,)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Divider() }
    }
}

/// NotebookSidebarRow is a notebook in the sidebar.
struct NotebookSidebarRow: View {
    var notebook: Notebook

    var body: some View {
        HStack(spacing: 8) {
            Text(notebook.emoji).frame(width: 18)
            Text(notebook.title).lineLimit(1)
            Spacer(minLength: 4)
            if notebook.sharedWith > 0 {
                Image(systemName: "person.2.fill")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .help("Shared with \(notebook.sharedWith) people")
            }
        }
        .contextMenu {
            Button("Open in New Window") {}
            Button("Rename…") {}
            Button(notebook.starred ? "Unstar" : "Star") {}
            Button("Share…") {}
            Divider()
            Button("Delete Notebook…", role: .destructive) {}
        }
    }
}

// MARK: - Window

/// CenterTab is the tab of the center pane.
enum CenterTab: String, CaseIterable, Identifiable {
    case chat = "Chat", notes = "Notes"
    var id: Self { self }
}

/// NotebookWindow is the main window: notebooks, sources, and chat or
/// notes, with the studio as an inspector.
struct NotebookWindow: View {
    var library: Library
    @Bindable var workspace: Workspace
    @State var sidebar: SidebarItem? = .notebook("agc")
    @State var tab: CenterTab = .chat
    @State var showStudio = true
    @State var openSource: Source? = nil
    @State var showAddSource = false
    @State var showShare = false
    @State var showChatSettings = false
    @State private var search = ""

    var body: some View {
        NavigationSplitView {
            NotebookSidebar(library: library, selection: $sidebar)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } content: {
            Group {
                if let source = openSource {
                    SourceDetailView(source: source, onBack: { openSource = nil })
                } else {
                    SourcesPane(workspace: workspace, onOpen: { openSource = $0 }, onAdd: { showAddSource = true })
                }
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            center
                .inspector(isPresented: $showStudio) {
                    StudioPane(workspace: workspace)
                        .inspectorColumnWidth(min: 300, ideal: 330, max: 400)
                }
        }
        .navigationTitle(workspace.notebook.title)
        .navigationSubtitle("\(workspace.sources.count) sources")
        .searchable(text: $search, placement: .sidebar, prompt: "Search notebooks")
        .toolbar { toolbar }
        .sheet(isPresented: $showAddSource) { AddSourceView() }
        .sheet(isPresented: $showShare) {
            ShareNotebookView(notebook: workspace.notebook, collaborators: SampleData.collaborators, settings: ShareSettings())
        }
        .sheet(isPresented: $showChatSettings) { ChatSettingsView(config: $workspace.config) }
        .focusedSceneValue(\.workspaceActions, WorkspaceActions(perform: perform))
    }

    @ViewBuilder
    private var center: some View {
        switch tab {
        case .chat: ChatPane(workspace: workspace)
        case .notes: NotesPane(workspace: workspace)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Add Source", systemImage: "plus") { showAddSource = true }
                .help("Add a source (⇧⌘A)")
        }
        ToolbarItem(placement: .principal) {
            Picker("View", selection: $tab) {
                ForEach(CenterTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Switch between chat (⌘1) and notes (⌘2)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Configure Chat", systemImage: "slider.horizontal.3") { showChatSettings = true }
                .help("Configure chat (⌥⌘C)")
            Button("Share", systemImage: "person.crop.circle.badge.plus") { showShare = true }
                .help("Share this notebook (⇧⌘S)")
            Button("Studio", systemImage: "sidebar.right") { showStudio.toggle() }
                .help("Show or hide the studio (⌥⌘I)")
        }
    }

    private func perform(_ s: Shortcut) {
        switch s.title {
        case "Add Source…": showAddSource = true
        case "Share…": showShare = true
        case "Configure Chat…": showChatSettings = true
        case "Chat": tab = .chat
        case "Notes": tab = .notes
        case "Show Studio": showStudio.toggle()
        default: break
        }
    }
}

/// NotebookWindowState is what the window shows before the workspace is
/// ready.
struct NotebookWindowPlaceholder: View {
    var library: Library
    var state: ScreenState

    var body: some View {
        NavigationSplitView {
            NotebookSidebar(library: library, selection: .constant(nil))
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            switch state {
            case .loading:
                LoadingView(caption: "Opening notebook…")
            case .failed(let f):
                FailureView(failure: f)
            case .empty, .loaded:
                ContentUnavailableView {
                    Label("No Notebook Selected", systemImage: "book.closed")
                } description: {
                    Text("Choose a notebook in the sidebar, or create one to start adding sources.")
                } actions: {
                    Button("New Notebook") {}
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("n")
                }
            }
        }
    }
}

// MARK: - Previews

#Preview("Window") {
    NotebookWindow(library: Library(), workspace: Workspace())
        .frame(width: 1200, height: 760)
}

#Preview("Window · Notes") {
    NotebookWindow(library: Library(), workspace: Workspace(), tab: .notes)
        .frame(width: 1200, height: 760)
}

#Preview("Window · Source Open") {
    NotebookWindow(library: Library(), workspace: Workspace(), openSource: SampleData.sources[0])
        .frame(width: 1200, height: 760)
}

#Preview("Window · Studio Hidden") {
    NotebookWindow(library: Library(), workspace: Workspace(), showStudio: false)
        .frame(width: 1100, height: 720)
}

#Preview("Window · New Notebook") {
    NotebookWindow(library: Library(), workspace: .empty)
        .frame(width: 1200, height: 760)
}

#Preview("Window · No Selection") {
    NotebookWindowPlaceholder(library: Library(), state: .empty)
        .frame(width: 900, height: 560)
}

#Preview("Window · Loading") {
    NotebookWindowPlaceholder(library: Library(), state: .loading)
        .frame(width: 900, height: 560)
}

#Preview("Window · Error") {
    NotebookWindowPlaceholder(library: Library(), state: .failed(.offline))
        .frame(width: 900, height: 560)
}

#Preview("Sidebar") {
    NotebookSidebar(library: Library(), selection: .constant(nil))
        .frame(width: 240, height: 520)
}

#Preview("Keyboard Shortcuts") {
    KeyboardShortcutsView()
        .frame(width: 620, height: 400)
}
