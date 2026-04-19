import SwiftUI

/// Read-only browser of the ActionLog: every write the agent has performed.
/// Newest first. Each row links to the Notion page and shows what was done.
struct HistorySettings: View {
    @EnvironmentObject var state: AppState
    @State private var entries: [ActionLog.Entry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Every Notion write the agent has made, newest first. Undo is only available for the most recent one.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { reload() }
            }

            List(entries) { entry in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(for: entry.kind))
                        .foregroundStyle(color(for: entry.kind))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label(for: entry)).font(.body)
                        Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if !entry.transcript.isEmpty {
                            Text("\u{201C}\(entry.transcript)\u{201D}")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer()
                    if let url = URL(string: entry.pageUrl), !entry.pageUrl.isEmpty {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: { Image(systemName: "arrow.up.right.square") }
                            .buttonStyle(.borderless)
                            .help("Open in Notion")
                    }
                }
            }
            .listStyle(.plain)

            if entries.isEmpty {
                Text("No writes yet. Records appear here as soon as the agent creates or updates a page.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        entries = state.actionHistory().reversed()
    }

    private func label(for entry: ActionLog.Entry) -> String {
        switch entry.kind {
        case .createdPage:     return "Created \u{201C}\(entry.title)\u{201D}"
        case .appendedBlocks:  return "Appended to \u{201C}\(entry.title)\u{201D}"
        case .updatedBlock:    return "Edited block on \u{201C}\(entry.title)\u{201D}"
        }
    }

    private func icon(for kind: ActionLog.Kind) -> String {
        switch kind {
        case .createdPage:    return "doc.badge.plus"
        case .appendedBlocks: return "plus.rectangle.on.rectangle"
        case .updatedBlock:   return "pencil"
        }
    }

    private func color(for kind: ActionLog.Kind) -> Color {
        switch kind {
        case .createdPage:    return .green
        case .appendedBlocks: return .blue
        case .updatedBlock:   return .orange
        }
    }
}
