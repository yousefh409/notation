import SwiftUI
import AVFoundation
import Speech

/// First-run checklist and connectivity test. Shown as a tab in Settings.
/// Auto-refreshes on appear so a user who grants a permission in System Settings
/// sees the checkmark update as soon as they come back.
struct GettingStartedSettings: View {
    @EnvironmentObject var state: AppState

    @State private var hasAnthropicKey: Bool = Keychain.get(Keychain.Key.anthropicAPIKey)?.isEmpty == false
    @State private var micStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var speechStatus: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus()

    @State private var testBusy = false
    @State private var testResult: String?
    @State private var testIsError = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Let's get set up").font(.title3.bold())
                Text("Complete each step to unlock the full experience.")
                    .font(.caption).foregroundStyle(.secondary)

                step(
                    done: hasAnthropicKey,
                    title: "1. Add your Anthropic API key",
                    detail: "Used to talk to Claude. The key stays in your keychain. See the Accounts tab.",
                    action: nil
                )
                step(
                    done: state.isAuthenticatedWithNotion,
                    title: "2. Connect Notion",
                    detail: "Sign in to your workspace via OAuth. Accounts tab.",
                    action: nil
                )
                step(
                    done: !state.defaultParentPageId.isEmpty,
                    title: "3. Pick a default parent page",
                    detail: "Where new notes land unless you route them elsewhere. Agent tab.",
                    action: nil
                )
                step(
                    done: micStatus == .authorized,
                    title: "4. Grant Microphone",
                    detail: "Needed to hear you while push-to-talk is held.",
                    action: ("Open", openMic)
                )
                step(
                    done: speechStatus == .authorized,
                    title: "5. Grant Speech Recognition",
                    detail: "On-device transcription. No audio leaves your Mac.",
                    action: ("Open", openSpeech)
                )

                Divider().padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Verify it works").font(.headline)
                    Text("Creates a tiny test page under your default parent, then offers to undo it.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Run test write") { runTest() }
                            .disabled(testBusy || !canTest)
                        if testBusy { ProgressView().controlSize(.small) }
                        Spacer()
                    }
                    if let r = testResult {
                        Text(r).font(.caption).foregroundStyle(testIsError ? .red : .green).lineLimit(3)
                    }
                }
                Spacer()
            }
            .padding(4)
        }
        .onAppear { refresh() }
    }

    private var canTest: Bool {
        hasAnthropicKey && state.isAuthenticatedWithNotion && !state.defaultParentPageId.isEmpty
    }

    @ViewBuilder
    private func step(done: Bool, title: String, detail: String, action: (label: String, handler: () -> Void)?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? .green : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(done ? .regular : .semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !done, let action {
                Button(action.label) { action.handler() }
            }
        }
    }

    private func refresh() {
        hasAnthropicKey = Keychain.get(Keychain.Key.anthropicAPIKey)?.isEmpty == false
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        speechStatus = SFSpeechRecognizer.authorizationStatus()
    }

    private func openMic() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            DispatchQueue.main.async { refresh() }
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    private func openSpeech() {
        SFSpeechRecognizer.requestAuthorization { _ in
            DispatchQueue.main.async { refresh() }
        }
    }

    private func runTest() {
        testBusy = true
        testResult = nil
        testIsError = false
        Task {
            do {
                let client = NotionClient()
                guard let parent = NotionClient.normalizePageId(state.defaultParentPageId) else {
                    throw NSError(domain: "Test", code: 0, userInfo: [NSLocalizedDescriptionKey: "Default parent page ID is invalid."])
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
                    testBusy = false
                    testResult = "Created test page — opening…"
                    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                }
                // Clean up after a moment so the user's workspace isn't littered with tests.
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                try? await client.archivePage(id: id)
                await MainActor.run {
                    testResult = "Success — test page created and archived. You're good to go."
                }
            } catch {
                await MainActor.run {
                    testBusy = false
                    testResult = "Failed: \(error.localizedDescription)"
                    testIsError = true
                }
            }
        }
    }
}
