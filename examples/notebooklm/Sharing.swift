// Sharing is the Share sheet of a notebook: people with access, link
// access, and what shared readers may do.

import SwiftUI

/// ShareNotebookView is the content of a notebook's Share sheet. Only the
/// owner can change sharing; everyone else sees it read-only.
struct ShareNotebookView: View {
    var notebook: Notebook
    var collaborators: [Collaborator]
    var state: ScreenState
    var onDone: () -> Void

    @State private var settings: ShareSettings
    @State private var email: String
    @State private var inviteRole: Role = .viewer
    @State private var linkCopied: Bool

    init(notebook: Notebook, collaborators: [Collaborator], settings: ShareSettings,
         state: ScreenState = .loaded, email: String = "", linkCopied: Bool = false,
         onDone: @escaping () -> Void = {}) {
        self.notebook = notebook
        self.collaborators = collaborators
        self.state = state
        self.onDone = onDone
        _settings = State(initialValue: settings)
        _email = State(initialValue: email)
        _linkCopied = State(initialValue: linkCopied)
    }

    private var canEdit: Bool { notebook.role == .owner }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShareHeader(notebook: notebook)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 14)

            Group {
                switch state {
                case .loading:
                    ShareLoading()
                case .failed(let f):
                    FailureView(failure: f)
                case .loaded, .empty:
                    form
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()
            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 18) {
            if canEdit {
                ShareInviteField(email: $email, role: $inviteRole)
            } else {
                Label("Only the owner can change sharing. Ask \(owner?.name ?? "the owner") to add people or change link access.",
                      systemImage: "lock.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("People with access").font(.headline)
                VStack(spacing: 0) {
                    ForEach(Array(collaborators.enumerated()), id: \.element.id) { i, c in
                        if i > 0 { Divider().padding(.leading, 50) }
                        ShareCollaboratorRow(collaborator: c, isYou: c.email == SampleData.account.email, canEdit: canEdit)
                    }
                    if collaborators.count <= 1 {
                        Divider().padding(.leading, 50)
                        Text(canEdit ? "Only you can open this notebook. Invite people by email or turn on link sharing."
                                     : "No one else has access.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 10)
                            .padding(.leading, 50)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 10)
                .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("General access").font(.headline)
                ShareLinkAccess(settings: $settings, canEdit: canEdit)
                    .padding(10)
                    .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Allow people to comment on notes", isOn: $settings.allowComments)
                Toggle("Allow viewers to download sources and Studio outputs", isOn: $settings.allowDownloads)
            }
            .toggleStyle(.checkbox)
            .disabled(!canEdit)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }

    private var owner: Collaborator? { collaborators.first { $0.role == .owner } }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                linkCopied = true
            } label: {
                Label("Copy Link", systemImage: "link")
            }
            .disabled(state != .loaded)
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .help(settings.shareURL)

            if linkCopied {
                Label(settings.access == .restricted ? "Link copied. Only people with access can open it." : "Link copied",
                      systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .transition(.opacity)
            }
            Spacer()
            if canEdit && !email.isEmpty {
                Button("Cancel", action: onDone)
                    .keyboardShortcut(.cancelAction)
                Button("Send Invite", action: onDone)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Done", action: onDone)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.regular)
    }
}

// MARK: - Parts

private struct ShareHeader: View {
    var notebook: Notebook

    var body: some View {
        HStack(spacing: 12) {
            EmojiTile(notebook: notebook, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Share “\(notebook.title)”")
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Text("\(notebook.sourceCount) sources · edited \(relative(notebook.modified))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ShareInviteField: View {
    @Binding var email: String
    @Binding var role: Role

    private var valid: Bool { email.contains("@") && email.contains(".") }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "person.badge.plus").foregroundStyle(.secondary)
                    TextField("Add people by email", text: $email)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(.background, in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))

                Picker("Role", selection: $role) {
                    Text("Viewer").tag(Role.viewer)
                    Text("Editor").tag(Role.editor)
                }
                .labelsHidden()
                .fixedSize()
                .help("What invited people can do")
            }
            if !email.isEmpty && !valid {
                Label("Enter a full email address, like name@example.com.", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.red)
            } else if !email.isEmpty {
                Text("\(email) will get an email invitation as \(role == .editor ? "an editor" : "a viewer").")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ShareAvatar: View {
    var collaborator: Collaborator
    var size: CGFloat = 30

    private var tint: Color {
        let palette: [Color] = [.blue, .orange, .green, .pink, .purple, .teal]
        return palette[collaborator.email.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palette.count]
    }

    var body: some View {
        Group {
            if collaborator.pending {
                Image(systemName: "envelope")
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
                    .overlay(Circle().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2])).foregroundStyle(.secondary))
            } else {
                Text(collaborator.initials)
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(tint.gradient, in: .circle)
            }
        }
    }
}

private struct ShareCollaboratorRow: View {
    var collaborator: Collaborator
    var isYou: Bool
    var canEdit: Bool

    var body: some View {
        HStack(spacing: 10) {
            ShareAvatar(collaborator: collaborator)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(collaborator.pending ? collaborator.email : collaborator.name + (isYou ? " (you)" : ""))
                        .lineLimit(1)
                    if collaborator.pending {
                        Pill(text: "Invite pending", symbol: "clock", tint: .orange)
                    }
                }
                Text(collaborator.pending ? "Invited as \(collaborator.role.label.lowercased())" : collaborator.email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if collaborator.role == .owner || !canEdit {
                Text(collaborator.role.label)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
            } else {
                Menu {
                    Picker("Role", selection: .constant(collaborator.role)) {
                        Text("Viewer").tag(Role.viewer)
                        Text("Editor").tag(Role.editor)
                    }
                    .pickerStyle(.inline)
                    Divider()
                    if collaborator.pending {
                        Button("Resend Invite") {}
                        Button("Cancel Invite", role: .destructive) {}
                    } else {
                        Button("Transfer Ownership…") {}
                        Button("Remove Access", role: .destructive) {}
                    }
                } label: {
                    Text(collaborator.role.label)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Change \(collaborator.name)'s access")
            }
        }
        .padding(.vertical, 7)
        .contextMenu {
            Button("Copy Email Address") {}
            if canEdit && collaborator.role != .owner {
                Button("Remove Access", role: .destructive) {}
            }
        }
    }
}

private struct ShareLinkAccess: View {
    @Binding var settings: ShareSettings
    var canEdit: Bool

    private var restricted: Bool { settings.access == .restricted }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: restricted ? "lock.fill" : "globe")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(restricted ? Color.secondary : Color.green)
                .frame(width: 30, height: 30)
                .background((restricted ? Color.secondary : Color.green).opacity(0.14), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                if canEdit {
                    Picker("Link access", selection: $settings.access) {
                        ForEach(LinkAccess.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } else {
                    Text(settings.access.label).padding(.vertical, 3)
                }
                Text(restricted
                     ? "Only people with access can open the notebook with this link."
                     : "Anyone on the internet with the link can \(settings.linkRole == .editor ? "edit" : "view") this notebook.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !restricted {
                if canEdit {
                    Picker("Link role", selection: $settings.linkRole) {
                        Text("Viewer").tag(Role.viewer)
                        Text("Editor").tag(Role.editor)
                    }
                    .labelsHidden()
                    .fixedSize()
                } else {
                    Text(settings.linkRole.label).foregroundStyle(.secondary).padding(.top, 3)
                }
            }
        }
    }
}

private struct ShareLoading: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RoundedRectangle(cornerRadius: 6).frame(height: 28)
            VStack(alignment: .leading, spacing: 12) {
                RoundedRectangle(cornerRadius: 3).frame(width: 130, height: 11)
                ForEach(0..<3, id: \.self) { i in
                    HStack(spacing: 10) {
                        Circle().frame(width: 30, height: 30)
                        VStack(alignment: .leading, spacing: 5) {
                            RoundedRectangle(cornerRadius: 3).frame(width: [120, 150, 100][i], height: 9)
                            RoundedRectangle(cornerRadius: 3).frame(width: 160, height: 7).opacity(0.6)
                        }
                        Spacer()
                        RoundedRectangle(cornerRadius: 3).frame(width: 50, height: 9)
                    }
                }
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading sharing settings…").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(.quaternary)
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }
}

// MARK: - Previews

#Preview("Sharing") {
    ShareNotebookView(notebook: SampleData.notebooks[0], collaborators: SampleData.collaborators,
                      settings: ShareSettings())
        .frame(width: 520, height: 600)
        .background(.background)
}

#Preview("Sharing · Anyone with Link") {
    ShareNotebookView(notebook: SampleData.notebooks[0], collaborators: SampleData.collaborators,
                      settings: ShareSettings(access: .anyoneWithLink, linkRole: .viewer, allowComments: true, allowDownloads: true))
        .frame(width: 520, height: 600)
        .background(.background)
}

#Preview("Sharing · Inviting") {
    ShareNotebookView(notebook: SampleData.notebooks[0], collaborators: SampleData.collaborators,
                      settings: ShareSettings(), email: "grace@example.com")
        .frame(width: 520, height: 620)
        .background(.background)
}

#Preview("Sharing · Link Copied") {
    ShareNotebookView(notebook: SampleData.notebooks[0], collaborators: SampleData.collaborators,
                      settings: ShareSettings(access: .anyoneWithLink), linkCopied: true)
        .frame(width: 520, height: 600)
        .background(.background)
}

#Preview("Sharing · Not Shared") {
    ShareNotebookView(notebook: SampleData.notebooks[1], collaborators: [SampleData.collaborators[0]],
                      settings: ShareSettings())
        .frame(width: 520, height: 480)
        .background(.background)
}

#Preview("Sharing · Viewer") {
    ShareNotebookView(notebook: SampleData.notebooks[4],
                      collaborators: [
                          Collaborator(email: "maya@example.com", name: "Maya Chen", role: .owner),
                          Collaborator(email: "ada@example.com", name: "Ada Park", role: .viewer),
                          Collaborator(email: "omar@example.com", name: "Omar Haddad", role: .editor),
                      ],
                      settings: ShareSettings(access: .anyoneWithLink, linkRole: .viewer))
        .frame(width: 520, height: 560)
        .background(.background)
}

#Preview("Sharing · Loading") {
    ShareNotebookView(notebook: SampleData.notebooks[0], collaborators: [], settings: ShareSettings(), state: .loading)
        .frame(width: 520, height: 480)
        .background(.background)
}

#Preview("Sharing · Error") {
    ShareNotebookView(notebook: SampleData.notebooks[0], collaborators: [], settings: ShareSettings(), state: .failed(.offline))
        .frame(width: 520, height: 480)
        .background(.background)
}
