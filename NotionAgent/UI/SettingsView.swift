import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    @State private var anthropicKey: String = Keychain.get(Keychain.Key.anthropicAPIKey) ?? ""
    @State private var notionClientId: String = Keychain.get(Keychain.Key.notionClientId) ?? ""
    @State private var notionClientSecret: String = Keychain.get(Keychain.Key.notionClientSecret) ?? ""

    var body: some View {
        TabView {
            GettingStartedSettings().environmentObject(state)
                .tabItem { Label("Start here", systemImage: "sparkles") }
            accountsTab.tabItem { Label("Accounts", systemImage: "person.crop.circle") }
            agentTab.tabItem { Label("Agent", systemImage: "slider.horizontal.3") }
            FavoritesSettings().environmentObject(state)
                .tabItem { Label("Favorites", systemImage: "star") }
            RoutingSettings().environmentObject(state)
                .tabItem { Label("Routing", systemImage: "arrow.triangle.branch") }
            HistorySettings().environmentObject(state)
                .tabItem { Label("History", systemImage: "clock") }
            permissionsTab.tabItem { Label("Permissions", systemImage: "lock.shield") }
        }
        .frame(width: 560, height: 480)
        .padding(20)
    }

    private var accountsTab: some View {
        Form {
            Section("Anthropic") {
                SecureField("API key (sk-ant-…)", text: $anthropicKey)
                    .onSubmit { Keychain.set(anthropicKey, for: Keychain.Key.anthropicAPIKey) }
                Button("Save key") {
                    Keychain.set(anthropicKey, for: Keychain.Key.anthropicAPIKey)
                }
            }

            Section("Notion Integration (public OAuth)") {
                Text("Register a public integration at notion.so/my-integrations, then paste its credentials here.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Client ID", text: $notionClientId)
                SecureField("Client Secret", text: $notionClientSecret)
                HStack {
                    Text("Redirect URI:")
                    Text("http://localhost:\(state.redirectPort)/callback")
                        .textSelection(.enabled)
                        .font(.system(.body, design: .monospaced))
                }
                Button("Save credentials") {
                    Keychain.set(notionClientId, for: Keychain.Key.notionClientId)
                    Keychain.set(notionClientSecret, for: Keychain.Key.notionClientSecret)
                }

                if state.isAuthenticatedWithNotion {
                    HStack {
                        Text("Connected to \(state.workspaceName)").foregroundStyle(.green)
                        Spacer()
                        Button("Sign out") { state.signOutOfNotion() }
                    }
                } else {
                    Button("Sign in to Notion") { state.signInToNotion() }
                        .disabled(notionClientId.isEmpty || notionClientSecret.isEmpty)
                }
            }
        }
    }

    private var agentTab: some View {
        Form {
            Section("Default parent page") {
                HStack {
                    TextField("Notion page URL or ID", text: $state.defaultParentPageId)
                    NotionPagePickerButton { id, _, url in
                        state.defaultParentPageId = url.isEmpty ? id : url
                    }
                }
                Text("New pages will be created as children of this page by default. Paste a page URL or pick one from your workspace.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Model") {
                Picker("Claude model", selection: $state.claudeModel) {
                    Text("Opus 4.7 (smartest, slower)").tag("claude-opus-4-7")
                    Text("Sonnet 4.6 (balanced — default)").tag("claude-sonnet-4-6")
                    Text("Haiku 4.5 (fastest, cheapest)").tag("claude-haiku-4-5-20251001")
                }
                .pickerStyle(.menu)
                Text("Tool-use quality is strong on all three; pick Haiku if you mostly do quick captures, Opus for complex multi-step edits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Global instructions (NOTION.md)") {
                Text("A markdown file the agent reads on every turn. Use it to describe conventions, default formats, or anything that should apply workspace-wide.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(state.instructionsFileURL.path)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Edit NOTION.md") { state.openInstructionsFile() }
                }
                Text("Tip: to give a single page its own rules, add a toggle block titled \"🤖 Agent instructions\" at the top of that page.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Speed vs. smarts") {
                Toggle("Quick-capture mode — skip Claude, dump transcript as a bullet", isOn: $state.quickCaptureMode)
                Text("Fastest possible capture: no tool use, no reasoning. Goes straight to the default parent (or the favorite you triggered).")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Tip: ⌃⌥R clears conversation memory from anywhere, no menu bar needed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Safety") {
                Toggle("Confirmation mode — ask before every Notion write", isOn: $state.confirmationMode)
                Text("When on, every create/append triggers a modal you must approve. Off by default; the 5-second Undo HUD is the usual safety net.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Undo HUD window")
                    Slider(value: $state.undoWindowSeconds, in: 2...15, step: 1) {
                        EmptyView()
                    }
                    Text("\(Int(state.undoWindowSeconds))s")
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 32, alignment: .trailing)
                }
            }
            Section("Conversation memory") {
                Text("Recent turns carry across hotkey presses. Claude decides what's relevant — age is a hint, not a cutoff. Reset from the menu bar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Recording") {
                HStack {
                    Text("Hotkey")
                    Spacer()
                    HotkeyRecorder(
                        keyCode: Binding(
                            get: { UInt16(state.hotkeyKeyCode) },
                            set: { state.hotkeyKeyCode = Int($0) }
                        ),
                        flagsRaw: Binding(
                            get: { UInt(state.hotkeyFlagsRaw) },
                            set: { state.hotkeyFlagsRaw = Int($0) }
                        )
                    )
                    Button("Reset") { state.resetHotkeyToDefault() }
                }
                Text("Hold Shift alongside your hotkey (e.g. ⇧⌥Space) for a dry-run preview.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Tap-to-toggle recording (instead of hold-to-talk)", isOn: $state.toggleRecording)
                Toggle("Play subtle earcons on start / stop", isOn: $state.earconsEnabled)
                Text("Must also grant Accessibility in System Settings for the hotkey to work in other apps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var permissionsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Notion Agent needs three system permissions:").font(.headline)

            permissionRow(
                title: "Microphone",
                detail: "Used while you hold the push-to-talk key.",
                openURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            )
            permissionRow(
                title: "Speech Recognition",
                detail: "On-device transcription of your voice notes.",
                openURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition"
            )
            permissionRow(
                title: "Accessibility",
                detail: "Reads the current selection from the frontmost app. Toggle ON for Notion Agent.",
                openURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            )
            permissionRow(
                title: "Automation (Apple Events)",
                detail: "Queries the frontmost Chrome/Safari tab for URL, title, and selection.",
                openURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
            )
            permissionRow(
                title: "Screen Recording",
                detail: "Captures a screenshot of the focused window so the agent can see diagrams and layouts (sent as vision input to Claude, never stored).",
                openURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            )
            Spacer()
        }
    }

    private func permissionRow(title: String, detail: String, openURL: String) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                Text(title).font(.body.bold())
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open") {
                if let url = URL(string: openURL) { NSWorkspace.shared.open(url) }
            }
        }
    }
}
