import AppKit
import SwiftUI

/// Tiny floating window that shows the last transcript editable, with a Resend
/// button. Useful when STT mishears a word and you want to fix it without
/// re-recording.
@MainActor
final class RetryWindowController {
    static let shared = RetryWindowController()

    private var window: NSWindow?

    func present(initialText: String, onSend: @escaping (String) -> Void) {
        close()

        let view = RetryView(
            initial: initialText,
            onSend: { [weak self] text in
                onSend(text)
                self?.close()
            },
            onCancel: { [weak self] in self?.close() }
        )
        let host = NSHostingController(rootView: view)
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "Retry last turn"
        w.contentViewController = host
        w.isReleasedWhenClosed = false
        w.center()
        w.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        window = w
    }

    func close() {
        window?.close()
        window = nil
    }
}

private struct RetryView: View {
    @State var text: String
    let onSend: (String) -> Void
    let onCancel: () -> Void

    init(initial: String, onSend: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        _text = State(initialValue: initial)
        self.onSend = onSend
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Edit the transcript and resend. Context from the original turn is lost; this is a text-only rerun.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(.body, design: .default))
                .frame(minHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Resend") { onSend(text) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 460, height: 220)
    }
}
