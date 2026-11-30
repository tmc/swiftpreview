// Settings is the app's Settings window and the sign-in screen shown on
// first run and when the Google session expires.

import SwiftUI

/// SettingsTab is a pane of the Settings window.
enum SettingsTab: String, Hashable, CaseIterable, Identifiable {
    case general, account, chat, shortcuts
    var id: Self { self }

    var label: String {
        switch self {
        case .general: "General"
        case .account: "Account"
        case .chat: "Chat"
        case .shortcuts: "Shortcuts"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .account: "person.crop.circle"
        case .chat: "bubble.left.and.text.bubble.right"
        case .shortcuts: "keyboard"
        }
    }
}

/// SettingsView is the content of the app's Settings scene. accountState
/// is the state of the account fetch, which only the Account pane shows.
struct SettingsView: View {
    var account: Account
    var accountState: ScreenState

    @State private var tab: SettingsTab

    init(account: Account, accountState: ScreenState = .loaded, tab: SettingsTab = .general) {
        self.account = account
        self.accountState = accountState
        _tab = State(initialValue: tab)
    }

    var body: some View {
        TabView(selection: $tab) {
            ForEach(SettingsTab.allCases) { t in
                SettingsPane(tab: t, account: account, accountState: accountState)
                    .tabItem { Label(t.label, systemImage: t.symbol) }
                    .tag(t)
            }
        }
        .frame(width: 560)
    }
}

/// SettingsPane is one tab of SettingsView.
private struct SettingsPane: View {
    var tab: SettingsTab
    var account: Account
    var accountState: ScreenState

    var body: some View {
        switch tab {
        case .general: SettingsGeneral(account: account)
        case .account: SettingsAccount(account: account, state: accountState)
        case .chat: SettingsChat()
        case .shortcuts: SettingsShortcuts()
        }
    }
}

// MARK: - General

private struct SettingsGeneral: View {
    @State private var account: Account
    @State private var openLast = true
    @State private var showCitationPreviews = true
    @State private var openInNewWindow = false
    @State private var downloadFolder = "~/Downloads/NotebookLM"

    init(account: Account) { _account = State(initialValue: account) }

    var body: some View {
        Form {
            Section {
                Toggle("Reopen last notebook at launch", isOn: $openLast)
                Toggle("Open notebooks in new windows", isOn: $openInNewWindow)
                Picker("New notebook emoji", selection: $account.defaultEmoji) {
                    ForEach(["📓", "📚", "🧠", "💡", "🔬"], id: \.self) { Text($0).tag($0) }
                }
            }
            Section {
                Picker("Output language", selection: $account.outputLanguage) {
                    ForEach(["English", "Deutsch", "Español", "Français", "日本語", "Português"], id: \.self) { Text($0).tag($0) }
                }
            } footer: {
                Text("Chat answers, Audio Overviews, and reports are written in this language, whatever language your sources use.")
            }
            Section {
                Toggle("Preview citations on hover", isOn: $showCitationPreviews)
                LabeledContent("Save downloads to") {
                    HStack {
                        Text(downloadFolder).foregroundStyle(.secondary)
                        Button("Choose…") {}
                    }
                }
            }
            Section {
                Toggle("Email me when Studio outputs are ready", isOn: $account.emailNotifications)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Account

private struct SettingsAccount: View {
    var account: Account
    var state: ScreenState

    var body: some View {
        switch state {
        case .loading:
            LoadingView(caption: "Loading account…")
                .frame(height: 420)
        case .failed(let f):
            FailureView(failure: f)
                .frame(height: 420)
        case .loaded, .empty:
            Form {
                Section {
                    HStack(spacing: 14) {
                        SettingsInitials(name: account.name, size: 54)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(account.name).font(.title3.weight(.semibold))
                                Pill(text: account.plan == .plus ? "Plus" : "Standard",
                                     symbol: account.plan == .plus ? "sparkles" : nil,
                                     tint: account.plan == .plus ? .purple : .secondary)
                            }
                            Text(account.email).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Sign Out…") {}
                            .help("Sign out of \(account.email)")
                    }
                    .padding(.vertical, 4)
                }
                if account.plan == .standard {
                    Section {
                        SettingsUpsell()
                    }
                }
                Section {
                    if account.usage.isEmpty {
                        Text("Usage isn't available right now.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(account.usage) { u in
                        SettingsMeter(usage: u)
                    }
                } header: {
                    Text("Usage")
                } footer: {
                    Text("Daily limits reset at midnight Pacific time.")
                }
                Section {
                    LabeledContent("Google account") {
                        Button("Manage…") {}
                    }
                    LabeledContent("Your data") {
                        Button("Download a Copy…") {}
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct SettingsInitials: View {
    var name: String
    var size: CGFloat

    private var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.orange.gradient, in: .circle)
            .accessibilityLabel(name)
    }
}

private struct SettingsUpsell: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: .rect(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text("NotebookLM Plus").font(.headline)
                Text("5× more notebooks, sources, chats, and Audio Overviews, plus chat customization and usage analytics for shared notebooks.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Upgrade…") {}
                .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 4)
    }
}

private struct SettingsMeter: View {
    var usage: Usage

    private var fraction: Double { Double(usage.used) / Double(max(usage.limit, 1)) }
    private var tint: Color { fraction >= 1 ? .red : fraction >= 0.8 ? .orange : .accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(usage.name)
                Spacer()
                Text("\(usage.used) of \(usage.limit)")
                    .monospacedDigit()
                    .foregroundStyle(fraction >= 0.8 ? tint : .secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(tint).frame(width: max(6, g.size.width * min(fraction, 1)))
                }
            }
            .frame(height: 6)
            .accessibilityValue("\(usage.used) of \(usage.limit)")
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chat

private struct SettingsChat: View {
    @State private var config = ChatConfig()
    @State private var suggestions = true
    @State private var saveHistory = true
    @State private var showConfidence = false

    var body: some View {
        Form {
            Section {
                Picker("Conversational style", selection: $config.goal) {
                    ForEach(ChatGoal.allCases) { g in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(g.label)
                            Text(g.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(g)
                    }
                }
                .pickerStyle(.radioGroup)
                Picker("Response length", selection: $config.length) {
                    ForEach(ResponseLength.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Defaults for new notebooks")
            } footer: {
                Text("Each notebook can override these from its chat settings.")
            }
            Section {
                Toggle("Suggest follow-up questions", isOn: $suggestions)
                Toggle("Keep chat history between sessions", isOn: $saveHistory)
                Toggle("Show citation confidence", isOn: $showConfidence)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Shortcuts

private struct SettingsShortcuts: View {
    private let groups: [(String, [(String, String)])] = [
        ("Notebooks", [("New Notebook", "⌘N"), ("Search Notebooks", "⌘F"), ("Share…", "⇧⌘S"), ("Generate Audio Overview", "⌥⌘1")]),
        ("Sources", [("Add Source…", "⇧⌘A"), ("Sync Sources", "⌘R")]),
        ("Chat", [("Ask", "↩"), ("New Line", "⇧↩"), ("Save Reply to Notes", "⌘S"), ("Next Citation", "⌘]")]),
    ]

    var body: some View {
        Form {
            ForEach(groups, id: \.0) { group in
                Section(group.0) {
                    ForEach(group.1, id: \.0) { item in
                        LabeledContent(item.0) {
                            Text(item.1)
                                .font(.system(.callout, design: .rounded).weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.quaternary, in: .rect(cornerRadius: 4))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Sign in

/// SignInPhase is where the sign-in screen is in the Google OAuth flow.
enum SignInPhase: Hashable {
    case signedOut
    case sessionExpired(email: String)
    case signingIn
    case failed(String)
}

/// SignInView is the first-run and session-expired sign-in screen.
struct SignInView: View {
    var phase: SignInPhase
    var onSignIn: () -> Void = {}
    var onCancel: () -> Void = {}

    init(phase: SignInPhase = .signedOut, onSignIn: @escaping () -> Void = {}, onCancel: @escaping () -> Void = {}) {
        self.phase = phase
        self.onSignIn = onSignIn
        self.onCancel = onCancel
    }

    private var expiredEmail: String? {
        if case .sessionExpired(let e) = phase { e } else { nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            Image(systemName: "book.pages.fill")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .background(LinearGradient(colors: [.indigo, .blue], startPoint: .top, endPoint: .bottom),
                            in: .rect(cornerRadius: 17))
                .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
                .padding(.bottom, 18)

            Text(expiredEmail == nil ? "Welcome to NotebookLM" : "Sign in again")
                .font(.title.weight(.semibold))
                .padding(.bottom, 6)
            Text(expiredEmail.map { "Your session for \($0) expired. Sign in to pick up where you left off; nothing you wrote is lost." }
                 ?? "Your research assistant for the sources you trust. Sign in with your Google account to see your notebooks.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 24)

            VStack(spacing: 12) {
                Button(action: onSignIn) {
                    HStack(spacing: 10) {
                        if phase == .signingIn {
                            ProgressView().controlSize(.small)
                            Text("Waiting for your browser…")
                        } else {
                            SignInGoogleMark()
                            Text(expiredEmail == nil ? "Sign in with Google" : "Continue as \(expiredEmail!)")
                        }
                    }
                    .frame(minWidth: 250)
                    .padding(.vertical, 3)
                }
                .controlSize(.large)
                .buttonStyle(.bordered)
                .disabled(phase == .signingIn)
                .keyboardShortcut(.defaultAction)

                switch phase {
                case .signingIn:
                    VStack(spacing: 4) {
                        Text("Finish signing in in the browser window that opened.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Cancel", action: onCancel)
                            .buttonStyle(.link)
                            .keyboardShortcut(.cancelAction)
                    }
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: 340)
                        .padding(10)
                        .background(Color.red.opacity(0.08), in: .rect(cornerRadius: 8))
                case .sessionExpired:
                    Button("Use a Different Account", action: onSignIn)
                        .buttonStyle(.link)
                case .signedOut:
                    EmptyView()
                }
            }
            Spacer(minLength: 24)
            Text("NotebookLM uses your sources only to answer you. Your data isn't used to train models. By signing in you agree to the Terms of Service and Privacy Policy.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
                .padding(.bottom, 22)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// SignInGoogleMark draws a four-color "G" without loading remote images.
private struct SignInGoogleMark: View {
    var body: some View {
        Text("G")
            .font(.system(size: 16, weight: .bold, design: .rounded))
            .foregroundStyle(AngularGradient(
                colors: [.red, .yellow, .green, .blue, .blue, .red],
                center: .center, startAngle: .degrees(-45), endAngle: .degrees(315)))
            .frame(width: 18, height: 18)
            .accessibilityHidden(true)
    }
}

// MARK: - Previews

/// SettingsPreviewWindow draws a pane under a Settings-style toolbar of
/// tabs. Offscreen, TabView draws its tab bar as an unreadable stub, so
/// previews use this chrome; SettingsView itself uses TabView.
private struct SettingsPreviewWindow: View {
    var tab: SettingsTab
    var account: Account = SampleData.account
    var accountState: ScreenState = .loaded

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Text(tab.label).font(.headline)
                HStack(spacing: 4) {
                    ForEach(SettingsTab.allCases) { t in
                        VStack(spacing: 3) {
                            Image(systemName: t.symbol).font(.system(size: 18)).frame(height: 22)
                            Text(t.label).font(.caption)
                        }
                        .foregroundStyle(t == tab ? Color.accentColor : Color.secondary)
                        .frame(width: 74, height: 46)
                        .background(t == tab ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 7))
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
            Divider()
            SettingsPane(tab: tab, account: account, accountState: accountState)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .background(.background)
    }
}

#Preview("Settings") {
    SettingsPreviewWindow(tab: .general)
        .frame(width: 560, height: 560)
}

#Preview("Settings · Account") {
    SettingsPreviewWindow(tab: .account)
        .frame(width: 560, height: 700)
}

#Preview("Settings · Account · Plus") {
    var a = SampleData.account
    a.plan = .plus
    a.usage = [
        Usage(name: "Notebooks", used: 7, limit: 500),
        Usage(name: "Chats today", used: 38, limit: 500),
        Usage(name: "Audio Overviews today", used: 2, limit: 20),
        Usage(name: "Sources per notebook", used: 47, limit: 300),
    ]
    return SettingsPreviewWindow(tab: .account, account: a)
        .frame(width: 560, height: 600)
}

#Preview("Settings · Account · No Usage") {
    var a = SampleData.account
    a.usage = []
    return SettingsPreviewWindow(tab: .account, account: a)
        .frame(width: 560, height: 520)
}

#Preview("Settings · Account · Loading") {
    SettingsPreviewWindow(tab: .account, accountState: .loading)
        .frame(width: 560, height: 500)
}

#Preview("Settings · Account · Error") {
    SettingsPreviewWindow(tab: .account, accountState: .failed(.signedOut))
        .frame(width: 560, height: 500)
}

#Preview("Settings · Chat") {
    SettingsPreviewWindow(tab: .chat)
        .frame(width: 560, height: 560)
}

#Preview("Settings · Shortcuts") {
    SettingsPreviewWindow(tab: .shortcuts)
        .frame(width: 560, height: 700)
}

#Preview("Settings · Sign In") {
    SignInView()
        .frame(width: 560, height: 520)
        .background(.background)
}

#Preview("Settings · Sign In · Expired") {
    SignInView(phase: .sessionExpired(email: "ada@example.com"))
        .frame(width: 560, height: 520)
        .background(.background)
}

#Preview("Settings · Sign In · Signing In") {
    SignInView(phase: .signingIn)
        .frame(width: 560, height: 520)
        .background(.background)
}

#Preview("Settings · Sign In · Error") {
    SignInView(phase: .failed("Couldn't reach Google. Check your connection and try again."))
        .frame(width: 560, height: 520)
        .background(.background)
}
