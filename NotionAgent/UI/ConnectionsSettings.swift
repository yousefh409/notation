import SwiftUI

/// Vendo-first account management. One Vendo account provides both Notion
/// access and Claude usage (billed to the Vendo balance); bring-your-own-keys
/// lives under an Advanced disclosure for people who prefer their own setup.
struct ConnectionsSettings: View {
    @EnvironmentObject var state: AppState

    @State private var pastedKey: String = ""
    @State private var balance: String?

    // Manual (BYOK) fields.
    @State private var anthropicKey: String = Keychain.get(Keychain.Key.anthropicAPIKey) ?? ""
    @State private var notionClientId: String = Keychain.get(Keychain.Key.notionClientId) ?? ""
    @State private var notionClientSecret: String = Keychain.get(Keychain.Key.notionClientSecret) ?? ""
    @State private var advancedExpanded = false
    @State private var anthropicSaved = false
    @State private var notionCredsSaved = false
    @State private var confirmingDisconnect = false

    private static let vendoHome = URL(string: "https://vendo.run")!
    private static let vendoBilling = URL(string: "https://vendo.run/billing")!

    var body: some View {
        Form {
            Section {
                vendoCard
            }
            Section("Providers") {
                notionRow
                claudeRow
            }
            Section {
                advanced
            }
        }
        .formStyle(.grouped)
        .task(id: state.vendoConnectionState) {
            balance = await state.vendoBalanceDescription()
        }
        .onAppear {
            advancedExpanded = state.credentialsMode == .manual
        }
    }

    // MARK: - Vendo card

    @ViewBuilder
    private var vendoCard: some View {
        switch Self.vendoCardDisplay(state.vendoConnectionState) {
        case .prompt(let error):
            vendoPrompt(error: error)
        case .validating:
            HStack(spacing: 10) {
                vendoTitle
                Spacer()
                ProgressView().controlSize(.small)
                Text("Checking your key…").font(.callout).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        case .connected:
            vendoConnected
        }
    }

    private var vendoTitle: some View {
        HStack(spacing: 8) {
            Image(systemName: "v.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Vendo").font(.headline)
            if state.credentialsMode == .vendo, isVendoConnected {
                activeBadge
            }
        }
    }

    private func vendoPrompt(error: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            vendoTitle
            Text("One account for everything: Notion access and Claude usage, billed from your Vendo balance. No API keys to wrangle.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                SecureField("Paste your Vendo API key", text: $pastedKey)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(connectWithPastedKey)
                Button("Connect") { connectWithPastedKey() }
                    .disabled(pastedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack(spacing: 12) {
                Button("Import from Vendo CLI") {
                    Task { await state.importVendoKeyFromCLI() }
                }
                Text("Uses the key saved by \u{201C}vendo login\u{201D}.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Link("New to Vendo?", destination: Self.vendoHome)
                    .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }

    private var vendoConnected: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                vendoTitle
                Spacer()
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            }
            HStack(spacing: 8) {
                if let balance {
                    Text("Balance: \(balance)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Link("Top up", destination: Self.vendoBilling)
                        .font(.callout)
                } else {
                    Text("Claude usage is billed to your Vendo balance.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Link("Billing", destination: Self.vendoBilling)
                        .font(.caption)
                }
                Spacer()
                Button("Disconnect…", role: .destructive) { confirmingDisconnect = true }
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog(
            "Disconnect Vendo?",
            isPresented: $confirmingDisconnect,
            titleVisibility: .visible
        ) {
            Button("Disconnect", role: .destructive) { state.disconnectVendo() }
        } message: {
            Text("This removes the saved Vendo key and managed Notion access from this Mac. Your Vendo account itself is untouched.")
        }
    }

    private var activeBadge: some View {
        Text("Active")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.15), in: Capsule())
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("Active credential source")
    }

    private var isVendoConnected: Bool {
        if case .connected = state.vendoConnectionState { return true }
        if case .awaitingNotion = state.vendoConnectionState { return true }
        return false
    }

    private func connectWithPastedKey() {
        let key = pastedKey
        Task { await state.connectVendo(key: key) }
    }

    // MARK: - Provider rows

    @ViewBuilder
    private var notionRow: some View {
        let display = Self.notionRowDisplay(
            mode: state.credentialsMode,
            vendo: state.vendoConnectionState,
            notionAuthed: state.isAuthenticatedWithNotion
        )
        HStack(spacing: 10) {
            Image(systemName: "n.square.fill")
                .font(.title2)
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Notion").font(.body.weight(.medium))
                Text(notionSubtitle(for: display))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // A failed/timed-out browser connect surfaces here so the
                // Vendo card stays connected and Connect remains for retry.
                if state.credentialsMode == .vendo, let connectError = state.notionConnectError {
                    Text(connectError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            switch display {
            case .connectVendoFirst:
                EmptyView()
            case .connectAvailable:
                Button("Connect") { state.startNotionConnect() }
            case .waitingForBrowser:
                ProgressView().controlSize(.small)
                Button("Cancel") { state.cancelNotionConnect() }
            case .connected, .manual(connected: true):
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Notion connected")
            case .manual(connected: false):
                EmptyView()
            }
        }
        .padding(.vertical, 2)
    }

    private func notionSubtitle(for display: NotionRowDisplay) -> String {
        switch display {
        case .connectVendoFirst:
            return "Connect Vendo above, or bring your own integration below."
        case .connectAvailable:
            return "One click — sign in through Vendo, no integration setup."
        case .waitingForBrowser:
            return "Finish signing in from your browser. This can take a minute."
        case .connected(let workspace):
            if let workspace, !workspace.isEmpty { return "Connected to \(workspace)" }
            return "Connected"
        case .manual(connected: true):
            return state.workspaceName.isEmpty
                ? "Connected with your own integration"
                : "Connected to \(state.workspaceName) with your own integration"
        case .manual(connected: false):
            return "Sign in with your own integration under Advanced below."
        }
    }

    private var claudeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle")
                .font(.title2)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Claude").font(.body.weight(.medium))
                Text(claudeSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if state.credentialsMode == .vendo {
                Text("Included with Vendo")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            } else if !anthropicKey.isEmpty {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel("Claude key saved")
            }
        }
        .padding(.vertical, 2)
    }

    private var claudeSubtitle: String {
        if state.credentialsMode == .vendo {
            return "Billed to your Vendo balance — no Anthropic key needed."
        }
        return anthropicKey.isEmpty
            ? "Add your Anthropic API key under Advanced below."
            : "Using your own Anthropic API key."
    }

    // MARK: - Advanced (BYOK)

    private var advanced: some View {
        DisclosureGroup(isExpanded: $advancedExpanded) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Use your own Anthropic key and Notion integration instead of Vendo. Saving keys here switches the app to manual mode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Anthropic").font(.subheadline.weight(.semibold))
                    HStack {
                        SecureField("API key (sk-ant-…)", text: $anthropicKey)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(saveAnthropicKey)
                        Button("Save key") { saveAnthropicKey() }
                        if anthropicSaved {
                            Text("Saved.").font(.caption).foregroundStyle(.green)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Notion integration (public OAuth)").font(.subheadline.weight(.semibold))
                    Text("Register a public integration at notion.so/my-integrations, then paste its credentials here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Client ID", text: $notionClientId)
                        .textFieldStyle(.roundedBorder)
                    SecureField("Client secret", text: $notionClientSecret)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Text("Redirect URI:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("http://localhost:\(state.redirectPort)/callback")
                            .textSelection(.enabled)
                            .font(.system(.caption, design: .monospaced))
                    }
                    HStack {
                        Button("Save credentials") { saveNotionCredentials() }
                        if notionCredsSaved {
                            Text("Saved.").font(.caption).foregroundStyle(.green)
                        }
                        Spacer()
                        if state.credentialsMode == .manual, state.isAuthenticatedWithNotion {
                            Button("Sign out") { state.signOutOfNotion() }
                        } else {
                            Button("Sign in to Notion") {
                                state.activateManualMode()
                                state.signInToNotion()
                            }
                            .disabled(notionClientId.isEmpty || notionClientSecret.isEmpty)
                        }
                    }
                }

                if state.credentialsMode == .manual, Keychain.get(Keychain.Key.vendoAPIKey) != nil {
                    Button("Use Vendo instead") { state.activateVendoMode() }
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 8) {
                Text("Advanced: bring your own keys")
                if state.credentialsMode == .manual {
                    activeBadge
                }
            }
        }
    }

    private func saveAnthropicKey() {
        let trimmed = anthropicKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(trimmed.isEmpty ? nil : trimmed, for: Keychain.Key.anthropicAPIKey)
        state.activateManualMode()
        flashAnthropicSaved()
    }

    private func saveNotionCredentials() {
        Keychain.set(notionClientId.isEmpty ? nil : notionClientId, for: Keychain.Key.notionClientId)
        Keychain.set(notionClientSecret.isEmpty ? nil : notionClientSecret, for: Keychain.Key.notionClientSecret)
        notionCredsSaved = true
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            notionCredsSaved = false
        }
    }

    private func flashAnthropicSaved() {
        anthropicSaved = true
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            anthropicSaved = false
        }
    }

    // MARK: - Display logic (testable)

    enum VendoCardDisplay: Equatable {
        case prompt(error: String?)
        case validating
        case connected
    }

    enum NotionRowDisplay: Equatable {
        case connectVendoFirst
        case connectAvailable
        case waitingForBrowser
        case connected(workspace: String?)
        case manual(connected: Bool)
    }

    /// Which face the Vendo card shows for a given connection state.
    static func vendoCardDisplay(_ vendo: VendoConnectionState) -> VendoCardDisplay {
        switch vendo {
        case .notConnected: return .prompt(error: nil)
        case .error(let message): return .prompt(error: message)
        case .validating: return .validating
        case .awaitingNotion, .connected: return .connected
        }
    }

    /// What the Notion provider row shows for a given mode + Vendo state.
    static func notionRowDisplay(
        mode: CredentialsMode,
        vendo: VendoConnectionState,
        notionAuthed: Bool
    ) -> NotionRowDisplay {
        switch (mode, vendo) {
        case (.vendo, .awaitingNotion):
            return .waitingForBrowser
        case (.vendo, .connected(let workspace)):
            return notionAuthed ? .connected(workspace: workspace) : .connectAvailable
        case (.vendo, _):
            return .connectVendoFirst
        case (.manual, _):
            return .manual(connected: notionAuthed)
        }
    }
}
