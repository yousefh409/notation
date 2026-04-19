import XCTest
@testable import NotionAgent

final class ConversationStoreTests: XCTestCase {

    private var tempDir: URL!
    private var storageURL: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotionAgentTests-ConvStore-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        storageURL = tempDir.appendingPathComponent("conversations.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        storageURL = nil
        super.tearDown()
    }

    private func makeStore() -> ConversationStore { ConversationStore(storageURL: storageURL) }

    private func userMessage(_ text: String) -> [String: Any] {
        ["role": "user", "content": text]
    }

    private func assistantMessage(_ text: String) -> [String: Any] {
        ["role": "assistant", "content": text]
    }

    // MARK: - Empty state

    func testFreshStoreIsNotActive() {
        let s = makeStore()
        XCTAssertFalse(s.isActive)
        XCTAssertNil(s.lastTurnAgeSeconds)
        XCTAssertTrue(s.recentMessages().isEmpty)
    }

    // MARK: - Append and read

    func testAppendSingleTurnStoresMessages() {
        let s = makeStore()
        s.append(messages: [
            userMessage("take a note"),
            assistantMessage("Done."),
        ])

        let out = s.recentMessages()
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0]["role"] as? String, "user")
        XCTAssertEqual(out[0]["content"] as? String, "take a note")
        XCTAssertEqual(out[1]["role"] as? String, "assistant")
    }

    func testAppendEmptyArrayIsNoOp() {
        let s = makeStore()
        s.append(messages: [])
        XCTAssertFalse(s.isActive)
        XCTAssertTrue(s.recentMessages().isEmpty)
    }

    func testIsActiveAfterAppend() {
        let s = makeStore()
        s.append(messages: [userMessage("hi")])
        XCTAssertTrue(s.isActive)
    }

    func testLastTurnAgeSecondsReflectsRecentAppend() {
        let s = makeStore()
        s.append(messages: [userMessage("hi")])

        let age = s.lastTurnAgeSeconds
        XCTAssertNotNil(age)
        XCTAssertLessThan(age!, 2.0, "Just appended, age should be small")
        XCTAssertGreaterThanOrEqual(age!, 0)
    }

    // MARK: - Persistence

    func testPersistsAcrossInstances() {
        do {
            let a = makeStore()
            a.append(messages: [userMessage("first"), assistantMessage("ok")])
        }
        let b = makeStore()
        XCTAssertTrue(b.isActive)
        XCTAssertEqual(b.recentMessages().count, 2)
    }

    // MARK: - Reset

    func testResetClearsStore() {
        let s = makeStore()
        s.append(messages: [userMessage("first")])
        XCTAssertTrue(s.isActive)

        s.reset()

        XCTAssertFalse(s.isActive)
        XCTAssertTrue(s.recentMessages().isEmpty)
        XCTAssertNil(s.lastTurnAgeSeconds)
    }

    // MARK: - Sliding window

    func testSlidingWindowKeepsAtMost16Turns() {
        let s = makeStore()
        // Append 20 turns, each a single user message.
        for i in 0..<20 {
            s.append(messages: [userMessage("turn \(i)")])
        }
        // recentMessages flattens all turns in the window.
        let msgs = s.recentMessages()
        XCTAssertEqual(msgs.count, 16)
        // Oldest 4 should be gone; window is turns 4..19.
        XCTAssertEqual(msgs.first?["content"] as? String, "turn 4")
        XCTAssertEqual(msgs.last?["content"] as? String, "turn 19")
    }

    func testMultipleMessagesPerTurnPreserveOrder() {
        let s = makeStore()
        s.append(messages: [
            userMessage("u1"),
            assistantMessage("a1"),
            userMessage("tool_result"),
            assistantMessage("final"),
        ])
        let out = s.recentMessages()
        XCTAssertEqual(out.count, 4)
        XCTAssertEqual(out.map { $0["content"] as? String }, ["u1", "a1", "tool_result", "final"])
    }

    func testRoundTripsNestedMessageStructure() {
        let s = makeStore()
        let nested: [String: Any] = [
            "role": "user",
            "content": [
                ["type": "text", "text": "hello"],
                ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": "XYZ"]],
            ],
        ]
        s.append(messages: [nested])

        let out = s.recentMessages()
        XCTAssertEqual(out.count, 1)
        let content = out[0]["content"] as? [[String: Any]]
        XCTAssertNotNil(content)
        XCTAssertEqual(content?.count, 2)
        XCTAssertEqual(content?[0]["type"] as? String, "text")
        XCTAssertEqual(content?[1]["type"] as? String, "image")
    }
}
