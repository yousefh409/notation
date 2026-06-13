import SwiftUI

@main
struct NotionAgentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView().environmentObject(state)
        } label: {
            MenuBarIcon().environmentObject(state)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environmentObject(state)
        }
    }
}

/// The status-item icon. Lives for the whole app session, so it doubles as
/// the listener that opens the Settings window on request (e.g. first launch).
private struct MenuBarIcon: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Image(systemName: state.isRecording ? "waveform.circle.fill" : "note.text")
            .accessibilityLabel(state.isRecording ? "Notion Agent — recording" : "Notion Agent")
            .onReceive(NotificationCenter.default.publisher(for: .openSettingsRequest)) { _ in
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
    }
}
