import AppKit
import SwiftUI

/// One line of the agent's tool-call trace: an SF Symbol plus readable text.
struct ToolTraceLine: Equatable, Sendable {
    let symbol: String
    let text: String
}

/// Live, floating, non-activating panel that surfaces what the app is doing
/// *right now* across the full turn lifecycle:
///   - listening  → mic indicator + running transcript + captured-context badge
///   - processing → spinner + status text
///   - tools      → streaming list of tool calls as the agent works
///
/// Callers drive it by setting `state`. `.hidden` closes the panel.
/// The panel self-sizes to its content (fixed width, natural height) so long
/// transcripts and traces are never clipped.
@MainActor
final class LiveStatusHUDController: ObservableObject {
    static let shared = LiveStatusHUDController()

    enum Stage: Equatable {
        case hidden
        case listening(transcript: String, context: String?)
        case processing(label: String)
        case tooling(trace: [ToolTraceLine])
    }

    @Published var stage: Stage = .hidden

    private var panel: NSPanel?
    private var host: NSHostingController<AnyView>?

    static let width: CGFloat = 420

    func set(_ new: Stage) {
        stage = new
        if case .hidden = new {
            dismiss()
        } else {
            presentIfNeeded()
        }
    }

    func appendTrace(_ line: ToolTraceLine) {
        if case .tooling(let existing) = stage {
            stage = .tooling(trace: existing + [line])
        } else {
            stage = .tooling(trace: [line])
        }
        presentIfNeeded()
    }

    func updateTranscript(_ text: String, context: String?) {
        stage = .listening(transcript: text, context: context)
        presentIfNeeded()
    }

    func setProcessing(_ label: String) {
        stage = .processing(label: label)
        presentIfNeeded()
    }

    private func presentIfNeeded() {
        if panel == nil { present() }
    }

    private func present() {
        let host = NSHostingController(rootView: AnyView(LiveStatusHUDView().environmentObject(self)))
        self.host = host

        var contentRect = NSRect(x: 0, y: 0, width: Self.width, height: 80)
        if let screen = NSScreen.main {
            contentRect.origin = CGPoint(
                x: screen.visibleFrame.midX - contentRect.width / 2,
                y: screen.visibleFrame.maxY - contentRect.height - 24
            )
        }
        let p = NSPanel(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .statusBar
        p.hasShadow = true
        p.isMovable = false
        p.backgroundColor = .clear
        p.isOpaque = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentViewController = host
        p.orderFrontRegardless()
        panel = p
    }

    /// Called by the SwiftUI content whenever its natural size changes.
    /// Resizes the panel to fit, pinned to the top-center of the screen.
    func contentSizeDidChange(_ size: CGSize) {
        guard let panel, size.height > 0, size.width > 0 else { return }
        var frame = NSRect(origin: panel.frame.origin, size: size)
        if let screen = NSScreen.main {
            frame.origin = CGPoint(
                x: screen.visibleFrame.midX - size.width / 2,
                y: screen.visibleFrame.maxY - size.height - 24
            )
        }
        panel.setFrame(frame, display: true)
    }

    private func dismiss() {
        panel?.orderOut(nil)
        panel = nil
        host = nil
    }
}

private struct LiveStatusHUDView: View {
    @EnvironmentObject var controller: LiveStatusHUDController

    var body: some View {
        Group {
            switch controller.stage {
            case .hidden:
                EmptyView()
            case .listening(let transcript, let context):
                listening(transcript: transcript, context: context)
            case .processing(let label):
                processing(label: label)
            case .tooling(let trace):
                tooling(trace: trace)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: LiveStatusHUDController.width, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: HUDSizeKey.self, value: geo.size)
            }
        )
        .onPreferenceChange(HUDSizeKey.self) { size in
            Task { @MainActor in
                LiveStatusHUDController.shared.contentSizeDidChange(size)
            }
        }
    }

    private func listening(transcript: String, context: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                PulsingMic()
                Text("Listening…").font(.system(.callout, weight: .semibold))
                Spacer()
                if let context {
                    Label(context, systemImage: "macwindow")
                        .labelStyle(.titleAndIcon)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if !transcript.isEmpty {
                Text(transcript)
                    .font(.system(.body, design: .default))
                    .foregroundStyle(.primary)
                    .lineLimit(6)
            } else {
                Text(AppState.shared.toggleRecording
                     ? "Speak now — tap \(AppState.shared.hotkeyDisplayName) again to send."
                     : "Speak now — release \(AppState.shared.hotkeyDisplayName) to send.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func processing(label: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(label).font(.system(.body))
            Spacer()
        }
    }

    private func tooling(trace: [ToolTraceLine]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Thinking…").font(.system(.callout, weight: .semibold))
                Spacer()
            }
            ForEach(Array(trace.suffix(5).enumerated()), id: \.offset) { _, line in
                Label {
                    Text(line.text).lineLimit(1)
                } icon: {
                    Image(systemName: line.symbol)
                        .frame(width: 14)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// Reports the HUD content's natural size up to the controller so the panel
/// can track it.
private struct HUDSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

private struct PulsingMic: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        Image(systemName: "mic.fill")
            .foregroundStyle(.red)
            .scaleEffect(on && !reduceMotion ? 1.15 : 0.95)
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.6).repeatForever(autoreverses: true),
                value: on
            )
            .onAppear { on = true }
            .accessibilityLabel("Recording")
    }
}
