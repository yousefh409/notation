import SwiftUI

/// Settings pane for managing the 5 favorite pages bound to ⌥1…⌥5.
struct FavoritesSettings: View {
    @EnvironmentObject var state: AppState

    /// Local editable copies. Saved when the user hits "Save".
    @State private var rows: [Row] = (1...5).map { Row(slot: $0) }
    @State private var saveConfirmation: String?

    private struct Row: Identifiable {
        let id = UUID()
        let slot: Int
        var title: String = ""
        var pageLink: String = ""
        var isDaily: Bool = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hold ⌥1…⌥5 to record straight to a favorite page. Add Shift (⇧⌥1…⇧⌥5) for a dry-run preview.")
                .font(.caption).foregroundStyle(.secondary)

            ForEach($rows) { $row in
                HStack(spacing: 8) {
                    Text("⌥\(row.slot)")
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 32, alignment: .leading)
                        .foregroundStyle(.secondary)
                    TextField("Label (e.g. Daily journal)", text: $row.title)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 160)
                    TextField(row.isDaily ? "Parent page URL or ID" : "Notion page URL or ID", text: $row.pageLink)
                        .textFieldStyle(.roundedBorder)
                    NotionPagePickerButton { id, title, url in
                        row.pageLink = url.isEmpty ? id : url
                        if row.title.isEmpty { row.title = title }
                    }
                    Toggle("Daily", isOn: $row.isDaily)
                        .toggleStyle(.checkbox)
                        .help("When on, this slot writes to a dated child page (yyyy-MM-dd) under the page above, creating it once per day.")
                    Button {
                        row.title = ""
                        row.pageLink = ""
                        row.isDaily = false
                    } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Clear this slot")
                        .accessibilityLabel("Clear slot \(row.slot)")
                }
            }

            HStack {
                Button("Save favorites") { save() }
                if let msg = saveConfirmation {
                    Text(msg).font(.caption).foregroundStyle(.green)
                }
                Spacer()
                Text("Paste a page URL; the ID is extracted automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { load() }
    }

    private func load() {
        let stored = Dictionary(uniqueKeysWithValues: state.favorites.map { ($0.slot, $0) })
        rows = (1...5).map { slot in
            if let f = stored[slot] {
                return Row(slot: slot, title: f.title, pageLink: f.pageUrl ?? f.pageId, isDaily: f.isDaily)
            }
            return Row(slot: slot)
        }
    }

    private func save() {
        let list: [Favorite] = rows.compactMap { row in
            let trimmedTitle = row.title.trimmingCharacters(in: .whitespaces)
            let trimmedLink = row.pageLink.trimmingCharacters(in: .whitespaces)
            guard !trimmedLink.isEmpty else { return nil }
            let pageId = Self.extractPageId(from: trimmedLink) ?? trimmedLink
            let url = trimmedLink.lowercased().hasPrefix("http") ? trimmedLink : nil
            let title = trimmedTitle.isEmpty ? "Slot \(row.slot)" : trimmedTitle
            return Favorite(slot: row.slot, title: title, pageId: pageId, pageUrl: url, isDaily: row.isDaily)
        }
        state.saveFavorites(list)
        saveConfirmation = "Saved."
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { saveConfirmation = nil }
    }

    /// Extract a 32-char hex Notion ID from a URL or bare ID. Returns nil if none found.
    private static func extractPageId(from raw: String) -> String? {
        let cleaned = raw.replacingOccurrences(of: "-", with: "").lowercased()
        guard cleaned.count >= 32 else { return nil }
        let last32 = String(cleaned.suffix(32))
        return last32.allSatisfy({ $0.isHexDigit }) ? last32 : nil
    }
}
