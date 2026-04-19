import Foundation

/// Sliding-window conversation memory, persisted to disk as JSON.
///
/// A "turn" is one user→assistant round-trip, captured as the raw Anthropic
/// message dicts we send back next time. We keep at most `maxTurns`. There is
/// NO time-based expiry: Claude sees the window plus the age of the last turn
/// and decides for itself whether references resolve or the topic is new.
/// The user hits "Reset" to clear.
final class ConversationStore {

    // MARK: Tunables

    /// Upper bound on stored turns — purely a context-window safety backstop,
    /// not a relevance filter.
    private let maxTurns = 16

    // MARK: Storage

    private let storageURL: URL

    struct Turn: Codable {
        let timestamp: Date
        /// Serialized array of Anthropic messages for this turn.
        /// Stored as JSON string so we don't need to encode untyped `[String: Any]`.
        let messagesJSON: String
    }

    private struct Snapshot: Codable {
        var turns: [Turn]
    }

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
        self.storageURL = dir.appendingPathComponent("conversations.json")
    }

    // MARK: API

    /// Returns the flat array of Anthropic messages from the stored window.
    func recentMessages() -> [[String: Any]] {
        loadTurns().flatMap { decodeMessages($0.messagesJSON) }
    }

    /// Append a completed turn (user message + assistant reply + any tool roundtrips).
    func append(messages: [[String: Any]]) {
        guard !messages.isEmpty else { return }
        let json = (try? encodeMessages(messages)) ?? "[]"
        let turn = Turn(timestamp: Date(), messagesJSON: json)

        var snap = loadSnapshot() ?? Snapshot(turns: [])
        snap.turns.append(turn)

        if snap.turns.count > maxTurns {
            snap.turns = Array(snap.turns.suffix(maxTurns))
        }
        saveSnapshot(snap)
    }

    /// Nuke the whole conversation window.
    func reset() {
        try? FileManager.default.removeItem(at: storageURL)
    }

    var isActive: Bool { !loadTurns().isEmpty }

    var lastTurnAgeSeconds: TimeInterval? {
        loadTurns().last.map { Date().timeIntervalSince($0.timestamp) }
    }

    // MARK: Internals

    private func loadTurns() -> [Turn] {
        loadSnapshot()?.turns ?? []
    }

    private func loadSnapshot() -> Snapshot? {
        guard let data = try? Data(contentsOf: storageURL) else { return nil }
        return try? JSONDecoder.iso().decode(Snapshot.self, from: data)
    }

    private func saveSnapshot(_ snap: Snapshot) {
        guard let data = try? JSONEncoder.iso().encode(snap) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    private func encodeMessages(_ messages: [[String: Any]]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: messages, options: [])
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    private func decodeMessages(_ json: String) -> [[String: Any]] {
        guard let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr
    }
}

private extension JSONDecoder {
    static func iso() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
private extension JSONEncoder {
    static func iso() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
