import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.openSettings) private var openSettings

    /// Rotating examples shown when the agent is idle. Serves as lightweight
    /// discovery — new users see what they can actually say.
    private static let examples: [String] = [
        "Try: \"Take a note on this page\"",
        "Try: \"Add to my reading list\"",
        "Try: \"Start a new doc called Sprint 12 retro\"",
        "Try: \"Append the selection as a quote\"",
        "Try: \"Fix that typo in the last bullet\"",
        "Try: \"Log today's workout in my journal\"",
        "Try: \"Hold ⇧⌥Space for a dry-run preview\"",
        "Tip: add a \"🤖 Agent instructions\" toggle at the top of any page for per-page rules.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: state.isRecording ? "waveform.circle.fill" : "note.text")
                    .foregroundStyle(state.isRecording ? .red : .primary)
                Text("Notion Agent").font(.headline)
                Spacer()
            }

            Divider()

            if !state.isAuthenticatedWithNotion {
                Text("Connect your Notion workspace to get started.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Settings") { openSettings() }
            } else {
                Text("Connected: \(state.workspaceName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Group {
                Text("Status").font(.caption).foregroundStyle(.secondary)
                Text(state.status).font(.system(.body, design: .monospaced))
            }

            if !state.liveTranscript.isEmpty {
                Text(state.liveTranscript)
                    .font(.callout)
                    .lineLimit(3)
                    .foregroundStyle(.blue)
            }

            if let err = state.errorMessage {
                Text(err).font(.caption).foregroundStyle(.red).lineLimit(3)
            }

            Divider()

            if state.conversationActive {
                HStack {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .foregroundStyle(.tint)
                    Text("Memory loaded — the agent can refer back to prior turns.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset") { state.resetConversation() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }

            if let summary = state.lastActionSummary {
                HStack {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button("Undo") { Task { await state.undoLast() } }
                        .buttonStyle(.borderless).font(.caption)
                    Button("Retry") { state.retryLast() }
                        .buttonStyle(.borderless).font(.caption)
                        .disabled(state.transcript.isEmpty)
                }
            }

            if !state.favorites.isEmpty {
                Divider()
                Text("Favorites").font(.caption).foregroundStyle(.secondary)
                ForEach(state.favorites.sorted(by: { $0.slot < $1.slot })) { fav in
                    HStack {
                        Text("⌥\(fav.slot)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, alignment: .leading)
                        Text(fav.title).font(.caption).lineLimit(1)
                        Spacer()
                        if let urlStr = fav.pageUrl, let url = URL(string: urlStr) {
                            Button {
                                NSWorkspace.shared.open(url)
                            } label: { Image(systemName: "arrow.up.right.square") }
                                .buttonStyle(.borderless)
                                .font(.caption)
                                .help("Open in Notion")
                        }
                    }
                }
            }

            Text("Hold ⌥Space to talk. ⇧⌥Space for a dry-run preview. ⌥1…⌥5 for favorites.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !state.isRecording, state.isAuthenticatedWithNotion {
                TimelineView(.periodic(from: .now, by: 6)) { timeline in
                    Text(Self.examples[abs(Int(timeline.date.timeIntervalSince1970 / 6)) % Self.examples.count])
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .italic()
                        .lineLimit(2)
                }
            }

            HStack {
                Button("Settings") { openSettings() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
