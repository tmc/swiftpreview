// AddSource is the sheet that adds sources to a notebook: uploads, URLs,
// pasted text, Google Drive files, and web sources found by DiscoverSources.

import SwiftUI

/// AddSourceTab is a way to add a source.
enum AddSourceTab: String, Hashable, CaseIterable, Identifiable {
    case upload, website, text, drive, discover

    var id: Self { self }

    var label: String {
        switch self {
        case .upload: "Upload File"
        case .website: "Website URL"
        case .text: "Paste Text"
        case .drive: "Google Drive"
        case .discover: "Discover"
        }
    }

    var symbol: String {
        switch self {
        case .upload: "arrow.up.doc"
        case .website: "link"
        case .text: "doc.on.clipboard"
        case .drive: "externaldrive"
        case .discover: "sparkle.magnifyingglass"
        }
    }
}

/// AddSourceUpload is one file being uploaded. Large files are split into
/// parts at the upload size limit, as nlm sync does. View model only.
struct AddSourceUpload: Identifiable, Hashable {
    var id: String
    var name: String
    var bytes: Int
    var type: SourceType
    var progress: Double
    var parts = 1
    var partsDone = 0
    var issue: SourceIssue? = nil
}

/// DiscoverSourcesRequest mirrors notebooklm.v1alpha1.DiscoverSourcesRequest.
struct DiscoverSourcesRequest: Hashable {
    var projectID: String
    var query: String
}

/// AddSourceWebResult is one source suggested by DiscoverSources.
struct AddSourceWebResult: Identifiable, Hashable {
    var id: String
    var title: String
    var url: String
    var type: SourceType
    var snippet: String
}

/// AddSourceDriveItem is one file in the Google Drive picker.
struct AddSourceDriveItem: Identifiable, Hashable {
    var id: String
    var title: String
    var type: SourceType
    var owner: String
    var modified: Date
}

/// AddSourceView is the content of the Add Sources sheet.
struct AddSourceView: View {
    var sourceCount: Int
    var sourceLimit: Int
    var uploads: [AddSourceUpload]
    var discoverState: ScreenState
    var results: [AddSourceWebResult]
    var onAdd: () -> Void
    var onCancel: () -> Void

    @State private var tab: AddSourceTab
    @State private var urls: String
    @State private var pasteTitle: String
    @State private var pasteText: String
    @State private var driveSelection: Set<String>
    @State private var driveQuery = ""
    @State private var query: String
    @State private var added: Set<String>
    @State private var dropTargeted = false

    /// sourceCount and sourceLimit drive the limit meter; uploads lists files
    /// in flight; discoverState and results are the DiscoverSources reply
    /// for discover.query.
    init(
        tab: AddSourceTab = .upload,
        sourceCount: Int = 8,
        sourceLimit: Int = 50,
        uploads: [AddSourceUpload] = [],
        urls: String = "",
        pasteTitle: String = "",
        pasteText: String = "",
        driveSelection: Set<String> = [],
        discover: DiscoverSourcesRequest = DiscoverSourcesRequest(projectID: "agc", query: ""),
        discoverState: ScreenState = .empty,
        results: [AddSourceWebResult] = [],
        onAdd: @escaping () -> Void = {},
        onCancel: @escaping () -> Void = {}
    ) {
        self.sourceCount = sourceCount
        self.sourceLimit = sourceLimit
        self.uploads = uploads
        self.discoverState = discoverState
        self.results = results
        self.onAdd = onAdd
        self.onCancel = onCancel
        _tab = State(initialValue: tab)
        _urls = State(initialValue: urls)
        _pasteTitle = State(initialValue: pasteTitle)
        _pasteText = State(initialValue: pasteText)
        _driveSelection = State(initialValue: driveSelection)
        _query = State(initialValue: discover.query)
        _added = State(initialValue: [])
    }

    private var atLimit: Bool { sourceCount >= sourceLimit }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    if atLimit { limitBanner }
                    content
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .disabled(atLimit)
                }
            }
            Divider()
            bottomBar
        }
        .background(.background)
    }

    // MARK: Chrome

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Add Sources")
                .font(.headline)
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            ForEach(AddSourceTab.allCases) { t in
                Button {
                    tab = t
                } label: {
                    Label(t.label, systemImage: t.symbol)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(tab == t ? Color.accentColor.opacity(0.15) : .clear, in: .rect(cornerRadius: 6))
                        .foregroundStyle(tab == t ? Color.accentColor : .primary)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if t == .drive {
                    Divider().padding(.vertical, 6)
                }
            }
            Spacer()
        }
        .padding(12)
        .frame(width: 170)
        .background(.regularMaterial)
    }

    private var limitBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.orange)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text("Source limit reached")
                    .font(.callout.weight(.semibold))
                Text("This notebook has \(sourceLimit) of \(sourceLimit) sources. Remove a source, or upgrade to NotebookLM Plus for up to 300 per notebook.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Upgrade…") {}
                .controlSize(.small)
        }
        .padding(12)
        .background(.orange.opacity(0.1))
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            ProgressView(value: Double(min(sourceCount, sourceLimit)), total: Double(sourceLimit))
                .progressViewStyle(.linear)
                .tint(atLimit ? .orange : .accentColor)
                .frame(width: 80)
            Text("\(sourceCount) / \(sourceLimit) sources")
                .font(.caption.monospacedDigit())
                .foregroundStyle(atLimit ? .orange : .secondary)
            Spacer()
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button(addTitle, action: onAdd)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canAdd)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    private var addTitle: String {
        switch tab {
        case .upload: uploads.isEmpty ? "Add" : "Done"
        case .website:
            validURLCount > 1 ? "Add \(validURLCount) Links" : "Add Link"
        case .text: "Add Text"
        case .drive:
            driveSelection.count > 1 ? "Add \(driveSelection.count) Files" : "Add File"
        case .discover: "Done"
        }
    }

    private var canAdd: Bool {
        if atLimit { return false }
        switch tab {
        case .upload: return !uploads.isEmpty && uploads.allSatisfy { $0.progress >= 1 || $0.issue != nil }
        case .website: return validURLCount > 0 && invalidURLCount == 0
        case .text: return !pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .drive: return !driveSelection.isEmpty
        case .discover: return true
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .upload: upload
        case .website: website
        case .text: paste
        case .drive: drive
        case .discover: discover
        }
    }

    private func intro(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title3.weight(.semibold))
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 14)
    }

    // MARK: Upload

    private var upload: some View {
        VStack(alignment: .leading, spacing: 0) {
            intro("Upload files", "Files are read and indexed so chat answers can cite them.")
            dropZone(compact: !uploads.isEmpty)
            if !uploads.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(uploads) { u in
                            AddSourceUploadRow(upload: u)
                        }
                    }
                    .padding(.top, 14)
                }
            }
        }
    }

    private func dropZone(compact: Bool) -> some View {
        VStack(spacing: compact ? 6 : 12) {
            if !compact {
                Image(systemName: "arrow.up.doc.on.clipboard")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(dropTargeted ? Color.accentColor : .secondary)
            }
            HStack(spacing: 4) {
                Text(compact ? "Drop more files or" : "Drag files here or")
                Button("Choose Files…") {}
                    .buttonStyle(.link)
                    .keyboardShortcut("o", modifiers: .command)
            }
            .font(compact ? .callout : .body)
            HStack(spacing: 4) {
                Pill(text: "PDF")
                Pill(text: ".txt")
                Pill(text: "Markdown")
                Pill(text: "MP3 · WAV · M4A")
            }
            if !compact {
                Text("Up to 200 MB or 500,000 words per file")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 12 : 0)
        .frame(maxHeight: compact ? nil : .infinity)
        .background(dropTargeted ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.04), in: .rect(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.45),
                              style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .dropDestination(for: URL.self) { _, _ in true } isTargeted: { dropTargeted = $0 }
    }

    // MARK: Website

    private var urlLines: [String] {
        urls.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var validURLCount: Int { urlLines.filter { addSourceKind($0) != nil }.count }
    private var invalidURLCount: Int { urlLines.count - validURLCount }

    private var website: some View {
        VStack(alignment: .leading, spacing: 10) {
            intro("Websites and YouTube", "Paste one or more URLs, one per line. NotebookLM imports the page text or the video transcript.")
            TextEditor(text: $urls)
                .font(.body.monospaced())
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 110)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(invalidURLCount > 0 ? Color.red.opacity(0.6) : Color.secondary.opacity(0.3)))
                .overlay(alignment: .topLeading) {
                    if urls.isEmpty {
                        Text("https://example.com/article\nhttps://youtube.com/watch?v=…")
                            .font(.body.monospaced())
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
            if !urlLines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(urlLines.enumerated()), id: \.offset) { _, line in
                        urlRow(line)
                    }
                }
            }
            Spacer(minLength: 0)
            Label("Only visible text is imported. Paywalled pages and private or members-only videos can't be added.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func urlRow(_ line: String) -> some View {
        HStack(spacing: 8) {
            if let kind = addSourceKind(line) {
                SourceIcon(type: kind, size: 20)
                Text(line)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(kind == .youtube ? "YouTube video" : "Website")
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .frame(width: 20)
                Text(line)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("Not a valid URL")
                    .foregroundStyle(.red)
            }
        }
        .font(.callout)
    }

    // MARK: Paste text

    private var paste: some View {
        VStack(alignment: .leading, spacing: 10) {
            intro("Paste text", "Paste notes, transcripts, or any text you want to ask questions about.")
            TextField("Title", text: $pasteTitle, prompt: Text("Untitled text"))
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $pasteText)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
                .overlay(alignment: .topLeading) {
                    if pasteText.isEmpty {
                        Text("Paste text here")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
            HStack {
                Text("\(pasteText.split { $0.isWhitespace || $0.isNewline }.count.formatted()) words")
                Spacer()
                Text("Limit 500,000 words")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: Drive

    private var drive: some View {
        VStack(alignment: .leading, spacing: 10) {
            intro("Google Drive", "Choose Docs, Slides, and Sheets. Added files can be synced when they change.")
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Drive", text: $driveQuery)
                    .textFieldStyle(.plain)
            }
            .padding(6)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(addSourceDriveItems) { item in
                        driveRow(item)
                        Divider().padding(.leading, 62)
                    }
                }
            }
            .background(.background, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            Text(driveSelection.isEmpty ? "No files selected" : "\(driveSelection.count) selected")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func driveRow(_ item: AddSourceDriveItem) -> some View {
        let on = Binding(
            get: { driveSelection.contains(item.id) },
            set: { if $0 { driveSelection.insert(item.id) } else { driveSelection.remove(item.id) } })
        return HStack(spacing: 10) {
            Toggle(item.title, isOn: on)
                .toggleStyle(.checkbox)
                .labelsHidden()
            SourceIcon(type: item.type, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text("\(item.type.label) · \(item.owner) · Edited \(shortDate(item.modified))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(on.wrappedValue ? Color.accentColor.opacity(0.07) : .clear)
    }

    // MARK: Discover

    private var discover: some View {
        VStack(alignment: .leading, spacing: 10) {
            intro("Discover sources", "Describe what you're looking for and NotebookLM finds relevant sources on the web.")
            HStack {
                TextField("Topic", text: $query, prompt: Text("e.g. Apollo 11 landing radar"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {}
                Button("Discover") {}
                    .disabled(query.isEmpty || discoverState == .loading)
            }
            switch discoverState {
            case .loading:
                VStack(spacing: 0) {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.bottom, 8)
                    Text("Searching the web for “\(query)”…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let f):
                FailureView(failure: f)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .empty:
                ContentUnavailableView {
                    Label(query.isEmpty ? "Find sources on the web" : "No sources found",
                          systemImage: query.isEmpty ? "globe" : "magnifyingglass")
                } description: {
                    Text(query.isEmpty
                         ? "Try a question or topic. Results include articles, papers, and videos."
                         : "Nothing matched “\(query)”. Try broader or different words.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded:
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(results) { r in
                            resultRow(r)
                        }
                    }
                }
            }
        }
    }

    private func resultRow(_ r: AddSourceWebResult) -> some View {
        HStack(alignment: .top, spacing: 10) {
            SourceIcon(type: r.type, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.callout.weight(.medium)).lineLimit(1)
                Text(r.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(r.snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if added.contains(r.id) {
                Label("Added", systemImage: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                Button("Add") { added.insert(r.id) }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(.background, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }
}

/// addSourceKind classifies a pasted URL line, or returns nil if it is not
/// a valid http(s) URL.
private func addSourceKind(_ line: String) -> SourceType? {
    guard let u = URL(string: line), let scheme = u.scheme, ["http", "https"].contains(scheme),
          let host = u.host(), host.contains(".") else {
        return nil
    }
    if host.hasSuffix("youtube.com") || host == "youtu.be" { return .youtube }
    return .webPage
}

/// AddSourceUploadRow is one file's upload progress, with its parts when
/// the file is split.
private struct AddSourceUploadRow: View {
    var upload: AddSourceUpload

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SourceIcon(type: upload.type, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(upload.name).font(.callout).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    status
                }
                if let issue = upload.issue {
                    Text(issue.message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView(value: upload.progress)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if upload.parts > 1 {
                        HStack(spacing: 3) {
                            ForEach(0..<upload.parts, id: \.self) { i in
                                Capsule()
                                    .fill(i < upload.partsDone ? Color.accentColor : Color.secondary.opacity(0.25))
                                    .frame(height: 4)
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(upload.issue == nil ? Color.secondary.opacity(0.05) : Color.red.opacity(0.06), in: .rect(cornerRadius: 8))
    }

    private var caption: String {
        let size = byteCount(upload.bytes)
        if upload.parts > 1 {
            return "\(size) · split into \(upload.parts) parts · part \(min(upload.partsDone + 1, upload.parts)) of \(upload.parts)"
        }
        if upload.progress >= 1 { return "\(size) · Processing" }
        return "\(byteCount(Int(Double(upload.bytes) * upload.progress))) of \(size)"
    }

    @ViewBuilder
    private var status: some View {
        if upload.issue != nil {
            Button("Remove") {}
                .controlSize(.small)
        } else if upload.progress >= 1 {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else {
            Text("\(Int(upload.progress * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Sample data

private let addSourceDriveItems: [AddSourceDriveItem] = [
    AddSourceDriveItem(id: "d1", title: "LM descent checklist (annotated)", type: .googleDocs, owner: "Ada Park", modified: Sample.ago(days: 2)),
    AddSourceDriveItem(id: "d2", title: "AGC instruction set cheat sheet", type: .googleSheets, owner: "Jun Watanabe", modified: Sample.ago(days: 6)),
    AddSourceDriveItem(id: "d3", title: "Guidance seminar — week 4", type: .googleSlides, owner: "Ada Park", modified: Sample.ago(days: 9)),
    AddSourceDriveItem(id: "d4", title: "Interview notes: Don Eyles", type: .googleDocs, owner: "Sam Rivera", modified: Sample.ago(days: 15)),
    AddSourceDriveItem(id: "d5", title: "Erasable memory map", type: .googleSheets, owner: "Ada Park", modified: Sample.ago(days: 21)),
    AddSourceDriveItem(id: "d6", title: "Restart protection — reading group", type: .googleSlides, owner: "Lee Okafor", modified: Sample.ago(days: 33)),
]

private let addSourceResults: [AddSourceWebResult] = [
    AddSourceWebResult(id: "w1", title: "Tales from the Lunar Module Guidance Computer", url: "doneyles.com/LM/Tales.html", type: .webPage,
                       snippet: "Don Eyles on the rendezvous radar, the 1202 alarm, and writing the descent software for Luminary."),
    AddSourceWebResult(id: "w2", title: "Apollo 11 Lunar Surface Journal: The Landing", url: "nasa.gov/history/alsj/a11", type: .webPage,
                       snippet: "Annotated transcript of the final descent with commentary from the crew and flight controllers."),
    AddSourceWebResult(id: "w3", title: "The Apollo Guidance Computer: Architecture and Operation", url: "youtube.com/watch?v=B1J2RMorJXM", type: .youtube,
                       snippet: "A lecture walking through the AGC's hardware, the Executive, and the DSKY."),
    AddSourceWebResult(id: "w4", title: "Landing radar and the PGNCS", url: "ibiblio.org/apollo/hrst", type: .webPage,
                       snippet: "How the LM's landing radar fed altitude and velocity updates into the guidance equations."),
]

private let addSourceUploads: [AddSourceUpload] = [
    AddSourceUpload(id: "u1", name: "Apollo_11_Mission_Report.pdf", bytes: 8_400_000, type: .localFile, progress: 1),
    AddSourceUpload(id: "u2", name: "Luminary099.txtar", bytes: 14_700_000, type: .text, progress: 0.45, parts: 3, partsDone: 1),
    AddSourceUpload(id: "u3", name: "Eyles interview.m4a", bytes: 42_000_000, type: .audio, progress: 0.18),
]

// MARK: - Previews

#Preview("Add Source · Upload") {
    AddSourceView()
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Uploading") {
    AddSourceView(sourceCount: 9, uploads: addSourceUploads)
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Unsupported File") {
    AddSourceView(uploads: [
        AddSourceUpload(id: "u1", name: "Apollo_11_Mission_Report.pdf", bytes: 8_400_000, type: .localFile, progress: 1),
        AddSourceUpload(id: "bad", name: "AGC architecture.key", bytes: 31_000_000, type: .localFile, progress: 0, issue: .unsupportedMimeType),
    ])
    .frame(width: 600, height: 500)
}

#Preview("Add Source · Website") {
    AddSourceView(tab: .website, urls: "https://www.doneyles.com/LM/Tales.html\nhttps://www.youtube.com/watch?v=B1J2RMorJXM")
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Invalid URL") {
    AddSourceView(tab: .website, urls: "https://history.nasa.gov/afj/ap11fj/\nhistory nasa apollo 11\nhttps://youtu.be/1202alarm")
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Paste Text") {
    AddSourceView(tab: .text, pasteTitle: "CAPCOM call notes",
                  pasteText: "102:38:26 Armstrong: Program alarm.\n102:38:30 Armstrong: It's a 1202.\n102:38:53 Armstrong: Give us a reading on the 1202 Program Alarm.\n102:39:14 Duke: Roger. We got — we're Go on that alarm.")
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Google Drive") {
    AddSourceView(tab: .drive, driveSelection: ["d1", "d3"])
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Discover") {
    AddSourceView(tab: .discover,
                  discover: DiscoverSourcesRequest(projectID: "agc", query: "Apollo 11 landing radar and the 1202 alarm"),
                  discoverState: .loaded, results: addSourceResults)
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Discover Empty") {
    AddSourceView(tab: .discover)
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Discover Loading") {
    AddSourceView(tab: .discover,
                  discover: DiscoverSourcesRequest(projectID: "agc", query: "core rope memory weaving"),
                  discoverState: .loading)
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Discover Error") {
    AddSourceView(tab: .discover,
                  discover: DiscoverSourcesRequest(projectID: "agc", query: "core rope memory weaving"),
                  discoverState: .failed(.offline))
        .frame(width: 600, height: 500)
}

#Preview("Add Source · Limit Reached") {
    AddSourceView(sourceCount: 50)
        .frame(width: 600, height: 500)
}
