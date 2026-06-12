import XCTest
@testable import NotionAgent

final class AppStateVendoTests: XCTestCase {

    // MARK: - 401/403 detection for the refresh-and-retry path

    func testClaude401And403AreAuthErrors() {
        XCTAssertTrue(AppState.isAuthHTTPError(ClaudeClient.ClaudeError.http(401, "unauthorized")))
        XCTAssertTrue(AppState.isAuthHTTPError(ClaudeClient.ClaudeError.http(403, "forbidden")))
    }

    func testNotion401And403AreAuthErrors() {
        XCTAssertTrue(AppState.isAuthHTTPError(NotionClient.NotionError.http(401, "unauthorized")))
        XCTAssertTrue(AppState.isAuthHTTPError(NotionClient.NotionError.http(403, "forbidden")))
    }

    func testOtherHTTPCodesAreNotAuthErrors() {
        XCTAssertFalse(AppState.isAuthHTTPError(ClaudeClient.ClaudeError.http(429, "rate")))
        XCTAssertFalse(AppState.isAuthHTTPError(ClaudeClient.ClaudeError.http(500, "boom")))
        XCTAssertFalse(AppState.isAuthHTTPError(NotionClient.NotionError.http(404, "missing")))
    }

    func testNonHTTPErrorsAreNotAuthErrors() {
        XCTAssertFalse(AppState.isAuthHTTPError(ClaudeClient.ClaudeError.missingKey))
        XCTAssertFalse(AppState.isAuthHTTPError(NotionClient.NotionError.notAuthenticated))
        XCTAssertFalse(AppState.isAuthHTTPError(URLError(.timedOut)))
    }

    // MARK: - VendoConnectionState

    func testVendoConnectionStateEquality() {
        XCTAssertEqual(VendoConnectionState.notConnected, .notConnected)
        XCTAssertEqual(VendoConnectionState.connected(workspace: "Acme"), .connected(workspace: "Acme"))
        XCTAssertNotEqual(VendoConnectionState.connected(workspace: "Acme"), .connected(workspace: nil))
        XCTAssertNotEqual(VendoConnectionState.error("a"), .error("b"))
        XCTAssertNotEqual(VendoConnectionState.validating, .awaitingNotion)
    }
}
