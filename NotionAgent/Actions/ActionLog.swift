import Foundation

/// Persistent record of every Notion write the agent performs.
/// Backs: undo-last, history tab, retry. Stored as JSON, append-only (bounded).
final class ActionLog {

    enum Kind: String, Codable {
        case createdPage
        case appendedBlocks
        case updatedBlock
    }

    struct Entry: Codable, Identifiable {
        let id: String              // UUID
        let timestamp: Date
        let kind: Kind
        let pageId: String          // page that was created / appended to / whose block was updated
        let pageUrl: String
        let title: String           // created title OR target page title
        /// For `appendedBlocks`, the IDs of the blocks we added (so undo can delete them).
        let appendedBlockIds: [String]
        /// For `createdPage`, the original transcript/turn that triggered it (for retry).
        let transcript: String
        /// For `updatedBlock`: the block whose text we rewrote, plus the prior
        /// plain-text content so we can revert on undo.
        let updatedBlockId: String?
        let previousBlockText: String?
        let previousBlockType: String?

        init(
            id: String,
            timestamp: Date,
            kind: Kind,
            pageId: String,
            pageUrl: String,
            title: String,
            appendedBlockIds: [String] = [],
            transcript: String = "",
            updatedBlockId: String? = nil,
            previousBlockText: String? = nil,
            previousBlockType: String? = nil
        ) {
            self.id = id
            self.timestamp = timestamp
            self.kind = kind
            self.pageId = pageId
            self.pageUrl = pageUrl
            self.title = title
            self.appendedBlockIds = appendedBlockIds
            self.transcript = transcript
            self.updatedBlockId = updatedBlockId
            self.previousBlockText = previousBlockText
            self.previousBlockType = previousBlockType
        }
    }

    private let storageURL: URL
    private let maxEntries = 200

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
            try? FileManager.default.createDirectory(
                at: storageURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            return
        }
        let fm = FileManager.default
        let appSupport = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let dir = appSupport.appendingPathComponent("NotionAgent", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("actions.json")
    }

    // MARK: - API

    func append(_ entry: Entry) {
        var all = load()
        all.append(entry)
        if all.count > maxEntries { all = Array(all.suffix(maxEntries)) }
        save(all)
    }

    func all() -> [Entry] { load() }

    /// Most recent non-undone entry, if any.
    func last() -> Entry? { load().last }

    /// Remove an entry by id (used after a successful undo).
    func remove(id: String) {
        save(load().filter { $0.id != id })
    }

    func clear() {
        try? FileManager.default.removeItem(at: storageURL)
    }

    // MARK: - Persistence

    private func load() -> [Entry] {
        guard let data = try? Data(contentsOf: storageURL) else { return [] }
        return (try? JSONDecoder.iso().decode([Entry].self, from: data)) ?? []
    }

    private func save(_ entries: [Entry]) {
        guard let data = try? JSONEncoder.iso().encode(entries) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}

private extension JSONDecoder {
    static func iso() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
private extension JSONEncoder {
    static func iso() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
