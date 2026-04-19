import XCTest
@testable import NotionAgent

final class NotionClientNormalizePageIdTests: XCTestCase {

    func testBareDashedUUIDPassesThroughLowercased() {
        let dashed = "12345678-ABCD-1234-abcd-1234567890AB"
        let out = NotionClient.normalizePageId(dashed)
        XCTAssertEqual(out, "12345678-abcd-1234-abcd-1234567890ab")
    }

    func testBareUndashed32HexIsNormalizedToDashedForm() {
        let flat = "12345678abcd1234abcd1234567890ab"
        let out = NotionClient.normalizePageId(flat)
        XCTAssertEqual(out, "12345678-abcd-1234-abcd-1234567890ab")
    }

    func testExtractsIdFromNotionPageURLTrailingSlug() {
        let url = "https://www.notion.so/workspace/Some-Page-Title-12345678abcd1234abcd1234567890ab"
        let out = NotionClient.normalizePageId(url)
        XCTAssertEqual(out, "12345678-abcd-1234-abcd-1234567890ab")
    }

    func testExtractsIdFromNotionURLWithDashedUUID() {
        let url = "https://notion.so/My-Page-12345678-abcd-1234-abcd-1234567890ab?pvs=4"
        let out = NotionClient.normalizePageId(url)
        XCTAssertEqual(out, "12345678-abcd-1234-abcd-1234567890ab")
    }

    func testWhenURLContainsMultipleHexStringsUsesTheLast() {
        // First looks like a 32-hex chunk, second is the real page id.
        let url = "https://notion.so/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/Title-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
        let out = NotionClient.normalizePageId(url)
        XCTAssertEqual(out, "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")
    }

    func testTrimsSurroundingWhitespace() {
        let input = "   12345678abcd1234abcd1234567890ab  \n"
        let out = NotionClient.normalizePageId(input)
        XCTAssertEqual(out, "12345678-abcd-1234-abcd-1234567890ab")
    }

    func testReturnsNilForEmptyString() {
        XCTAssertNil(NotionClient.normalizePageId(""))
    }

    func testReturnsNilWhenNoHexIsPresent() {
        XCTAssertNil(NotionClient.normalizePageId("not-a-page-id-at-all"))
    }

    func testReturnsNilForTooShortHex() {
        XCTAssertNil(NotionClient.normalizePageId("12345678"))
    }

    func testReturnsNilForNonHexCharactersInSameLength() {
        // 32 chars but contains 'z' — should not match the [0-9a-fA-F] class.
        XCTAssertNil(NotionClient.normalizePageId("zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz"))
    }

    func testPreservesIdWhenIdIsLastSegmentAfterQuery() {
        let url = "https://www.notion.so/Some-12345678abcd1234abcd1234567890ab?pvs=4&foo=bar"
        let out = NotionClient.normalizePageId(url)
        XCTAssertEqual(out, "12345678-abcd-1234-abcd-1234567890ab")
    }
}
