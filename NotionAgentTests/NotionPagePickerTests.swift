import XCTest
@testable import NotionAgent

final class NotionPagePickerTests: XCTestCase {

    func testNotionURLFromDashedId() {
        let url = NotionPagePickerButton.notionURL(forPageId: "12345678-abcd-ef01-2345-67890abcdef0")
        XCTAssertEqual(url, "https://www.notion.so/12345678abcdef01234567890abcdef0")
    }

    func testNotionURLFromCompactId() {
        let url = NotionPagePickerButton.notionURL(forPageId: "12345678abcdef01234567890abcdef0")
        XCTAssertEqual(url, "https://www.notion.so/12345678abcdef01234567890abcdef0")
    }

    func testNotionURLLowercasesId() {
        let url = NotionPagePickerButton.notionURL(forPageId: "ABCDEF01-2345-6789-ABCD-EF0123456789")
        XCTAssertEqual(url, "https://www.notion.so/abcdef0123456789abcdef0123456789")
    }

    func testNotionURLRejectsGarbage() {
        XCTAssertEqual(NotionPagePickerButton.notionURL(forPageId: ""), "")
        XCTAssertEqual(NotionPagePickerButton.notionURL(forPageId: "not-a-page-id"), "")
        XCTAssertEqual(NotionPagePickerButton.notionURL(forPageId: "12345678"), "")
    }
}
