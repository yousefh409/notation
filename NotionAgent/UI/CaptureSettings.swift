import SwiftUI

/// Everything about how a capture starts and where it lands: the global
/// hotkey, the five favorite slots, and per-app routing rules.
struct CaptureSettings: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GroupBox {
                    recordingControls.padding(8)
                } label: {
                    Label("Recording", systemImage: "mic")
                }

                GroupBox {
                    FavoritesSettings().padding(8)
                } label: {
                    Label("Favorites", systemImage: "star")
                }

                GroupBox {
                    RoutingSettings().padding(8)
                } label: {
                    Label("App routing", systemImage: "arrow.triangle.branch")
                }
            }
            .padding(20)
        }
    }

    private var recordingControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Push-to-talk hotkey")
                Spacer()
                HotkeyRecorder(
                    keyCode: Binding(
                        get: { UInt16(state.hotkeyKeyCode) },
                        set: { state.hotkeyKeyCode = Int($0) }
                    ),
                    flagsRaw: Binding(
                        get: { UInt(state.hotkeyFlagsRaw) },
                        set: { state.hotkeyFlagsRaw = Int($0) }
                    )
                )
                Button("Reset") { state.resetHotkeyToDefault() }
            }
            Text("Hold Shift alongside it (\(state.dryRunHotkeyDisplayName)) for a dry-run preview — the agent plans but writes nothing.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Toggle("Tap to toggle recording (instead of hold-to-talk)", isOn: $state.toggleRecording)
            Toggle("Play subtle earcons on start / stop", isOn: $state.earconsEnabled)
            Text("The hotkey needs Accessibility permission to work in other apps — see the Welcome tab.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
