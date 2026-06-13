import SwiftUI

/// A compact "Browse…" button that presents a popover for searching the
/// user's Notion workspace. Once a page is selected, `onPick` is called with
/// the normalized ID, the page title, and the page URL.
struct NotionPagePickerButton: View {
    /// Called when the user selects a page.
    var onPick: (_ pageId: String, _ title: String, _ url: String) -> Void
    var label: String = "Browse…"

    @State private var isPresented = false

    /// Canonical Notion URL for a page ID. The search endpoint doesn't return
    /// URLs, so they are derived — notion.so resolves /{32-hex} to the page.
    static func notionURL(forPageId id: String) -> String {
        let compact = id.replacingOccurrences(of: "-", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard compact.count == 32, compact.allSatisfy({ $0.isHexDigit }) else { return "" }
        return "https://www.notion.so/\(compact.lowercased())"
    }

    var body: some View {
        Button(label) { isPresented.toggle() }
            .buttonStyle(.bordered)
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                NotionPagePickerPopover { id, title, url in
                    onPick(id, title, url)
                    isPresented = false
                }
                .frame(width: 360, height: 300)
            }
    }
}

private struct NotionPagePickerPopover: View {
    var onSelect: (_ pageId: String, _ title: String, _ url: String) -> Void

    @State private var query: String = ""
    @State private var results: [Row] = []
    @State private var loading: Bool = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    private let client = NotionClient()

    private struct Row: Identifiable, Equatable {
        let id: String     // normalized page id
        let title: String
        let url: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search pages…", text: $query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { runSearch(immediate: true) }
                .onChange(of: query) { _, _ in runSearch() }

            if loading {
                ProgressView().progressViewStyle(.circular).controlSize(.small)
            }

            if let err = errorMessage {
                Text(err).font(.caption).foregroundStyle(.red).lineLimit(2)
            }

            List(results) { row in
                Button {
                    onSelect(row.id, row.title, row.url)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title.isEmpty ? "(untitled)" : row.title).font(.body)
                        if !row.url.isEmpty {
                            Text(row.url)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
        .padding(12)
        .onAppear { loadRecent() }
    }

    private func runSearch(immediate: Bool = false) {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            loadRecent()
            return
        }
        loading = true
        errorMessage = nil
        searchTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { return }
            }
            do {
                let hits = try await client.searchPages(query: text, limit: 12)
                if Task.isCancelled { return }
                await MainActor.run {
                    results = hits.map {
                        let normalized = NotionClient.normalizePageId($0.id) ?? $0.id
                        return Row(
                            id: normalized,
                            title: $0.title,
                            url: NotionPagePickerButton.notionURL(forPageId: normalized)
                        )
                    }
                    loading = false
                }
            } catch {
                if Task.isCancelled { return }
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    loading = false
                }
            }
        }
    }

    private func loadRecent() {
        loading = true
        errorMessage = nil
        Task {
            do {
                let recent = try await client.listRecentPages(limit: 15)
                await MainActor.run {
                    results = recent.map {
                        let normalized = NotionClient.normalizePageId($0.id) ?? $0.id
                        return Row(id: normalized, title: $0.title, url: $0.url)
                    }
                    loading = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = error.localizedDescription
                    loading = false
                }
            }
        }
    }
}
