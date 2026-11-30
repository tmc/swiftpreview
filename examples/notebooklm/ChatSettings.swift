// ChatSettings is the "Configure chat" sheet: the notebook's goal,
// custom persona, and response length (ChatbotConfig).

import SwiftUI

/// ChatSettingsView edits a copy of config and writes it back on Save.
/// isSaving shows the save in flight; onDismiss closes the sheet.
struct ChatSettingsView: View {
    @Binding var config: ChatConfig
    var isSaving = false
    var onDismiss: () -> Void = {}

    @State private var draft: ChatConfig

    /// personaLimit is the server's limit on the custom prompt.
    static let personaLimit = 10_000

    init(config: Binding<ChatConfig>, isSaving: Bool = false, onDismiss: @escaping () -> Void = {}) {
        _config = config
        self.isSaving = isSaving
        self.onDismiss = onDismiss
        _draft = State(initialValue: config.wrappedValue)
    }

    private var count: Int { draft.customPrompt.count }
    private var overLimit: Bool { draft.goal == .custom && count > Self.personaLimit }
    private var missingPrompt: Bool {
        draft.goal == .custom && draft.customPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Configure Chat").font(.title3.weight(.semibold))
                Text("Settings apply to this notebook for everyone who chats with it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)

            Form {
                Section("Conversational goal") {
                    ForEach(ChatGoal.allCases) { goal in
                        ChatSettingsGoalRow(goal: goal, selected: draft.goal == goal) {
                            draft.goal = goal
                        }
                    }
                }
                if draft.goal == .custom {
                    persona
                }
                Section {
                    Picker("Response length", selection: $draft.length) {
                        ForEach(ResponseLength.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(lengthDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .disabled(isSaving)

            Divider()
            footer
        }
        .frame(minWidth: 480)
    }

    private var persona: some View {
        Section {
            TextEditor(text: $draft.customPrompt)
                .font(.body)
                .frame(height: 110)
                .scrollContentBackground(.hidden)
                .overlay(alignment: .topLeading) {
                    if draft.customPrompt.isEmpty {
                        Text("Describe a role, voice, or goal. For example: “Act as a flight controller briefing a new hire.”")
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("Custom persona")
            HStack(spacing: 6) {
                Text("Examples:").font(.caption).foregroundStyle(.secondary)
                ForEach(chatSettingsExamples, id: \.title) { ex in
                    Button(ex.title) { draft.customPrompt = ex.prompt }
                        .controlSize(.small)
                        .help(ex.prompt)
                }
            }
        } header: {
            Text("Custom persona")
        } footer: {
            HStack(alignment: .firstTextBaseline) {
                if overLimit {
                    Label("Shorten the persona by \((count - Self.personaLimit).formatted()) characters to save.",
                          systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                } else if missingPrompt {
                    Text("Write a persona, or pick an example.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(count.formatted()) / \(Self.personaLimit.formatted())")
                    .monospacedDigit()
                    .foregroundStyle(overLimit ? Color.red : Color.secondary)
            }
            .font(.caption)
        }
    }

    private var lengthDetail: String {
        switch draft.length {
        case .shorter: "Brief answers that get to the point."
        case .standard: "Answers sized to the question."
        case .longer: "Detailed answers with more context and citations."
        }
    }

    private var footer: some View {
        HStack {
            if isSaving {
                ProgressView().controlSize(.small)
                Text("Saving…").font(.callout).foregroundStyle(.secondary)
            } else if draft != config {
                Text("Unsaved changes").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel, action: onDismiss)
                .keyboardShortcut(.cancelAction)
            Button("Save") {
                config = draft
                onDismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(isSaving || overLimit || missingPrompt)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

private struct ChatSettingsGoalRow: View {
    var goal: ChatGoal
    var selected: Bool
    var action: () -> Void

    private var symbol: String {
        switch goal {
        case .standard: "bubble.left.and.bubble.right"
        case .learningGuide: "graduationcap"
        case .custom: "person.crop.circle.badge.questionmark"
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(goal.label).fontWeight(.medium)
                    Text(goal.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private let chatSettingsExamples: [(title: String, prompt: String)] = [
    ("Peer reviewer", "Act as a skeptical peer reviewer. Point out claims the sources don't support and ask for evidence."),
    ("Flight controller", "You are a retired Apollo flight controller briefing a new hire. Be concrete, use mission terminology, and explain acronyms the first time."),
    ("Plain language", "Explain everything in plain language for a curious high-school student. Avoid jargon; use analogies."),
]

#Preview("ChatSettings") {
    @Previewable @State var config = ChatConfig()
    ChatSettingsView(config: $config)
        .frame(width: 520, height: 440)
        .background(.background)
}

#Preview("ChatSettings · Learning Guide") {
    @Previewable @State var config = ChatConfig(goal: .learningGuide, length: .longer)
    ChatSettingsView(config: $config)
        .frame(width: 520, height: 440)
        .background(.background)
}

#Preview("ChatSettings · Custom") {
    @Previewable @State var config = ChatConfig(goal: .custom, customPrompt: chatSettingsExamples[1].prompt, length: .shorter)
    ChatSettingsView(config: $config)
        .frame(width: 520, height: 680)
        .background(.background)
}

#Preview("ChatSettings · Over Limit") {
    @Previewable @State var config = ChatConfig(
        goal: .custom,
        customPrompt: String(repeating: "Answer as a mission controller and cite the transcript. ", count: 185))
    ChatSettingsView(config: $config)
        .frame(width: 520, height: 680)
        .background(.background)
}

#Preview("ChatSettings · Saving") {
    @Previewable @State var config = ChatConfig(goal: .learningGuide)
    ChatSettingsView(config: $config, isSaving: true)
        .frame(width: 520, height: 440)
        .background(.background)
}
