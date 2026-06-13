import SwiftUI

/// Browser of the ActionLog: every write the agent has performed, newest
/// first. Each row links to the Notion page and shows what was done.
struct HistorySettings: View {
    @EnvironmentObject var state: AppState
    @State private var entries: [ActionLog.Entry] = []
    @State private var confirmingClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Every Notion write the agent has made, newest first. Undo is only available for the most recent one.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { reload() }
            }

            List {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "No writes yet",
                        systemImage: "clock",
                        description: Text("Records appear here as soon as the agent creates or updates a page.")
                    )
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(entries) { entry in
                        row(for: entry)
                    }
                }
            }
            .listStyle(.plain)

            HStack {
                Spacer()
                Button("Clear History…", role: .destructive) { confirmingClear = true }
                    .disabled(entries.isEmpty)
            }
        }
        .padding(20)
        .onAppear { reload() }
        .confirmationDialog(
            "Clear all history?",
            isPresented: $confirmingClear,
            titleVisibility: .visible
        ) {
            Button("Clear History", role: .destructive) {
                state.clearActionHistory()
                reload()
            }
        } message: {
            Text("This removes the local record of past writes. Pages in Notion are not touched, but Undo will no longer be available.")
        }
    }

    private func row(for entry: ActionLog.Entry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon(for: entry.kind))
                .foregroundStyle(color(for: entry.kind))
                .accessibilityHidden(true)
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
                    .accessibilityLabel("Open \u{201C}\(entry.title)\u{201D} in Notion")
            }
        }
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
