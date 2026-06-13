import SwiftUI
import AVFoundation
import Speech
import ApplicationServices

/// Pure step-completion logic for the Welcome checklist, kept free of
/// system-framework calls so it is unit-testable.
enum OnboardingLogic {
    /// Step 1: an account that can reach Claude. Vendo mode needs a connected
    /// (or Notion-pending) Vendo key; manual mode needs an Anthropic API key.
    static func accountReady(
        mode: CredentialsMode,
        vendoState: VendoConnectionState,
        hasAnthropicKey: Bool
    ) -> Bool {
        switch mode {
        case .vendo:
            switch vendoState {
            case .connected, .awaitingNotion: return true
            case .notConnected, .validating, .error: return false
            }
        case .manual:
            return hasAnthropicKey
        }
    }

    /// The connectivity test needs the account, Notion, and a target page.
    static func canRunTestWrite(
        accountReady: Bool,
        notionConnected: Bool,
        defaultPageSet: Bool
    ) -> Bool {
        accountReady && notionConnected && defaultPageSet
    }

    /// Progress over the verifiable steps; nil entries (can't be checked
    /// programmatically, e.g. Automation) are excluded from the total.
    static func progress(_ steps: [Bool?]) -> (done: Int, total: Int) {
        let verifiable = steps.compactMap { $0 }
        return (verifiable.filter { $0 }.count, verifiable.count)
    }
}

/// First-run checklist: account, Notion, default page, and the four system
/// permissions. Every step has an action button; status refreshes live so a
/// user who grants a permission in System Settings sees the checkmark flip.
struct WelcomeSettings: View {
    @EnvironmentObject var state: AppState

    @State private var hasAnthropicKey = Keychain.get(Keychain.Key.anthropicAPIKey)?.isEmpty == false
    @State private var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var speechStatus = SFSpeechRecognizer.authorizationStatus()
    @State private var accessibilityTrusted = AXIsProcessTrusted()

    @State private var testBusy = false
    @State private var testResult: String?
    @State private var testTone: TestTone = .success

    private enum TestTone { case success, warning, error }

    private let refreshTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header

                step(
                    done: accountDone,
                    title: "Connect your account",
                    detail: "Vendo gives you Notion and Claude in one go — no API keys. Prefer your own keys? They're under Connections → Advanced.",
                    action: ("Open Connections", { state.settingsTab = .connections })
                )
                step(
                    done: state.isAuthenticatedWithNotion,
                    title: "Connect Notion",
                    detail: "Link the workspace your notes should land in.",
                    action: ("Open Connections", { state.settingsTab = .connections })
                )
                step(
                    done: !state.defaultParentPageId.isEmpty,
                    title: "Choose a default page",
                    detail: "Where new notes go unless you route them elsewhere.",
                    action: ("Open Agent", { state.settingsTab = .agent })
                )
                step(
                    done: micStatus == .authorized,
                    title: "Allow Microphone",
                    detail: "So the app can hear you while the talk key is held.",
                    action: ("Allow", requestMicrophone)
                )
                step(
                    done: speechStatus == .authorized,
                    title: "Allow Speech Recognition",
                    detail: "On-device transcription — no audio leaves your Mac.",
                    action: ("Allow", requestSpeech)
                )
                step(
                    done: accessibilityTrusted,
                    title: "Allow Accessibility",
                    detail: "Required for the global hotkey to work in other apps. Turn on Notion Agent in the list.",
                    action: ("Open Settings", { openPrivacyPane("Privacy_Accessibility") })
                )
                step(
                    done: nil,
                    title: "Allow Automation",
                    detail: "Lets the agent read the frontmost browser tab for context. macOS asks per app the first time — just approve the prompt.",
                    action: ("Open Settings", { openPrivacyPane("Privacy_Automation") })
                )

                Text("Optional: grant Screen Recording so the agent can see the focused window (diagrams, layouts). Sent to Claude as vision input, never stored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().padding(.vertical, 2)

                testSection
            }
            .padding(20)
        }
        .onAppear { refresh() }
        .onReceive(refreshTimer) { _ in refresh() }
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Welcome to Notion Agent").font(.title3.bold())
            let progress = OnboardingLogic.progress(stepStates)
            Text(progress.done == progress.total
                 ? "All set — hold \(state.hotkeyDisplayName) anywhere and start talking."
                 : "\(progress.done) of \(progress.total) steps done. Finish the rest to unlock everything.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var accountDone: Bool {
        OnboardingLogic.accountReady(
            mode: state.credentialsMode,
            vendoState: state.vendoConnectionState,
            hasAnthropicKey: hasAnthropicKey
        )
    }

    private var stepStates: [Bool?] {
        [
            accountDone,
            state.isAuthenticatedWithNotion,
            !state.defaultParentPageId.isEmpty,
            micStatus == .authorized,
            speechStatus == .authorized,
            accessibilityTrusted,
            nil, // Automation can't be verified without firing the prompt.
        ]
    }

    @ViewBuilder
    private func step(
        done: Bool?,
        title: String,
        detail: String,
        action: (label: String, handler: () -> Void)?
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: stepSymbol(done))
                .foregroundStyle(done == true ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .font(.title3)
                .accessibilityLabel(done == true ? "Done" : "Not done yet")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(done == true ? .regular : .semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if done != true, let action {
                Button(action.label) { action.handler() }
            }
        }
    }

    private func stepSymbol(_ done: Bool?) -> String {
        switch done {
        case true: return "checkmark.circle.fill"
        case false: return "circle"
        default: return "questionmark.circle"
        }
    }

    private var testSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Verify it works").font(.headline)
            Text("Creates a tiny test page under your default page, opens it, then archives it again.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("Run test write") { runTest() }
                    .disabled(testBusy || !canTest)
                if testBusy { ProgressView().controlSize(.small) }
                Spacer()
            }
            if let testResult {
                Text(testResult)
                    .font(.caption)
                    .foregroundStyle(toneColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var toneColor: Color {
        switch testTone {
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }

    private var canTest: Bool {
        OnboardingLogic.canRunTestWrite(
            accountReady: accountDone,
            notionConnected: state.isAuthenticatedWithNotion,
            defaultPageSet: !state.defaultParentPageId.isEmpty
        )
    }

    // MARK: - Actions

    private func refresh() {
        hasAnthropicKey = Keychain.get(Keychain.Key.anthropicAPIKey)?.isEmpty == false
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        speechStatus = SFSpeechRecognizer.authorizationStatus()
        accessibilityTrusted = AXIsProcessTrusted()
    }

    private func requestMicrophone() {
        if micStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { refresh() }
            }
        } else {
            openPrivacyPane("Privacy_Microphone")
        }
    }

    private func requestSpeech() {
        if speechStatus == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { _ in
                DispatchQueue.main.async { refresh() }
            }
        } else {
            openPrivacyPane("Privacy_SpeechRecognition")
        }
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func runTest() {
        testBusy = true
        testResult = nil
        Task {
            do {
                let client = NotionClient()
                guard let parent = NotionClient.normalizePageId(state.defaultParentPageId) else {
                    throw NSError(domain: "Test", code: 0, userInfo: [NSLocalizedDescriptionKey: "The default page ID looks invalid — re-pick it in the Agent tab."])
                }
                let stamp = ISO8601DateFormatter().string(from: Date())
                let title = "Notion Agent Test — \(stamp)"
                let (id, url) = try await client.createPage(
                    parentId: parent,
                    parentIsDatabase: false,
                    title: title,
                    childBlocks: [NotionClient.paragraph("If you can read this, the connection works. Safe to delete.")]
                )
                await MainActor.run {
                    testResult = "Created the test page — opening it…"
                    testTone = .success
                    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                }
                // Clean up after a moment so the workspace isn't littered with tests.
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                do {
                    try await client.archivePage(id: id)
                    await MainActor.run {
                        testBusy = false
                        testResult = "Success — test page created and archived. You're good to go."
                        testTone = .success
                    }
                } catch {
                    await MainActor.run {
                        testBusy = false
                        testResult = "The write works, but archiving the test page failed (\(error.localizedDescription)). Delete \u{201C}\(title)\u{201D} in Notion when convenient."
                        testTone = .warning
                    }
                }
            } catch {
                await MainActor.run {
                    testBusy = false
                    testResult = "Failed: \(error.localizedDescription)"
                    testTone = .error
                }
            }
        }
    }
}
