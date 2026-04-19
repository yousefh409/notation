import AppKit
import SwiftUI

/// Live, floating, non-activating panel that surfaces what the app is doing
/// *right now* across the full turn lifecycle:
///   - listening  → mic indicator + running transcript + captured-context badge
///   - processing → spinner + status text
///   - tools      → streaming list of tool calls as the agent works
///
/// Callers drive it by setting `state`. `.hidden` closes the panel.
@MainActor
final class LiveStatusHUDController: ObservableObject {
    static let shared = LiveStatusHUDController()

    enum Stage: Equatable {
        case hidden
        case listening(transcript: String, context: String?)
        case processing(label: String)
        case tooling(trace: [String])
    }

    @Published var stage: Stage = .hidden

    private var panel: NSPanel?

    func set(_ new: Stage) {
        stage = new
        if case .hidden = new {
            dismiss()
        } else if panel == nil {
            present()
        }
    }

    func appendTrace(_ line: String) {
        if case .tooling(let existing) = stage {
            stage = .tooling(trace: existing + [line])
        } else {
            stage = .tooling(trace: [line])
        }
        if panel == nil { present() }
    }

    func updateTranscript(_ text: String, context: String?) {
        stage = .listening(transcript: text, context: context)
        if panel == nil { present() }
    }

    func setProcessing(_ label: String) {
        stage = .processing(label: label)
        if panel == nil { present() }
    }

    private func present() {
        let host = NSHostingController(rootView: LiveStatusHUDView().environmentObject(self))
        host.view.frame = NSRect(x: 0, y: 0, width: 420, height: 120)

        let p = NSPanel(
            contentRect: host.view.frame,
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

        if let screen = NSScreen.main {
            let origin = CGPoint(
                x: screen.visibleFrame.midX - host.view.frame.width / 2,
                y: screen.visibleFrame.maxY - host.view.frame.height - 24
            )
            p.setFrameOrigin(origin)
        }
        p.orderFrontRegardless()
        panel = p
    }

    private func dismiss() {
        panel?.orderOut(nil)
        panel = nil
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
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .frame(width: 420)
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
                    .lineLimit(3)
            } else {
                Text("Speak now; release ⌥Space to send.")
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

    private func tooling(trace: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Thinking…").font(.system(.callout, weight: .semibold))
                Spacer()
            }
            ForEach(Array(trace.suffix(4).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct PulsingMic: View {
    @State private var on = false
    var body: some View {
        Image(systemName: "mic.fill")
            .foregroundStyle(.red)
            .scaleEffect(on ? 1.15 : 0.9)
            .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}
