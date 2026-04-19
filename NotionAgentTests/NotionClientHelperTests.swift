import XCTest
@testable import NotionAgent

final class NotionClientHelperTests: XCTestCase {

    // MARK: - paragraph / heading / bullet / quote / bookmark

    func testParagraphBuildsRichTextBlock() {
        let b = NotionClient.paragraph("hello")
        XCTAssertEqual(b["object"] as? String, "block")
        XCTAssertEqual(b["type"] as? String, "paragraph")
        let payload = b["paragraph"] as? [String: Any]
        let rich = payload?["rich_text"] as? [[String: Any]]
        XCTAssertEqual(rich?.count, 1)
        XCTAssertEqual(rich?.first?["type"] as? String, "text")
        let text = rich?.first?["text"] as? [String: Any]
        XCTAssertEqual(text?["content"] as? String, "hello")
    }

    func testParagraphAllowsEmptyText() {
        let b = NotionClient.paragraph("")
        let rich = (b["paragraph"] as? [String: Any])?["rich_text"] as? [[String: Any]]
        let text = rich?.first?["text"] as? [String: Any]
        XCTAssertEqual(text?["content"] as? String, "")
    }

    func testHeadingDefaultsToLevel2() {
        let b = NotionClient.heading("Title")
        XCTAssertEqual(b["type"] as? String, "heading_2")
        XCTAssertNotNil(b["heading_2"])
    }

    func testHeadingLevel1And3() {
        XCTAssertEqual(NotionClient.heading("x", level: 1)["type"] as? String, "heading_1")
        XCTAssertEqual(NotionClient.heading("x", level: 3)["type"] as? String, "heading_3")
    }

    func testHeadingClampsLevelBelow1() {
        let b = NotionClient.heading("x", level: 0)
        XCTAssertEqual(b["type"] as? String, "heading_1")
    }

    func testHeadingClampsLevelAbove3() {
        let b = NotionClient.heading("x", level: 7)
        XCTAssertEqual(b["type"] as? String, "heading_3")
    }

    func testHeadingClampsNegativeLevel() {
        let b = NotionClient.heading("x", level: -5)
        XCTAssertEqual(b["type"] as? String, "heading_1")
    }

    func testBulletUsesBulletedListItem() {
        let b = NotionClient.bullet("item")
        XCTAssertEqual(b["type"] as? String, "bulleted_list_item")
    }

    func testQuoteUsesQuoteType() {
        let b = NotionClient.quote("someone said this")
        XCTAssertEqual(b["type"] as? String, "quote")
    }

    func testBookmarkHasURL() {
        let b = NotionClient.bookmark("https://example.com")
        XCTAssertEqual(b["type"] as? String, "bookmark")
        XCTAssertEqual(b["object"] as? String, "block")
        let bm = b["bookmark"] as? [String: Any]
        XCTAssertEqual(bm?["url"] as? String, "https://example.com")
    }

    // MARK: - plainText(fromRichText:)

    func testPlainTextReturnsEmptyForNil() {
        XCTAssertEqual(NotionClient.plainText(fromRichText: nil), "")
    }

    func testPlainTextJoinsPlainTextFields() {
        let arr: [[String: Any]] = [
            ["plain_text": "Hello, "],
            ["plain_text": "world"],
        ]
        XCTAssertEqual(NotionClient.plainText(fromRichText: arr), "Hello, world")
    }

    func testPlainTextSkipsElementsMissingPlainText() {
        let arr: [[String: Any]] = [
            ["plain_text": "a"],
            ["text": ["content": "b"]],            // no plain_text
            ["plain_text": "c"],
        ]
        XCTAssertEqual(NotionClient.plainText(fromRichText: arr), "ac")
    }

    func testPlainTextHandlesEmptyArray() {
        XCTAssertEqual(NotionClient.plainText(fromRichText: []), "")
    }

    // MARK: - flattenBlocksToText

    private func richTextBlock(type: String, text: String, extra: [String: Any] = [:]) -> [String: Any] {
        var payload: [String: Any] = [
            "rich_text": [["plain_text": text]],
        ]
        for (k, v) in extra { payload[k] = v }
        return ["type": type, type: payload]
    }

    func testFlattenParagraphOnly() {
        let out = NotionClient.flattenBlocksToText(
            [richTextBlock(type: "paragraph", text: "Hi there")],
            maxChars: 1000
        )
        XCTAssertEqual(out, "Hi there")
    }

    func testFlattenRendersAllSupportedBlockTypes() {
        let blocks: [[String: Any]] = [
            richTextBlock(type: "heading_1", text: "H1"),
            richTextBlock(type: "heading_2", text: "H2"),
            richTextBlock(type: "heading_3", text: "H3"),
            richTextBlock(type: "bulleted_list_item", text: "bul"),
            richTextBlock(type: "numbered_list_item", text: "num"),
            richTextBlock(type: "to_do", text: "open", extra: ["checked": false]),
            richTextBlock(type: "to_do", text: "done", extra: ["checked": true]),
            richTextBlock(type: "toggle", text: "tog"),
            richTextBlock(type: "quote", text: "qt"),
            richTextBlock(type: "callout", text: "co"),
            richTextBlock(type: "code", text: "print(1)"),
            ["type": "bookmark", "bookmark": ["url": "https://x.com"]],
            ["type": "divider", "divider": [:]],
        ]
        let out = NotionClient.flattenBlocksToText(blocks, maxChars: 10_000)
        XCTAssertTrue(out.contains("# H1"))
        XCTAssertTrue(out.contains("## H2"))
        XCTAssertTrue(out.contains("### H3"))
        XCTAssertTrue(out.contains("• bul"))
        XCTAssertTrue(out.contains("1. num"))
        XCTAssertTrue(out.contains("[ ] open"))
        XCTAssertTrue(out.contains("[x] done"))
        XCTAssertTrue(out.contains("▸ tog"))
        XCTAssertTrue(out.contains("> qt"))
        XCTAssertTrue(out.contains("💡 co"))
        XCTAssertTrue(out.contains("```\nprint(1)\n```"))
        XCTAssertTrue(out.contains("🔗 https://x.com"))
        XCTAssertTrue(out.contains("---"))
    }

    func testFlattenTruncatesAtMaxCharsWithEllipsis() {
        // 10 paragraphs × "XXXXXXXXXX" (10 chars) = ~110 chars with newlines
        let blocks = (0..<10).map { _ in richTextBlock(type: "paragraph", text: String(repeating: "X", count: 10)) }
        let out = NotionClient.flattenBlocksToText(blocks, maxChars: 40)
        XCTAssertTrue(out.hasSuffix("…"), "Expected terminal ellipsis, got \(out)")
        // Should have stopped well before all 10 paragraphs fit.
        let paragraphCount = out.components(separatedBy: "\n").filter { $0 == String(repeating: "X", count: 10) }.count
        XCTAssertLessThan(paragraphCount, 10)
    }

    func testFlattenSkipsEmptyRenders() {
        // A block of an unknown type with no rich_text → render returns "".
        let blocks: [[String: Any]] = [
            richTextBlock(type: "paragraph", text: "keep"),
            ["type": "weirdo_v7"],
        ]
        let out = NotionClient.flattenBlocksToText(blocks, maxChars: 1000)
        // "keep" remains; the unknown block was skipped (no trailing newline spam).
        XCTAssertEqual(out, "keep")
    }

    func testFlattenUnknownBlockTypeFallsBackToPlainText() {
        // If an unknown block DOES carry rich_text, render returns that text.
        let blocks: [[String: Any]] = [
            ["type": "future_type", "future_type": ["rich_text": [["plain_text": "future"]]]],
        ]
        let out = NotionClient.flattenBlocksToText(blocks, maxChars: 1000)
        XCTAssertEqual(out, "future")
    }

    func testFlattenBookmarkMissingURLIsBlank() {
        let blocks: [[String: Any]] = [
            ["type": "bookmark", "bookmark": [:]],
        ]
        let out = NotionClient.flattenBlocksToText(blocks, maxChars: 1000)
        XCTAssertEqual(out, "🔗 ")
    }

    func testFlattenEmptyInput() {
        XCTAssertEqual(NotionClient.flattenBlocksToText([], maxChars: 1000), "")
    }

    // MARK: - NotionError messages

    func testErrorDescriptionForNotAuthenticated() {
        let err = NotionClient.NotionError.notAuthenticated
        XCTAssertEqual(err.errorDescription, "Not signed in to Notion.")
    }

    func testErrorDescriptionForHTTP() {
        let err = NotionClient.NotionError.http(429, "rate limited")
        XCTAssertEqual(err.errorDescription, "Notion API 429: rate limited")
    }
}
