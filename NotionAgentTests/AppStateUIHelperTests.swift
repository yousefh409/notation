import XCTest
import AppKit
@testable import NotionAgent

final class AppStateUIHelperTests: XCTestCase {

    // MARK: - Tool trace lines (SF Symbols, no emoji)

    func testTraceLineSearchUsesQueryAndSymbol() {
        let line = AppState.traceLine(name: "search_pages", input: ["query": "groceries"])
        XCTAssertEqual(line.symbol, "magnifyingglass")
        XCTAssertTrue(line.text.contains("groceries"))
    }

    func testTraceLineCreateUsesTitle() {
        let line = AppState.traceLine(name: "create_page", input: ["title": "Sprint 12"])
        XCTAssertEqual(line.symbol, "doc.badge.plus")
        XCTAssertTrue(line.text.contains("Sprint 12"))
    }

    func testTraceLineUnknownToolFallsBack() {
        let line = AppState.traceLine(name: "mystery_tool", input: [:])
        XCTAssertEqual(line.symbol, "wrench.and.screwdriver")
        XCTAssertEqual(line.text, "mystery_tool")
    }

    func testTraceLinesContainNoEmoji() {
        let tools = ["search_pages", "list_recent_pages", "read_page", "create_page", "append_blocks", "update_block", "other"]
        for tool in tools {
            let line = AppState.traceLine(name: tool, input: [:])
            let hasEmoji = line.text.unicodeScalars.contains { $0.properties.isEmojiPresentation }
            XCTAssertFalse(hasEmoji, "\(tool) trace text should not contain emoji: \(line.text)")
        }
    }

    func testTraceLineMissingInputDoesNotCrash() {
        let line = AppState.traceLine(name: "search_pages", input: [:])
        XCTAssertEqual(line.symbol, "magnifyingglass")
    }

    // MARK: - Hotkey display names

    func testDefaultHotkeyDescriptionIsOptionSpace() {
        let name = AppState.hotkeyDescription(
            keyCode: 49,
            flagsRaw: Int(NSEvent.ModifierFlags.option.rawValue)
        )
        XCTAssertEqual(name, "⌥Space")
    }

    func testDryRunDescriptionAddsShift() {
        let name = AppState.dryRunHotkeyDescription(
            keyCode: 49,
            flagsRaw: Int(NSEvent.ModifierFlags.option.rawValue)
        )
        XCTAssertTrue(name.contains("⇧"))
        XCTAssertTrue(name.contains("⌥"))
        XCTAssertTrue(name.hasSuffix("Space"))
    }

    func testDryRunDescriptionDoesNotDoubleShift() {
        let flags: NSEvent.ModifierFlags = [.option, .shift]
        let name = AppState.dryRunHotkeyDescription(keyCode: 49, flagsRaw: Int(flags.rawValue))
        XCTAssertEqual(name.components(separatedBy: "⇧").count - 1, 1)
    }

    func testCustomHotkeyDescription() {
        // keyCode 36 = Return
        let name = AppState.hotkeyDescription(
            keyCode: 36,
            flagsRaw: Int(NSEvent.ModifierFlags([.command, .control]).rawValue)
        )
        XCTAssertEqual(name, "⌃⌘Return")
    }
}
