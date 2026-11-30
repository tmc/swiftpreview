// FileTree is the AI Elements file tree: the files the agent changed, as
// folders that open and close and files you can select. A folder is a
// collapsible ghost button with a leading chevron; a file is a ghost
// button that takes the accent fill when selected.
//
// https://ui.shadcn.com/docs/ai-elements/base/file-tree

import SwiftUI

// MARK: - Model

/// FileTreeNode is a file, or a folder when children is non-nil.
struct FileTreeNode: Identifiable {
    let name: String
    let path: String
    var children: [FileTreeNode]?
    var added = 0
    var removed = 0
    var isOpen = true

    var id: String { path }
    var isFolder: Bool { children != nil }

    static func file(_ path: String, added: Int = 0, removed: Int = 0) -> FileTreeNode {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return FileTreeNode(name: name, path: path, added: added, removed: removed)
    }

    static func folder(_ path: String, open: Bool = true, _ children: [FileTreeNode]) -> FileTreeNode {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return FileTreeNode(name: name, path: path, children: children, isOpen: open)
    }
}

private let fileTreeDemo: [FileTreeNode] = [
    .folder("cmd", [
        .folder("cmd/cachectl", [
            .file("cmd/cachectl/main.go"),
        ]),
    ]),
    .folder("internal", [
        .folder("internal/pool", [
            .file("internal/pool/pool.go"),
            .file("internal/pool/shard.go"),
        ]),
        .file("internal/doc.go"),
    ]),
]

private let fileTreeChanges: [FileTreeNode] = [
    .folder("internal", [
        .folder("internal/pool", [
            .file("internal/pool/pool.go", added: 12, removed: 3),
            .file("internal/pool/pool_test.go", added: 41),
            .file("internal/pool/shard.go", added: 28, removed: 9),
        ]),
        .folder("internal/lru", open: false, [
            .file("internal/lru/lru.go", added: 2, removed: 2),
        ]),
    ]),
    .file("go.mod", added: 1, removed: 1),
]

// MARK: - Views

/// FileTree renders nodes recursively; selection is the selected file's
/// path. The selection fill slides between files, folders open with a
/// height and opacity tween, and sibling rows fade in 30 ms apart.
struct FileTree: View {
    let nodes: [FileTreeNode]
    @Binding var selection: String
    var showChanges = false
    @Namespace private var namespace

    var body: some View {
        FileTreeChildren(nodes: nodes, selection: $selection, showChanges: showChanges,
                         namespace: namespace)
    }
}

/// FileTreeChildren is one level of the tree: its nodes stacked, each
/// fading in after the one above it.
struct FileTreeChildren: View {
    let nodes: [FileTreeNode]
    @Binding var selection: String
    var showChanges: Bool
    var namespace: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.element.id) { i, node in
                FileTreeItem(node: node, selection: $selection, showChanges: showChanges,
                             namespace: namespace)
                    .staggeredAppear(index: i)
            }
        }
    }
}

/// FileTreeItem is one node: a folder trigger and its indented children,
/// or a selectable file.
struct FileTreeItem: View {
    let node: FileTreeNode
    @Binding var selection: String
    var showChanges = false
    var namespace: Namespace.ID
    @State private var open: Bool

    init(node: FileTreeNode, selection: Binding<String>, showChanges: Bool = false,
         namespace: Namespace.ID) {
        self.node = node
        _selection = selection
        self.showChanges = showChanges
        self.namespace = namespace
        _open = State(initialValue: node.isOpen)
    }

    var body: some View {
        if let children = node.children {
            folder(children)
        } else {
            FileTreeFile(node: node, selection: $selection, showChanges: showChanges,
                         namespace: namespace)
        }
    }

    private func folder(_ children: [FileTreeNode]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withMotion(Motion.smooth) { open.toggle() }
            } label: {
                FileTreeRowLabel(name: node.name, systemImage: "folder") {
                    Chevron(isOpen: open, size: 10).frame(width: 16)
                }
            }
            .buttonStyle(.shadcn(.ghost, size: .sm))
            .accessibilityAddTraits(open ? .isSelected : [])
            HeightCollapse(isOpen: open) {
                FileTreeChildren(nodes: children, selection: $selection, showChanges: showChanges,
                                 namespace: namespace)
                    .padding(.leading, 16)
            }
        }
    }
}

/// FileTreeFile is a selectable file row. The accent fill behind the
/// selected file is shared across the tree, so it slides from the old
/// selection to the new one.
struct FileTreeFile: View {
    let node: FileTreeNode
    @Binding var selection: String
    var showChanges: Bool
    var namespace: Namespace.ID
    @Environment(\.theme) private var theme

    var body: some View {
        let selected = selection == node.path
        Button {
            withMotion(Motion.snappy) { selection = node.path }
        } label: {
            FileTreeRowLabel(name: node.name, systemImage: "doc") {
                EmptyView()
            } trailing: {
                if showChanges { FileTreeDiffStat(added: node.added, removed: node.removed) }
            }
            .foregroundStyle(selected ? theme.foreground : theme.foreground.opacity(0.85))
        }
        .buttonStyle(.shadcn(.ghost, size: .sm))
        .background { if selected { fill } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fill: some View {
        RoundedRectangle(cornerRadius: Theme.radiusMD)
            .fill(theme.accent)
            .matchedGeometryEffect(id: "fileTreeSelection", in: namespace)
    }
}

/// FileTreeRowLabel is a row's content: leading accessory, icon, name and
/// an optional trailing accessory, filling the row's width.
struct FileTreeRowLabel<Leading: View, Trailing: View>: View {
    let name: String
    let systemImage: String
    let leading: Leading
    let trailing: Trailing

    init(name: String, systemImage: String, @ViewBuilder leading: () -> Leading,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.name = name
        self.systemImage = systemImage
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 6) {
            leading
            Image(systemName: systemImage)
                .font(.system(size: 13))
                .frame(width: 16)
            Text(name).font(.ui(.sm)).fontWeight(.regular)
            Spacer(minLength: 8)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// FileTreeDiffStat is a file's "+12 −3" in success and destructive colors.
struct FileTreeDiffStat: View {
    let added: Int
    let removed: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 {
                Text(verbatim: "+\(added)").foregroundStyle(theme.success).numericRoll(added)
            }
            if removed > 0 {
                Text(verbatim: "−\(removed)").foregroundStyle(theme.destructive).numericRoll(removed)
            }
        }
        .font(.code(.xs))
        .monospacedDigit()
    }
}

// MARK: - Demos

/// fileTreeFiles flattens nodes to their files.
func fileTreeFiles(_ nodes: [FileTreeNode]) -> [FileTreeNode] {
    nodes.flatMap { $0.children.map(fileTreeFiles) ?? [$0] }
}

/// FileTreeDemo is the docs demo: every folder open, shard.go selected.
struct FileTreeDemo: View {
    @State private var selection = "internal/pool/shard.go"

    var body: some View {
        FileTree(nodes: fileTreeDemo, selection: $selection)
            .frame(width: 320)
    }
}

/// FileTreeChangesDemo is the tree in a card under the agent's summary,
/// with each file's line counts and a closed folder for an unrelated edit.
/// The header counts are summed from the tree, so they roll when it changes.
struct FileTreeChangesDemo: View {
    var nodes: [FileTreeNode]
    @State private var selection: String
    @Environment(\.theme) private var theme

    /// init shows nodes, or the demo changes when nodes is nil.
    init(nodes: [FileTreeNode]? = nil, selection: String = "internal/pool/pool.go") {
        self.nodes = nodes ?? fileTreeChanges
        _selection = State(initialValue: selection)
    }

    private var files: [FileTreeNode] { fileTreeFiles(nodes) }
    private var fileCount: Int { files.count }
    private var totals: (added: Int, removed: Int) {
        files.reduce((0, 0)) { ($0.0 + $1.added, $0.1 + $1.removed) }
    }

    var body: some View {
        Card(padding: 8, spacing: 4) {
            HStack(spacing: 8) {
                Text("\(fileCount) files changed").font(.ui(.sm, .medium)).numericRoll(fileCount)
                Spacer()
                FileTreeDiffStat(added: totals.added, removed: totals.removed)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            Separator().padding(.horizontal, -8)
            FileTree(nodes: nodes, selection: $selection, showChanges: true)
                .padding(.top, 4)
        }
        .frame(width: 360)
    }
}

// MARK: - Previews

#Preview("File Tree") {
    FileTreeDemo()
        .previewSurface(height: 280)
}

#Preview("File Tree · Changes") {
    FileTreeChangesDemo()
        .previewSurface(height: 320)
}
