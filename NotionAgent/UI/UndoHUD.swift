import AppKit
import SwiftUI

/// Floating, non-activating panel shown briefly after a write. Lets the user
/// reverse the last action with a single click before it "sticks."
@MainActor
final class UndoHUDController {
    static let shared = UndoHUDController()

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    /// Show the HUD for `seconds`. `onUndo` fires if the user clicks Undo.
    func present(label: String, seconds: TimeInterval = 5, onUndo: @escaping () -> Void) {
        dismiss()

        let view = UndoHUDView(
            label: label,
            totalSeconds: seconds,
            onUndo: { [weak self] in
                onUndo()
                self?.dismiss()
            },
            onDismiss: { [weak self] in self?.dismiss() }
        )

        let host = NSHostingController(rootView: view)
        host.view.frame = NSRect(x: 0, y: 0, width: 360, height: 68)

        let style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
        let p = NSPanel(
            contentRect: host.view.frame,
            styleMask: style,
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

        dismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.dismiss() }
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct UndoHUDView: View {
    let label: String
    let totalSeconds: TimeInterval
    let onUndo: () -> Void
    let onDismiss: () -> Void

    @State private var remaining: TimeInterval

    init(label: String, totalSeconds: TimeInterval, onUndo: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.label = label
        self.totalSeconds = totalSeconds
        self.onUndo = onUndo
        self.onDismiss = onDismiss
        _remaining = State(initialValue: totalSeconds)
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.system(size: 18))
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(.body, weight: .medium))
                    .lineLimit(1)
                Text("Undo within \(Int(ceil(remaining)))s")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: onUndo) {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            // Esc dismisses the HUD without undoing; the action stays put.
            Button("Dismiss", action: onDismiss)
                .keyboardShortcut(.cancelAction)
                .hidden()
                .frame(width: 0)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.accentColor.opacity(0.7))
                    .frame(width: geo.size.width * max(0, remaining / totalSeconds), height: 2)
            }
            .frame(height: 2)
        }
        // Clip after the progress overlay so the bar follows the card's
        // rounded corners; the stroke goes on last so it stays crisp.
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .onAppear { tick() }
    }

    private func tick() {
        Task { @MainActor in
            while remaining > 0 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                remaining = max(0, remaining - 0.1)
            }
        }
    }
}
