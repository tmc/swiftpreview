// Models holds the data types, sample data, and shared views of the
// NotebookLM example. Every other file in this directory compiles with it.
//
// The types follow the notebooklm.v1alpha1 protos (Project, Source,
// SourceIssue, Note, Artifact, ChatbotConfig, ChatCitation, ShareSettings,
// Account) but are plain Swift values: previews never touch the network.
// Fields the protos do not carry, such as sync parts and progress, are
// marked "view model only".

import Observation
import SwiftUI

// MARK: - Clock

/// Sample.now is the fixed "current time" of every preview, so relative
/// dates do not drift between renders.
enum Sample {
    static let now = Date(timeIntervalSince1970: 1_796_000_000) // 2026-11-29

    static func ago(minutes: Double = 0, hours: Double = 0, days: Double = 0) -> Date {
        now.addingTimeInterval(-(minutes * 60 + hours * 3600 + days * 86400))
    }
}

/// relative formats d against Sample.now ("5 min. ago", "2 days ago").
func relative(_ d: Date) -> String {
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .short
    return f.localizedString(for: d, relativeTo: Sample.now)
}

/// shortDate formats d as "Nov 12, 2026".
func shortDate(_ d: Date) -> String {
    d.formatted(.dateTime.month(.abbreviated).day().year())
}

/// duration formats seconds as "m:ss" or "h:mm:ss".
func duration(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    if s >= 3600 {
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// byteCount formats n as "4.9 MB".
func byteCount(_ n: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
}

// MARK: - Screen state

/// Failure is an error a screen shows, with a recovery action.
struct Failure: Hashable {
    var title: String
    var message: String
    var symbol = "exclamationmark.triangle"
    /// action labels the recovery button ("Try Again", "Sign In").
    var action = "Try Again"

    static let offline = Failure(
        title: "You're offline",
        message: "NotebookLM can't be reached. Check your connection; your notebooks will reload when you're back online.",
        symbol: "wifi.slash")
    static let signedOut = Failure(
        title: "Session expired",
        message: "Your Google sign-in expired. Sign in again to keep working; nothing you wrote is lost.",
        symbol: "person.crop.circle.badge.exclamationmark",
        action: "Sign In")
    static let server = Failure(
        title: "Something went wrong",
        message: "The server returned an error (code 13). This is usually temporary.",
        symbol: "exclamationmark.icloud")
    static let quota = Failure(
        title: "Daily limit reached",
        message: "You've used all 50 chats for today. Limits reset at midnight Pacific time.",
        symbol: "hourglass",
        action: "See Plans")
}

/// ScreenState is what a screen draws in place of its content while
/// loading, empty, or failed.
enum ScreenState: Hashable {
    case loaded
    case loading
    case empty
    case failed(Failure)
}

// MARK: - Notebooks (Project)

/// Role mirrors ProjectMetadata.user_role and ProjectCollaborator.role.
enum Role: String, Hashable, CaseIterable, Identifiable {
    case owner, editor, viewer
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

/// Notebook is a Project: a titled, emoji-tagged collection of sources.
struct Notebook: Identifiable, Hashable {
    var id: String
    var title: String
    var emoji: String
    var sourceCount: Int
    var created: Date
    var modified: Date
    var starred = false
    var role: Role = .owner
    var sharedWith = 0
    /// featured marks Google's featured notebooks (ListFeaturedProjects).
    var featured = false
    var tint: Color = .blue
}

// MARK: - Sources

/// SourceType mirrors notebooklm.v1alpha1.SourceType.
enum SourceType: String, Hashable, CaseIterable {
    case googleDocs, googleSlides, googleSheets, text, webPage, localFile, sharedNote, youtube, audio

    var symbol: String {
        switch self {
        case .googleDocs: "doc.text"
        case .googleSlides: "rectangle.on.rectangle.angled"
        case .googleSheets: "tablecells"
        case .text: "text.alignleft"
        case .webPage: "globe"
        case .localFile: "doc.richtext"
        case .sharedNote: "note.text"
        case .youtube: "play.rectangle"
        case .audio: "waveform"
        }
    }

    var label: String {
        switch self {
        case .googleDocs: "Google Doc"
        case .googleSlides: "Google Slides"
        case .googleSheets: "Google Sheets"
        case .text: "Pasted text"
        case .webPage: "Website"
        case .localFile: "File"
        case .sharedNote: "Note"
        case .youtube: "YouTube"
        case .audio: "Audio"
        }
    }

    var tint: Color {
        switch self {
        case .googleDocs: .blue
        case .googleSlides: .orange
        case .googleSheets: .green
        case .text: .gray
        case .webPage: .teal
        case .localFile: .red
        case .sharedNote: .yellow
        case .youtube: .red
        case .audio: .purple
        }
    }
}

/// SourceIssue mirrors SourceIssue.Reason, with the copy a person sees.
enum SourceIssue: String, Hashable {
    case temporaryServerError, unsupportedMimeType, youtubePrivate, youtubeMembersOnly,
         docsNoAccess, downloadFailure, tooLarge

    var message: String {
        switch self {
        case .temporaryServerError: "The server couldn't process this source. Try again in a few minutes."
        case .unsupportedMimeType: "This file type isn't supported. Upload a PDF, text, Markdown, or audio file."
        case .youtubePrivate: "This video is private. Only public and unlisted videos can be added."
        case .youtubeMembersOnly: "This video is for channel members only."
        case .docsNoAccess: "You don't have access to this Google Doc. Ask the owner to share it with you."
        case .downloadFailure: "The page couldn't be downloaded. It may block automated access."
        case .tooLarge: "This source is over the 500,000-word limit. Split it into parts and add them separately."
        }
    }
}

/// SourceStatus mirrors SourceSettings.SourceStatus. processing is view
/// model only: the protos report it as a missing status.
enum SourceStatus: Hashable {
    case enabled
    case disabled
    case processing(Double)
    case error(SourceIssue)

    var isError: Bool { if case .error = self { true } else { false } }
}

/// Freshness is the result of CheckSourceFreshness for Drive and synced
/// sources.
enum Freshness: Hashable {
    case fresh, stale, checking
}

/// SyncInfo describes a source uploaded by "nlm sync": a txtar bundle split
/// into numbered parts at --max-bytes. View model only.
struct SyncInfo: Hashable {
    var path: String
    var files: Int
    var bytes: Int
    var parts: Int
    var partsUploaded: Int
    var lastSynced: Date
    var freshness: Freshness
}

/// Passage is a chunk of a source the server indexed for citation.
struct Passage: Identifiable, Hashable {
    var id: String
    var page: Int?
    var heading: String
    var text: String
}

/// SourceLabel groups sources (nlm label).
struct SourceLabel: Identifiable, Hashable {
    var id: String
    var name: String
    var color: Color
}

/// Source mirrors notebooklm.v1alpha1.Source plus its source guide.
struct Source: Identifiable, Hashable {
    var id: String
    var title: String
    var type: SourceType
    var status: SourceStatus = .enabled
    var added: Date
    var words: Int
    var url: String = ""
    var labelIDs: [String] = []
    var sync: SyncInfo? = nil
    var freshness: Freshness? = nil
    /// summary and topics come from GetSourceGuide.
    var summary = ""
    var topics: [String] = []
    var passages: [Passage] = []
}

// MARK: - Chat

/// ChatGoal mirrors ChatGoalConfig.goal.
enum ChatGoal: String, Hashable, CaseIterable, Identifiable {
    case standard, learningGuide, custom
    var id: Self { self }
    var label: String {
        switch self {
        case .standard: "Default"
        case .learningGuide: "Learning Guide"
        case .custom: "Custom"
        }
    }
    var detail: String {
        switch self {
        case .standard: "Best for general-purpose research and brainstorming."
        case .learningGuide: "Asks guiding questions and builds understanding step by step."
        case .custom: "Follows your own role, voice, and goals."
        }
    }
}

/// ResponseLength mirrors ResponseLengthConfig.
enum ResponseLength: String, Hashable, CaseIterable, Identifiable {
    case shorter, standard, longer
    var id: Self { self }
    var label: String { self == .standard ? "Default" : rawValue.capitalized }
}

/// ChatConfig mirrors ChatbotConfig: the notebook's persistent persona.
struct ChatConfig: Hashable {
    var goal: ChatGoal = .standard
    var customPrompt = ""
    var length: ResponseLength = .standard
}

/// CitationSegment mirrors ChatCitationSegment: emphasized marks the words
/// the answer relied on.
struct CitationSegment: Hashable {
    var text: String
    var emphasized = false
}

/// Citation mirrors ChatCitation joined with its source.
struct Citation: Identifiable, Hashable {
    /// number is the 1-based marker shown in the answer.
    var number: Int
    var sourceID: String
    var passageID: String?
    var confidence: Double
    var excerpt: [CitationSegment]
    var id: Int { number }
}

/// AnswerSpan is a run of answer text and the citations that cover it,
/// built from ChatSourceMapping ranges.
struct AnswerSpan: Hashable {
    var text: String
    var citations: [Int] = []
}

enum ChatRole: Hashable { case user, model }

/// MessageState tracks a reply through GenerateFreeFormStreamed.
enum MessageState: Hashable {
    case complete, streaming, failed(String)
}

/// ChatMessage is one turn. Model replies carry spans and citations.
struct ChatMessage: Identifiable, Hashable {
    var id: String
    var role: ChatRole
    var spans: [AnswerSpan]
    var citations: [Citation] = []
    /// followUps mirrors ChatFollowUp: suggested next questions.
    var followUps: [String] = []
    var state: MessageState = .complete
    var saved = false

    var text: String { spans.map(\.text).joined() }

    static func user(_ id: String, _ text: String) -> ChatMessage {
        ChatMessage(id: id, role: .user, spans: [AnswerSpan(text: text)])
    }
}

// MARK: - Notes

/// NoteKind separates notes a person wrote from saved chat replies and
/// studio outputs saved as notes (Note.note_type).
enum NoteKind: Hashable {
    case written, savedResponse, studio

    var symbol: String {
        switch self {
        case .written: "note.text"
        case .savedResponse: "bubble.left.and.text.bubble.right"
        case .studio: "sparkles"
        }
    }

    var label: String {
        switch self {
        case .written: "Written note"
        case .savedResponse: "Saved response"
        case .studio: "Study guide"
        }
    }
}

/// Note mirrors notebooklm.v1alpha1.Note.
struct Note: Identifiable, Hashable {
    var id: String
    var title: String
    var content: String
    var kind: NoteKind
    var modified: Date
    var citations = 0
}

// MARK: - Studio (Artifact)

/// ArtifactType mirrors notebooklm.v1alpha1.ArtifactType, with the
/// outputs nlm creates through other RPCs (slides, mind maps, apps).
enum ArtifactType: String, Hashable, CaseIterable, Identifiable {
    case audio, video, slides, mindMap, report, app

    var id: Self { self }

    var label: String {
        switch self {
        case .audio: "Audio Overview"
        case .video: "Video Overview"
        case .slides: "Slide Deck"
        case .mindMap: "Mind Map"
        case .report: "Report"
        case .app: "App"
        }
    }

    var symbol: String {
        switch self {
        case .audio: "waveform"
        case .video: "play.rectangle"
        case .slides: "rectangle.on.rectangle.angled"
        case .mindMap: "point.3.connected.trianglepath.dotted"
        case .report: "doc.text.magnifyingglass"
        case .app: "app.badge"
        }
    }

    var tint: Color {
        switch self {
        case .audio: .purple
        case .video: .pink
        case .slides: .orange
        case .mindMap: .teal
        case .report: .blue
        case .app: .indigo
        }
    }

    var blurb: String {
        switch self {
        case .audio: "A podcast-style conversation about your sources."
        case .video: "Narrated slides that explain the key ideas."
        case .slides: "A presentation you can export to PDF or PowerPoint."
        case .mindMap: "A branching map of topics and how they connect."
        case .report: "Briefing docs, study guides, and FAQs."
        case .app: "An interactive prototype built from your sources."
        }
    }
}

/// ArtifactState mirrors notebooklm.v1alpha1.ArtifactState. The progress
/// and stage of creating are view model only.
enum ArtifactState: Hashable {
    case creating(progress: Double, stage: String)
    case ready
    case failed(String)
    case suggested

    var isCreating: Bool { if case .creating = self { true } else { false } }
}

/// AudioFormat mirrors AudioType.
enum AudioFormat: String, Hashable, CaseIterable, Identifiable {
    case deepDive, brief, critique, debate
    var id: Self { self }
    var label: String {
        switch self {
        case .deepDive: "Deep Dive"
        case .brief: "Brief"
        case .critique: "Critique"
        case .debate: "Debate"
        }
    }
    var detail: String {
        switch self {
        case .deepDive: "A lively conversation between two hosts, unpacking and connecting topics."
        case .brief: "A bite-sized overview to help you grasp the core ideas quickly."
        case .critique: "An expert review offering constructive feedback."
        case .debate: "A thoughtful debate illuminating different perspectives."
        }
    }
}

/// AudioLength mirrors the AudioLength enum.
enum AudioLength: String, Hashable, CaseIterable, Identifiable {
    case short, standard, long
    var id: Self { self }
    var label: String { self == .standard ? "Default" : rawValue.capitalized }
}

/// VideoStyle mirrors the VideoStyle enum.
enum VideoStyle: String, Hashable, CaseIterable, Identifiable {
    case auto, classic, whiteboard
    var id: Self { self }
    var label: String { self == .auto ? "Auto-select" : rawValue.capitalized }
}

/// SlideFormat matches nlm create-slides --format.
enum SlideFormat: String, Hashable, CaseIterable, Identifiable {
    case detailed, presenter
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

/// AppKind matches nlm app create --type.
enum AppKind: String, Hashable, CaseIterable, Identifiable {
    case prototype, mindmap, canvas
    var id: Self { self }
    var label: String { rawValue.capitalized }
}

/// Artifact mirrors notebooklm.v1alpha1.Artifact.
struct Artifact: Identifiable, Hashable {
    var id: String
    var title: String
    var type: ArtifactType
    var state: ArtifactState
    var sourceCount: Int
    var created: Date
    /// length is the media duration in seconds, or the slide count.
    var length: Double = 0
    var instructions = ""
}

/// Slide is one page of a slide deck.
struct Slide: Identifiable, Hashable {
    var id: Int
    var title: String
    var bullets: [String]
    var symbol: String
}

/// MindNode is one topic of a mind map.
struct MindNode: Identifiable, Hashable {
    var id: String
    var title: String
    var children: [MindNode] = []
}

/// TranscriptLine is one host's turn in an audio overview.
struct TranscriptLine: Identifiable, Hashable {
    var id: Int
    var host: String
    var start: Double
    var text: String
}

// MARK: - Sharing and account

/// Collaborator mirrors ProjectCollaborator.
struct Collaborator: Identifiable, Hashable {
    var email: String
    var name: String
    var role: Role
    var pending = false
    var id: String { email }
    var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }
}

/// LinkAccess is who can open a notebook's share link (ShareSettings).
enum LinkAccess: String, Hashable, CaseIterable, Identifiable {
    case restricted, anyoneWithLink
    var id: Self { self }
    var label: String { self == .restricted ? "Restricted" : "Anyone with the link" }
}

/// ShareSettings mirrors notebooklm.v1alpha1.ShareSettings.
struct ShareSettings: Hashable {
    var access: LinkAccess = .restricted
    var linkRole: Role = .viewer
    var allowComments = true
    var allowDownloads = false
    var shareURL = "https://notebooklm.google.com/notebook/4f1c2a9e-agc"
}

/// Plan is the account tier.
enum Plan: String, Hashable { case standard, plus }

/// Usage is one metered allowance.
struct Usage: Identifiable, Hashable {
    var name: String
    var used: Int
    var limit: Int
    var id: String { name }
}

/// Account mirrors notebooklm.v1alpha1.Account and AccountSettings.
struct Account: Hashable {
    var name: String
    var email: String
    var plan: Plan
    var emailNotifications = true
    var defaultEmoji = "📓"
    var outputLanguage = "English"
    var usage: [Usage] = []
}

// MARK: - View models

/// Library is the notebook list.
@Observable
final class Library {
    var notebooks: [Notebook]
    var state: ScreenState
    var account: Account

    init(notebooks: [Notebook] = SampleData.notebooks, state: ScreenState = .loaded, account: Account = SampleData.account) {
        self.notebooks = notebooks
        self.state = state
        self.account = account
    }
}

/// Workspace is one open notebook: its sources, chat, notes, and studio.
@Observable
final class Workspace {
    var notebook: Notebook
    var sources: [Source]
    var labels: [SourceLabel]
    var selectedSources: Set<String>
    var messages: [ChatMessage]
    var suggestions: [String]
    var config: ChatConfig
    var notes: [Note]
    var artifacts: [Artifact]
    var sourcesState: ScreenState = .loaded
    var chatState: ScreenState = .loaded
    var studioState: ScreenState = .loaded
    var notesState: ScreenState = .loaded

    init(
        notebook: Notebook = SampleData.notebooks[0],
        sources: [Source] = SampleData.sources,
        labels: [SourceLabel] = SampleData.labels,
        messages: [ChatMessage] = SampleData.messages,
        suggestions: [String] = SampleData.suggestions,
        config: ChatConfig = ChatConfig(),
        notes: [Note] = SampleData.notes,
        artifacts: [Artifact] = SampleData.artifacts
    ) {
        self.notebook = notebook
        self.sources = sources
        self.labels = labels
        self.selectedSources = Set(sources.filter { $0.status == .enabled }.map(\.id))
        self.messages = messages
        self.suggestions = suggestions
        self.config = config
        self.notes = notes
        self.artifacts = artifacts
    }

    func source(_ id: String) -> Source? { sources.first { $0.id == id } }

    /// empty is a new notebook with nothing in it.
    static var empty: Workspace {
        Workspace(
            notebook: Notebook(id: "new", title: "Untitled notebook", emoji: "📓", sourceCount: 0, created: Sample.now, modified: Sample.now),
            sources: [], labels: [], messages: [], suggestions: [], notes: [], artifacts: [])
    }
}

// MARK: - Shared views

/// SourceIcon is a source's type glyph on a tinted tile.
struct SourceIcon: View {
    var type: SourceType
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: type.symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundStyle(type.tint)
            .frame(width: size, height: size)
            .background(type.tint.opacity(0.14), in: .rect(cornerRadius: size * 0.27))
    }
}

/// EmojiTile is a notebook's emoji on its tint.
struct EmojiTile: View {
    var notebook: Notebook
    var size: CGFloat = 28

    var body: some View {
        Text(notebook.emoji)
            .font(.system(size: size * 0.55))
            .frame(width: size, height: size)
            .background(notebook.tint.opacity(0.16), in: .rect(cornerRadius: size * 0.25))
    }
}

/// Pill is a small capsule label.
struct Pill: View {
    var text: String
    var symbol: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol) }
            Text(text)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint.opacity(0.12), in: .capsule)
    }
}

/// CitationMarker is the numbered chip inside an answer that links to a
/// source passage.
struct CitationMarker: View {
    var number: Int
    var active = false

    var body: some View {
        Text("\(number)")
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(active ? Color.white : Color.accentColor)
            .frame(minWidth: 16, minHeight: 16)
            .padding(.horizontal, 2)
            .background(active ? Color.accentColor : Color.accentColor.opacity(0.14), in: .circle)
    }
}

/// PaneHeader is the title row at the top of a workspace pane.
struct PaneHeader<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            trailing
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// LoadingView is a spinner with a caption.
struct LoadingView: View {
    var caption: String

    var body: some View {
        VStack(spacing: 10) {
            ProgressView().controlSize(.regular)
            Text(caption).font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// SkeletonRows is a redacted placeholder list shown while rows load.
struct SkeletonRows: View {
    var count = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<count, id: \.self) { i in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 5).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 5) {
                        RoundedRectangle(cornerRadius: 3).frame(width: [180, 140, 200, 120, 160][i % 5], height: 9)
                        RoundedRectangle(cornerRadius: 3).frame(width: 90, height: 7).opacity(0.6)
                    }
                }
            }
        }
        .foregroundStyle(.quaternary)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// FailureView shows a Failure with its recovery button.
struct FailureView: View {
    var failure: Failure
    var retry: () -> Void = {}

    var body: some View {
        ContentUnavailableView {
            Label(failure.title, systemImage: failure.symbol)
        } description: {
            Text(failure.message)
        } actions: {
            Button(failure.action, action: retry)
                .buttonStyle(.borderedProminent)
        }
    }
}

/// StateSwitch draws content when state is loaded and the matching
/// placeholder otherwise.
struct StateSwitch<Content: View, Empty: View, Loading: View>: View {
    var state: ScreenState
    @ViewBuilder var content: Content
    @ViewBuilder var empty: Empty
    @ViewBuilder var loading: Loading

    var body: some View {
        switch state {
        case .loaded: content
        case .loading: loading
        case .empty: empty
        case .failed(let f): FailureView(failure: f)
        }
    }
}

/// Card is the rounded surface used for studio tiles and grid items.
struct Card<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(.background, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
    }
}

// MARK: - Sample data

/// SampleData is a coherent notebook about the Apollo Guidance Computer.
enum SampleData {
    static let labels: [SourceLabel] = [
        SourceLabel(id: "l-hw", name: "Hardware", color: .orange),
        SourceLabel(id: "l-sw", name: "Software", color: .blue),
        SourceLabel(id: "l-ops", name: "Mission ops", color: .green),
    ]

    static let notebooks: [Notebook] = [
        Notebook(id: "agc", title: "Apollo Guidance Computer", emoji: "🚀", sourceCount: 8,
                 created: Sample.ago(days: 41), modified: Sample.ago(minutes: 12), starred: true, sharedWith: 3, tint: .indigo),
        Notebook(id: "go-mm", title: "The Go Memory Model", emoji: "🐹", sourceCount: 5,
                 created: Sample.ago(days: 90), modified: Sample.ago(hours: 5), starred: true, tint: .cyan),
        Notebook(id: "sourdough", title: "Sourdough Fermentation", emoji: "🍞", sourceCount: 12,
                 created: Sample.ago(days: 120), modified: Sample.ago(days: 1), tint: .orange),
        Notebook(id: "climate", title: "Carbon Pricing Policy Review", emoji: "🌍", sourceCount: 23,
                 created: Sample.ago(days: 200), modified: Sample.ago(days: 3), role: .editor, sharedWith: 6, tint: .green),
        Notebook(id: "q3", title: "Q3 Customer Interviews", emoji: "🎙️", sourceCount: 31,
                 created: Sample.ago(days: 60), modified: Sample.ago(days: 6), role: .viewer, sharedWith: 11, tint: .pink),
        Notebook(id: "thesis", title: "Thesis — Protein Folding Kinetics", emoji: "🧬", sourceCount: 47,
                 created: Sample.ago(days: 400), modified: Sample.ago(days: 14), tint: .purple),
        Notebook(id: "feat-shakes", title: "The Complete Works of Shakespeare", emoji: "🎭", sourceCount: 44,
                 created: Sample.ago(days: 300), modified: Sample.ago(days: 30), role: .viewer, featured: true, tint: .brown),
    ]

    static let passages: [Passage] = [
        Passage(id: "p-1202", page: 112, heading: "Executive overflow and restarts",
                text: "When the Executive found no free core set for a new job it raised alarm 1202 and performed a software restart. Restart protection preserved the state of the highest-priority jobs, so guidance and display continued while low-priority work was shed."),
        Passage(id: "p-rr", page: 114, heading: "Rendezvous radar interface",
                text: "With the rendezvous radar switch in SLEW or AUTO, the CDU interface generated counter interrupts at up to 6,400 per second, consuming roughly 13 percent of available computer time during powered descent."),
        Passage(id: "p-core", page: 31, heading: "Core rope memory",
                text: "Fixed memory consisted of 36,864 words of core rope, woven by hand at Raytheon. A wire threaded through a core stored a one; a wire routed around it stored a zero."),
        Passage(id: "p-dsky", page: 58, heading: "DSKY verbs and nouns",
                text: "Astronauts entered commands as verb-noun pairs. Verb 16 Noun 68, for example, monitored range to the landing site, time to ignition, and velocity change."),
    ]

    static let sources: [Source] = [
        Source(id: "s-manual", title: "AGC Programmer's Manual, Block II", type: .localFile, added: Sample.ago(days: 41),
               words: 182_400, labelIDs: ["l-sw"],
               summary: "The Block II programmer's manual describes the AGC's instruction set, the Executive and Waitlist schedulers, interrupt handling, and restart protection.",
               topics: ["Executive", "Waitlist", "Restart protection", "Interpreter", "Interrupts"],
               passages: passages),
        Source(id: "s-hamilton", title: "Margaret Hamilton — Lessons from Apollo", type: .youtube, added: Sample.ago(days: 40),
               words: 9_800, url: "https://youtube.com/watch?v=1202alarm", labelIDs: ["l-sw"],
               summary: "Hamilton recounts how priority scheduling and restart protection let the Apollo 11 landing continue through the 1201 and 1202 alarms.",
               topics: ["Priority scheduling", "Software engineering", "Apollo 11"]),
        Source(id: "s-ehw", title: "Eldon Hall — Journey to the Moon (ch. 7)", type: .localFile, added: Sample.ago(days: 39),
               words: 21_300, labelIDs: ["l-hw"],
               summary: "Hall describes the integrated-circuit logic and core rope memory of the AGC and the manufacturing at Raytheon.",
               topics: ["Integrated circuits", "Core rope", "Raytheon"]),
        Source(id: "s-transcript", title: "Apollo 11 Air-to-Ground Transcript", type: .webPage, added: Sample.ago(days: 20),
               words: 64_000, url: "https://history.nasa.gov/afj/ap11fj/", labelIDs: ["l-ops"],
               summary: "The full air-to-ground voice transcript of Apollo 11, including the powered descent and program alarms.",
               topics: ["Powered descent", "Program alarms", "CAPCOM"]),
        Source(id: "s-repo", title: "virtualagc (txtar)", type: .text, added: Sample.ago(days: 2), words: 412_000, labelIDs: ["l-sw"],
               sync: SyncInfo(path: "~/src/virtualagc/Luminary099", files: 214, bytes: 14_700_000, parts: 3, partsUploaded: 3,
                              lastSynced: Sample.ago(hours: 3), freshness: .stale),
               summary: "Luminary 099 source code for the Lunar Module guidance computer, as flown on Apollo 11.",
               topics: ["Luminary", "BURN_BABY_BURN", "P63", "P64"]),
        Source(id: "s-notes", title: "Reading notes", type: .googleDocs, added: Sample.ago(days: 30), words: 3_100,
               freshness: .fresh, summary: "Personal notes on the alarms, the radar switch checklist error, and the DSKY.", topics: ["1202", "Checklist"]),
        Source(id: "s-slides", title: "MIT IL guidance overview deck", type: .googleSlides, status: .processing(0.62), added: Sample.ago(minutes: 1), words: 0),
        Source(id: "s-private", title: "Apollo 11 descent — restored footage", type: .youtube, status: .error(.youtubePrivate),
               added: Sample.ago(minutes: 4), words: 0, url: "https://youtube.com/watch?v=restored"),
    ]

    static let suggestions = [
        "Why did the 1202 alarm not abort the landing?",
        "How was core rope memory manufactured?",
        "What did Verb 16 Noun 68 display?",
    ]

    static let messages: [ChatMessage] = [
        .user("m1", "What caused the 1202 alarms during the Apollo 11 descent?"),
        ChatMessage(
            id: "m2", role: .model,
            spans: [
                AnswerSpan(text: "The alarms meant the computer was overloaded. "),
                AnswerSpan(text: "With the rendezvous radar switch left in SLEW, its interface sent counter interrupts that consumed about 13% of computer time", citations: [1]),
                AnswerSpan(text: ", so the Executive ran out of core sets for new jobs and raised alarm 1202. "),
                AnswerSpan(text: "Restart protection shed low-priority jobs and kept guidance and the displays running", citations: [2, 3]),
                AnswerSpan(text: ", which is why Mission Control could call \"go\" on the alarm."),
            ],
            citations: [
                Citation(number: 1, sourceID: "s-manual", passageID: "p-rr", confidence: 0.91, excerpt: [
                    CitationSegment(text: "the CDU interface generated counter interrupts at up to 6,400 per second, "),
                    CitationSegment(text: "consuming roughly 13 percent of available computer time", emphasized: true),
                    CitationSegment(text: " during powered descent."),
                ]),
                Citation(number: 2, sourceID: "s-manual", passageID: "p-1202", confidence: 0.88, excerpt: [
                    CitationSegment(text: "Restart protection preserved the state of the highest-priority jobs, "),
                    CitationSegment(text: "so guidance and display continued while low-priority work was shed.", emphasized: true),
                ]),
                Citation(number: 3, sourceID: "s-hamilton", confidence: 0.74, excerpt: [
                    CitationSegment(text: "The software was designed to recognize that it had more to do than it should, "),
                    CitationSegment(text: "and to keep only the most important tasks.", emphasized: true),
                ]),
            ],
            followUps: ["Why was the radar switch in SLEW?", "What is the difference between 1201 and 1202?"],
            saved: true),
    ]

    static let notes: [Note] = [
        Note(id: "n1", title: "Why the landing continued", content: "The 1202 alarm signalled Executive overflow, not a hardware fault. Restart protection kept P63/P64 running, so the abort rule did not apply.\n\nOpen question: who decided the radar switch position on the checklist?", kind: .written, modified: Sample.ago(hours: 2)),
        Note(id: "n2", title: "1202 alarm: cause and recovery", content: "The alarms meant the computer was overloaded. With the rendezvous radar switch left in SLEW…", kind: .savedResponse, modified: Sample.ago(hours: 3), citations: 3),
        Note(id: "n3", title: "Study guide", content: "Short-answer quiz, essay questions, and a glossary of AGC terms: Executive, Waitlist, core set, VAC area, DSKY.", kind: .studio, modified: Sample.ago(days: 1)),
        Note(id: "n4", title: "Core rope weaving", content: "LOL: “little old ladies” method. A wire through a core is a 1, around it a 0. 36,864 words fixed.", kind: .written, modified: Sample.ago(days: 5)),
    ]

    static let artifacts: [Artifact] = [
        Artifact(id: "a-audio", title: "Program Alarm 1202: How Apollo 11 Landed Anyway", type: .audio, state: .ready, sourceCount: 6,
                 created: Sample.ago(hours: 6), length: 1_118, instructions: "Focus on the software engineering decisions."),
        Artifact(id: "a-video", title: "Inside the Apollo Guidance Computer", type: .video,
                 state: .creating(progress: 0.42, stage: "Drawing slides"), sourceCount: 6, created: Sample.ago(minutes: 3)),
        Artifact(id: "a-slides", title: "AGC Architecture in Five Slides", type: .slides, state: .ready, sourceCount: 4,
                 created: Sample.ago(days: 1), length: 5),
        Artifact(id: "a-mind", title: "AGC Mind Map", type: .mindMap, state: .ready, sourceCount: 6, created: Sample.ago(days: 1)),
        Artifact(id: "a-report", title: "Briefing Doc", type: .report, state: .failed("Generation failed: two sources are still processing."),
                 sourceCount: 8, created: Sample.ago(minutes: 30)),
        Artifact(id: "a-app", title: "DSKY Simulator", type: .app, state: .ready, sourceCount: 3, created: Sample.ago(days: 2)),
    ]

    static let slides: [Slide] = [
        Slide(id: 1, title: "The Apollo Guidance Computer", bullets: ["2 MHz clock, 16-bit words", "36,864 words fixed, 2,048 erasable", "Flew on every Apollo mission"], symbol: "cpu"),
        Slide(id: 2, title: "Core Rope Memory", bullets: ["Hand-woven at Raytheon", "Through a core = 1, around = 0", "Software literally woven into hardware"], symbol: "circle.grid.cross"),
        Slide(id: 3, title: "The Executive", bullets: ["Priority-based cooperative scheduler", "8 core sets, 5 VAC areas", "Overflow raises 1201 / 1202"], symbol: "list.number"),
        Slide(id: 4, title: "Restart Protection", bullets: ["Phase tables checkpoint each job", "Restarts keep high-priority work", "Turned a fault into an alarm"], symbol: "arrow.clockwise.circle"),
        Slide(id: 5, title: "The DSKY", bullets: ["Verb–noun command language", "V16N68: range, TTI, ΔV", "19 keys, 3 data registers"], symbol: "keyboard"),
    ]

    static let mindMap = MindNode(id: "root", title: "Apollo Guidance Computer", children: [
        MindNode(id: "hw", title: "Hardware", children: [
            MindNode(id: "ic", title: "Integrated circuits"),
            MindNode(id: "rope", title: "Core rope memory"),
            MindNode(id: "dsky", title: "DSKY"),
        ]),
        MindNode(id: "sw", title: "Software", children: [
            MindNode(id: "exec", title: "Executive"),
            MindNode(id: "wait", title: "Waitlist"),
            MindNode(id: "restart", title: "Restart protection"),
        ]),
        MindNode(id: "ops", title: "Apollo 11 descent", children: [
            MindNode(id: "alarms", title: "1201 / 1202 alarms"),
            MindNode(id: "radar", title: "Rendezvous radar"),
        ]),
        MindNode(id: "people", title: "People", children: [
            MindNode(id: "hamilton", title: "Margaret Hamilton"),
            MindNode(id: "hall", title: "Eldon Hall"),
        ]),
    ])

    static let transcript: [TranscriptLine] = [
        TranscriptLine(id: 1, host: "Host A", start: 0, text: "So picture this: you're forty thousand feet above the Moon and the computer starts flashing an alarm nobody has memorized."),
        TranscriptLine(id: 2, host: "Host B", start: 9, text: "Program alarm 1202. And Armstrong's voice goes up half an octave — \"Give us a reading on the 1202.\""),
        TranscriptLine(id: 3, host: "Host A", start: 18, text: "What's wild is the software was doing exactly what it was designed to do. It was shedding work."),
        TranscriptLine(id: 4, host: "Host B", start: 26, text: "Right, restart protection. Hamilton's team had built it so the important jobs survived a restart."),
        TranscriptLine(id: 5, host: "Host A", start: 35, text: "And the reason it was overloaded at all comes down to a single switch on a checklist."),
    ]

    static let collaborators: [Collaborator] = [
        Collaborator(email: "ada@example.com", name: "Ada Park", role: .owner),
        Collaborator(email: "jun@example.com", name: "Jun Watanabe", role: .editor),
        Collaborator(email: "sam@example.com", name: "Sam Rivera", role: .viewer),
        Collaborator(email: "lee@example.org", name: "Lee Okafor", role: .viewer, pending: true),
    ]

    static let account = Account(
        name: "Ada Park", email: "ada@example.com", plan: .standard,
        usage: [
            Usage(name: "Notebooks", used: 7, limit: 100),
            Usage(name: "Chats today", used: 38, limit: 50),
            Usage(name: "Audio Overviews today", used: 2, limit: 3),
            Usage(name: "Sources per notebook", used: 47, limit: 50),
        ])
}
