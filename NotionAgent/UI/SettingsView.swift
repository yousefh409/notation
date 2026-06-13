import SwiftUI

/// The five Settings tabs. AppState holds the selection so step buttons in
/// Welcome (and first-launch onboarding) can jump straight to the right tab.
enum SettingsTab: Hashable {
    case welcome
    case connections
    case agent
    case capture
    case history
}

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        TabView(selection: $state.settingsTab) {
            WelcomeSettings()
                .tabItem { Label("Welcome", systemImage: "sparkles") }
                .tag(SettingsTab.welcome)
            ConnectionsSettings()
                .tabItem { Label("Connections", systemImage: "person.crop.circle") }
                .tag(SettingsTab.connections)
            agentTab
                .tabItem { Label("Agent", systemImage: "slider.horizontal.3") }
                .tag(SettingsTab.agent)
            CaptureSettings()
                .tabItem { Label("Capture", systemImage: "mic") }
                .tag(SettingsTab.capture)
            HistorySettings()
                .tabItem { Label("History", systemImage: "clock") }
                .tag(SettingsTab.history)
        }
        .frame(width: 640, height: 520)
    }

    // MARK: - Agent

    /// Known model choices. If the persisted tag isn't one of them (e.g. set
    /// by an older build), it is surfaced as a "Custom" entry instead of the
    /// picker silently showing nothing.
    static func modelOptions(including current: String) -> [(label: String, tag: String)] {
        var options: [(label: String, tag: String)] = [
            ("Opus 4.7 (smartest, slower)", "claude-opus-4-7"),
            ("Sonnet 4.6 (balanced — default)", "claude-sonnet-4-6"),
            ("Haiku 4.5 (fastest, cheapest)", "claude-haiku-4-5-20251001"),
        ]
        if !current.isEmpty, !options.contains(where: { $0.tag == current }) {
            options.append(("Custom: \(current)", current))
        }
        return options
    }

    private var agentTab: some View {
        Form {
            Section("Default page") {
                HStack {
                    TextField("Notion page URL or ID", text: $state.defaultParentPageId)
                    NotionPagePickerButton { id, _, url in
                        state.defaultParentPageId = url.isEmpty ? id : url
                    }
                }
                Text("New pages are created as children of this page unless a favorite or routing rule says otherwise. Paste a URL or browse your workspace.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Model") {
                Picker("Claude model", selection: $state.claudeModel) {
                    ForEach(Self.modelOptions(including: state.claudeModel), id: \.tag) { option in
                        Text(option.label).tag(option.tag)
                    }
                }
                .pickerStyle(.menu)
                Text("Tool-use quality is strong on all three; pick Haiku if you mostly do quick captures, Opus for complex multi-step edits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Global instructions (NOTION.md)") {
                Text("A markdown file the agent reads on every turn. Use it for conventions, default formats, or anything workspace-wide.")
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
                Text("Tip: to give a single page its own rules, add a toggle block titled \u{201C}🤖 Agent instructions\u{201D} at the top of that page.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Speed vs. smarts") {
                Toggle("Quick-capture mode — skip Claude, dump transcript as a bullet", isOn: $state.quickCaptureMode)
                Text("Fastest possible capture: no tool use, no reasoning. Goes straight to the default page (or the favorite you triggered).")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Tip: ⌃⌥R clears conversation memory from anywhere, no menu bar needed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Safety") {
                Toggle("Confirmation mode — ask before every Notion write", isOn: $state.confirmationMode)
                Text("When on, every create/append shows a modal you must approve. Off by default — the \(Int(state.undoWindowSeconds))-second Undo HUD is the usual safety net.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Undo window")
                    Slider(value: $state.undoWindowSeconds, in: 2...15, step: 1) {
                        EmptyView()
                    }
                    Text("\(Int(state.undoWindowSeconds))s")
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 32, alignment: .trailing)
                }
            }
            Section("Conversation memory") {
                Text("Recent turns carry across hotkey presses. Claude decides what's relevant — age is a hint, not a cutoff. Reset from the menu bar or with ⌃⌥R.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
