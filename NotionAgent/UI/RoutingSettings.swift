import SwiftUI

/// Settings pane for per-app routing rules. Rules match against bundle ID or
/// app name (case-insensitive substring). First match wins.
struct RoutingSettings: View {
    @EnvironmentObject var state: AppState

    @State private var rules: [AppRouteRule] = []
    @State private var saveConfirmation: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Route notes to different pages based on which app is frontmost. First rule whose pattern appears in the app's bundle ID or name wins.")
                .font(.caption).foregroundStyle(.secondary)

            List {
                ForEach($rules) { $rule in
                    HStack(spacing: 8) {
                        TextField("Slack", text: $rule.pattern)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 120)
                            .help("Substring of bundle ID (e.g. com.tinyspeck) or app name (e.g. Slack)")
                        TextField("Label", text: $rule.title)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 140)
                        TextField("Notion page URL or ID", text: Binding(
                            get: { rule.pageUrl ?? rule.pageId },
                            set: { newVal in
                                let trimmed = newVal.trimmingCharacters(in: .whitespaces)
                                rule.pageId = Self.extractPageId(from: trimmed) ?? trimmed
                                rule.pageUrl = trimmed.lowercased().hasPrefix("http") ? trimmed : nil
                            }
                        ))
                            .textFieldStyle(.roundedBorder)
                        NotionPagePickerButton { id, title, url in
                            rule.pageId = id
                            rule.pageUrl = url.isEmpty ? nil : url
                            if rule.title.isEmpty { rule.title = title }
                        }
                    }
                }
                .onDelete { offsets in rules.remove(atOffsets: offsets) }
            }
            .frame(minHeight: 180)

            HStack {
                Button { rules.append(AppRouteRule(pattern: "", title: "", pageId: "")) } label: {
                    Label("Add rule", systemImage: "plus")
                }
                Spacer()
                if let msg = saveConfirmation {
                    Text(msg).font(.caption).foregroundStyle(.green)
                }
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }

            Text("Tip: a favorite hotkey (⌥1…⌥5) always overrides a routing rule.")
                .font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .onAppear { rules = state.appRoutes }
    }

    private func save() {
        let cleaned = rules.filter {
            !$0.pattern.trimmingCharacters(in: .whitespaces).isEmpty &&
            !$0.pageId.trimmingCharacters(in: .whitespaces).isEmpty
        }
        state.saveAppRoutes(cleaned)
        rules = cleaned
        saveConfirmation = "Saved."
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { saveConfirmation = nil }
    }

    private static func extractPageId(from raw: String) -> String? {
        let cleaned = raw.replacingOccurrences(of: "-", with: "").lowercased()
        guard cleaned.count >= 32 else { return nil }
        let last32 = String(cleaned.suffix(32))
        return last32.allSatisfy({ $0.isHexDigit }) ? last32 : nil
    }
}
