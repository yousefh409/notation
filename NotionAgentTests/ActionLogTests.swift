import XCTest
@testable import NotionAgent

final class ActionLogTests: XCTestCase {

    private var tempDir: URL!
    private var storageURL: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotionAgentTests-ActionLog-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        storageURL = tempDir.appendingPathComponent("actions.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        storageURL = nil
        super.tearDown()
    }

    private func makeLog() -> ActionLog { ActionLog(storageURL: storageURL) }

    private func makeEntry(
        kind: ActionLog.Kind = .createdPage,
        title: String = "Page",
        suffix: String = "a"
    ) -> ActionLog.Entry {
        ActionLog.Entry(
            id: UUID().uuidString,
            timestamp: Date(),
            kind: kind,
            pageId: "pid-\(suffix)",
            pageUrl: "https://notion.so/\(suffix)",
            title: title,
            appendedBlockIds: kind == .appendedBlocks ? ["b1", "b2"] : [],
            transcript: "take a note on \(title)",
            updatedBlockId: kind == .updatedBlock ? "blk-\(suffix)" : nil,
            previousBlockText: kind == .updatedBlock ? "old text" : nil,
            previousBlockType: kind == .updatedBlock ? "paragraph" : nil
        )
    }

    func testStartsEmpty() {
        let log = makeLog()
        XCTAssertTrue(log.all().isEmpty)
        XCTAssertNil(log.last())
    }

    func testAppendAndReadBack() {
        let log = makeLog()
        log.append(makeEntry(title: "Hello"))

        XCTAssertEqual(log.all().count, 1)
        XCTAssertEqual(log.last()?.title, "Hello")
    }

    func testAppendPersistsAcrossInstances() {
        let a = makeLog()
        a.append(makeEntry(title: "Persisted"))

        let b = makeLog()
        XCTAssertEqual(b.all().count, 1)
        XCTAssertEqual(b.last()?.title, "Persisted")
    }

    func testLastReturnsMostRecentlyAppended() {
        let log = makeLog()
        log.append(makeEntry(title: "first", suffix: "1"))
        log.append(makeEntry(title: "middle", suffix: "2"))
        log.append(makeEntry(title: "last", suffix: "3"))

        XCTAssertEqual(log.last()?.title, "last")
    }

    func testRemoveByIdDeletesExactlyOne() {
        let log = makeLog()
        let keep = makeEntry(title: "keep", suffix: "1")
        let drop = makeEntry(title: "drop", suffix: "2")
        log.append(keep)
        log.append(drop)

        log.remove(id: drop.id)

        let remaining = log.all()
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.title, "keep")
    }

    func testRemoveUnknownIdIsNoOp() {
        let log = makeLog()
        log.append(makeEntry(title: "still here"))
        log.remove(id: "does-not-exist")
        XCTAssertEqual(log.all().count, 1)
    }

    func testClearRemovesEverything() {
        let log = makeLog()
        log.append(makeEntry(title: "a"))
        log.append(makeEntry(title: "b"))

        log.clear()

        XCTAssertTrue(log.all().isEmpty)
    }

    func testMaxEntriesCapIs200() {
        let log = makeLog()
        for i in 0..<250 {
            log.append(makeEntry(title: "entry \(i)", suffix: "\(i)"))
        }
        let all = log.all()
        XCTAssertEqual(all.count, 200)
        // Oldest 50 should have been dropped; newest should be "entry 249".
        XCTAssertEqual(all.first?.title, "entry 50")
        XCTAssertEqual(all.last?.title, "entry 249")
    }

    func testUpdatedBlockRoundTripsPreviousSnapshot() {
        let log = makeLog()
        log.append(makeEntry(kind: .updatedBlock, title: "Edited"))

        guard let e = log.last() else { return XCTFail("no entry") }
        XCTAssertEqual(e.kind, .updatedBlock)
        XCTAssertEqual(e.updatedBlockId, "blk-a")
        XCTAssertEqual(e.previousBlockText, "old text")
        XCTAssertEqual(e.previousBlockType, "paragraph")
    }

    func testAppendedBlocksRoundTripsBlockIds() {
        let log = makeLog()
        log.append(makeEntry(kind: .appendedBlocks, title: "Added"))

        guard let e = log.last() else { return XCTFail("no entry") }
        XCTAssertEqual(e.kind, .appendedBlocks)
        XCTAssertEqual(e.appendedBlockIds, ["b1", "b2"])
    }

    func testCreatedPageHasEmptyAppendedBlocks() {
        let log = makeLog()
        log.append(makeEntry(kind: .createdPage, title: "New"))

        XCTAssertEqual(log.last()?.appendedBlockIds, [])
        XCTAssertNil(log.last()?.updatedBlockId)
    }
}
