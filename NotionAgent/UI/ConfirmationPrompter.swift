import AppKit

/// Blocks the current main-actor flow with an NSAlert asking the user whether a
/// proposed write should proceed. Used when "confirmation mode" is on so mishears
/// never touch Notion without explicit approval.
@MainActor
enum ConfirmationPrompter {
    static func approve(summary: String) async -> Bool {
        await withCheckedContinuation { cont in
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "Confirm Notion write"
                alert.informativeText = summary
                alert.alertStyle = .informational
                alert.addButton(withTitle: "Write")
                alert.addButton(withTitle: "Cancel")
                NSApp.activate(ignoringOtherApps: true)
                let result = alert.runModal()
                cont.resume(returning: result == .alertFirstButtonReturn)
            }
        }
    }
}
