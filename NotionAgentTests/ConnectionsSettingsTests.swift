import XCTest
@testable import NotionAgent

final class ConnectionsSettingsTests: XCTestCase {

    // MARK: - Vendo card display

    func testNotConnectedShowsPromptWithoutError() {
        XCTAssertEqual(ConnectionsSettings.vendoCardDisplay(.notConnected), .prompt(error: nil))
    }

    func testErrorShowsPromptWithMessage() {
        XCTAssertEqual(
            ConnectionsSettings.vendoCardDisplay(.error("bad key")),
            .prompt(error: "bad key")
        )
    }

    func testValidatingShowsSpinnerFace() {
        XCTAssertEqual(ConnectionsSettings.vendoCardDisplay(.validating), .validating)
    }

    func testConnectedStatesShowConnectedCard() {
        XCTAssertEqual(ConnectionsSettings.vendoCardDisplay(.awaitingNotion), .connected)
        XCTAssertEqual(ConnectionsSettings.vendoCardDisplay(.connected(workspace: nil)), .connected)
        XCTAssertEqual(ConnectionsSettings.vendoCardDisplay(.connected(workspace: "Acme")), .connected)
    }

    // MARK: - Notion provider row display

    func testVendoModeAwaitingNotionShowsWaiting() {
        let display = ConnectionsSettings.notionRowDisplay(
            mode: .vendo, vendo: .awaitingNotion, notionAuthed: false
        )
        XCTAssertEqual(display, .waitingForBrowser)
    }

    func testVendoConnectedWithoutNotionOffersConnect() {
        let display = ConnectionsSettings.notionRowDisplay(
            mode: .vendo, vendo: .connected(workspace: nil), notionAuthed: false
        )
        XCTAssertEqual(display, .connectAvailable)
    }

    func testVendoConnectedWithNotionShowsWorkspace() {
        let display = ConnectionsSettings.notionRowDisplay(
            mode: .vendo, vendo: .connected(workspace: "Acme"), notionAuthed: true
        )
        XCTAssertEqual(display, .connected(workspace: "Acme"))
    }

    func testVendoNotConnectedAsksForVendoFirst() {
        XCTAssertEqual(
            ConnectionsSettings.notionRowDisplay(mode: .vendo, vendo: .notConnected, notionAuthed: false),
            .connectVendoFirst
        )
        XCTAssertEqual(
            ConnectionsSettings.notionRowDisplay(mode: .vendo, vendo: .validating, notionAuthed: false),
            .connectVendoFirst
        )
        XCTAssertEqual(
            ConnectionsSettings.notionRowDisplay(mode: .vendo, vendo: .error("x"), notionAuthed: false),
            .connectVendoFirst
        )
    }

    func testManualModeReflectsManualAuth() {
        XCTAssertEqual(
            ConnectionsSettings.notionRowDisplay(mode: .manual, vendo: .notConnected, notionAuthed: true),
            .manual(connected: true)
        )
        XCTAssertEqual(
            ConnectionsSettings.notionRowDisplay(mode: .manual, vendo: .connected(workspace: "Acme"), notionAuthed: false),
            .manual(connected: false)
        )
    }
}
