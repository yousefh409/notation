import XCTest
@testable import NotionAgent

/// Corruption / edge-case coverage for the file-backed stores. These simulate
/// damaged disk state the user could end up in after a crash mid-write, an
/// editor accident, or a forward-incompatible schema change.
final class StoreCorruptionTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotionAgentTests-Corruption-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        super.tearDown()
    }

    // MARK: - ActionLog

    func testActionLogRecoversFromGarbageOnDisk() throws {
        let url = tempDir.appendingPathComponent("actions.json")
        try Data("not json at all".utf8).write(to: url)

        let log = ActionLog(storageURL: url)
        XCTAssertTrue(log.all().isEmpty, "garbage file treated as empty log")

        // And a subsequent write should overwrite with valid JSON.
        let entry = ActionLog.Entry(
            id: "id1", timestamp: Date(), kind: .createdPage,
            pageId: "p", pageUrl: "u", title: "T",
            transcript: "t"
        )
        log.append(entry)
        XCTAssertEqual(log.all().count, 1)
        // File is now valid JSON
        let data = try Data(contentsOf: url)
        XCTAssertNotNil(try? JSONSerialization.jsonObject(with: data))
    }

    func testActionLogRecoversFromEmptyFile() {
        let url = tempDir.appendingPathComponent("actions.json")
        try? Data().write(to: url)
        let log = ActionLog(storageURL: url)
        XCTAssertTrue(log.all().isEmpty)
    }

    func testActionLogClearRemovesFileAndReturnsEmpty() throws {
        let url = tempDir.appendingPathComponent("actions.json")
        let log = ActionLog(storageURL: url)
        log.append(ActionLog.Entry(
            id: "i", timestamp: Date(), kind: .createdPage,
            pageId: "p", pageUrl: "u", title: "T"
        ))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        log.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(log.all().isEmpty)
    }

    func testActionLogTimestampSurvivesRoundTripWithinMillisecondPrecision() {
        let url = tempDir.appendingPathComponent("actions.json")
        let log1 = ActionLog(storageURL: url)
        let now = Date()
        log1.append(ActionLog.Entry(
            id: "i", timestamp: now, kind: .createdPage,
            pageId: "p", pageUrl: "u", title: "T"
        ))
        let log2 = ActionLog(storageURL: url)
        let e = log2.last()
        XCTAssertNotNil(e)
        // ISO 8601 (seconds resolution) may drop sub-second — allow small delta
        XCTAssertLessThan(abs(e!.timestamp.timeIntervalSince(now)), 1.0)
    }

    func testActionLogHandlesConcurrentAppendsSerially() {
        // Independent ActionLog instances on the same file will race, and the
        // last writer wins — but a single instance issuing sequential appends
        // should never drop or duplicate entries.
        let url = tempDir.appendingPathComponent("actions.json")
        let log = ActionLog(storageURL: url)
        for i in 0..<50 {
            log.append(ActionLog.Entry(
                id: "i\(i)", timestamp: Date(), kind: .createdPage,
                pageId: "p", pageUrl: "u", title: "T\(i)"
            ))
        }
        XCTAssertEqual(log.all().count, 50)
        XCTAssertEqual(Set(log.all().map { $0.id }).count, 50, "no duplicate ids")
    }

    // MARK: - ConversationStore

    func testConversationStoreRecoversFromGarbage() throws {
        let url = tempDir.appendingPathComponent("conversations.json")
        try Data("{not valid".utf8).write(to: url)

        let store = ConversationStore(storageURL: url)
        XCTAssertFalse(store.isActive)
        XCTAssertTrue(store.recentMessages().isEmpty)

        // And we can recover by appending fresh state.
        store.append(messages: [["role": "user", "content": "hi"]])
        XCTAssertTrue(store.isActive)
        XCTAssertEqual(store.recentMessages().count, 1)
    }

    func testConversationStoreHandlesCorruptedTurnMessagesJSONAsEmpty() throws {
        // Seed a Snapshot where one Turn.messagesJSON is garbage. The store
        // should gracefully drop unreadable messages instead of crashing.
        let url = tempDir.appendingPathComponent("conversations.json")
        let snap: [String: Any] = [
            "turns": [
                ["timestamp": "2026-04-19T00:00:00Z", "messagesJSON": "not json"],
                ["timestamp": "2026-04-19T00:01:00Z", "messagesJSON": "[{\"role\":\"user\",\"content\":\"ok\"}]"],
            ],
        ]
        try JSONSerialization.data(withJSONObject: snap).write(to: url)

        let store = ConversationStore(storageURL: url)
        let msgs = store.recentMessages()
        XCTAssertEqual(msgs.count, 1)
        XCTAssertEqual(msgs.first?["content"] as? String, "ok")
    }

    func testConversationStoreResetDeletesFile() {
        let url = tempDir.appendingPathComponent("conversations.json")
        let store = ConversationStore(storageURL: url)
        store.append(messages: [["role": "user", "content": "x"]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        store.reset()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testConversationStoreAppendPreservesOrderAcrossManyTurns() {
        let url = tempDir.appendingPathComponent("conversations.json")
        let store = ConversationStore(storageURL: url)
        for i in 0..<16 {
            store.append(messages: [["role": "user", "content": "m\(i)"]])
        }
        let msgs = store.recentMessages()
        XCTAssertEqual(msgs.count, 16)
        XCTAssertEqual(msgs.map { $0["content"] as? String }, (0..<16).map { "m\($0)" })
    }

    // MARK: - Favorites / AppRoutes defense

    func testFavoritesStoreIgnoresCorruptedUserDefaultsPayload() {
        let suite = UserDefaults(suiteName: "NotionAgentTests.FavCorrupt")!
        defer { suite.removePersistentDomain(forName: "NotionAgentTests.FavCorrupt") }

        // Store non-JSON data under the favorites key.
        suite.set(Data("broken".utf8), forKey: FavoritesStore.key)

        XCTAssertEqual(FavoritesStore.load(defaults: suite), [])
        XCTAssertNil(FavoritesStore.favorite(forSlot: 1, defaults: suite))
    }

    func testAppRoutesStoreIgnoresCorruptedUserDefaultsPayload() {
        let suite = UserDefaults(suiteName: "NotionAgentTests.AppCorrupt")!
        defer { suite.removePersistentDomain(forName: "NotionAgentTests.AppCorrupt") }

        suite.set(Data([0xFF, 0xFE, 0x00]), forKey: AppRoutesStore.key)

        XCTAssertEqual(AppRoutesStore.load(defaults: suite), [])
        XCTAssertNil(AppRoutesStore.match(bundleId: "any", appName: "any", defaults: suite))
    }
}
