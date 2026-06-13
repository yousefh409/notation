import AppKit

extension Notification.Name {
    /// Asks the SwiftUI layer to open the Settings window (handled by the
    /// menu-bar label view, which has access to the openSettings action).
    static let openSettingsRequest = Notification.Name("openSettingsRequest")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let hasLaunchedBeforeKey = "hasLaunchedBefore"

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            AppState.shared.bootstrap()
            if Self.consumeFirstLaunch() {
                AppState.shared.settingsTab = .welcome
                // Give the menu-bar scene a beat to finish setting up before
                // asking it to open Settings.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    NSApp.activate(ignoringOtherApps: true)
                    NotificationCenter.default.post(name: .openSettingsRequest, object: nil)
                }
            }
        }
    }

    /// True exactly once per defaults domain — the first ever launch.
    static func consumeFirstLaunch(defaults: UserDefaults = .standard) -> Bool {
        guard !defaults.bool(forKey: hasLaunchedBeforeKey) else { return false }
        defaults.set(true, forKey: hasLaunchedBeforeKey)
        return true
    }
}
