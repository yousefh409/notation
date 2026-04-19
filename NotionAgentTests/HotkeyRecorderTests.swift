import XCTest
import AppKit
@testable import NotionAgent

final class HotkeyRecorderTests: XCTestCase {

    func testDefaultPushToTalkIsOptionSpace() {
        let out = HotkeyRecorder.format(keyCode: 49, flags: .option)
        XCTAssertEqual(out, "⌥Space")
    }

    func testModifierOrderIsControlOptionShiftCommand() {
        let flags: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        let out = HotkeyRecorder.format(keyCode: 49, flags: flags)
        XCTAssertEqual(out, "⌃⌥⇧⌘Space")
    }

    func testResetMemoryBindingCtrlOptR() {
        // keyCode 15 = R
        let out = HotkeyRecorder.format(keyCode: 15, flags: [.control, .option])
        XCTAssertTrue(out.hasPrefix("⌃⌥"), "Expected prefix '⌃⌥', got \(out)")
        XCTAssertTrue(out.contains("R"))
    }

    func testSpecialReturnKey() {
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 36, flags: .command), "⌘Return")
    }

    func testSpecialTabKey() {
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 48, flags: .command), "⌘Tab")
    }

    func testSpecialDeleteKey() {
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 51, flags: .command), "⌘Delete")
    }

    func testSpecialEscKey() {
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 53, flags: .command), "⌘Esc")
    }

    func testArrowKeys() {
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 123, flags: .command), "⌘←")
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 124, flags: .command), "⌘→")
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 125, flags: .command), "⌘↓")
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 126, flags: .command), "⌘↑")
    }

    func testNoModifiersShowsKeyOnly() {
        let out = HotkeyRecorder.format(keyCode: 49, flags: [])
        XCTAssertEqual(out, "Space")
    }

    func testSingleModifierOnly() {
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 49, flags: .shift), "⇧Space")
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 49, flags: .command), "⌘Space")
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 49, flags: .control), "⌃Space")
        XCTAssertEqual(HotkeyRecorder.format(keyCode: 49, flags: .option), "⌥Space")
    }

    func testUnknownKeyCodeProducesNonEmptyString() {
        // Whatever UCKeyTranslate returns on the test host, it shouldn't crash
        // and must produce a non-empty label. keyCode 0 = 'A' on US layout.
        let out = HotkeyRecorder.format(keyCode: 0, flags: .command)
        XCTAssertFalse(out.isEmpty)
        XCTAssertTrue(out.hasPrefix("⌘"))
    }
}
