# notebooklm

The SwiftUI views of a native macOS client for NotebookLM, as `#Preview`
blocks: the three-pane notebook window, the notebook library, sources,
chat with citations, notes, studio outputs, sharing, and settings. Each
screen has populated, empty, loading, and error previews.

Models.swift holds the data types, modeled on the notebooklm.v1alpha1
protos (Project, Source, SourceIssue, Note, Artifact, ChatbotConfig,
ChatCitation, ShareSettings, Account), the `Library` and `Workspace` view
models, shared views, and deterministic sample data about the Apollo
Guidance Computer. Previews never touch the network.

Every file compiles with Models.swift as a dependency. Workspace.swift
composes the others, so render it with all of them:

	swiftpreview list -dep Models.swift Sources.swift
	swiftpreview render -fit -dep Models.swift -out /tmp/nlm Chat.swift
	swiftpreview render -fit -at 1.5s $(for f in *.swift; do [ $f = Workspace.swift ] || echo -dep $f; done) Workspace.swift

`go test .` compiles the directory as one module, renders every preview,
and fails on blank or placeholder renders.
GAPS.md lists what swiftpreview could not render and how the previews
work around it.

- Workspace.swift: the scene, menu commands, keyboard shortcuts, and the
  notebook window (sidebar, sources, chat or notes, studio inspector)
- Library.swift: notebook grid and list, new and rename sheets
- Sharing.swift: collaborators, link access, and share settings
- Sources.swift: the source list with labels, selection, sync parts, and
  freshness
- AddSource.swift: add from file, URL, text, Google Drive, or discovery
- SourceDetail.swift: the source guide, passages, and sync detail
- Chat.swift: the conversation, inline citations, suggested questions,
  and the composer
- Citations.swift: citation cards and lists
- ChatSettings.swift: the chat goal, persona, and response length
- Notes.swift: the notes list and editor
- Studio.swift: studio tiles, generated outputs, and customize sheets
- AudioPlayer.swift: the audio overview player, transcript, and mini player
- Video.swift: the video overview player
- Slides.swift: the slide deck viewer
- MindMap.swift: the mind map
- GeneratedApps.swift: generated apps, with a working DSKY simulator
- Settings.swift: the settings window and sign-in
