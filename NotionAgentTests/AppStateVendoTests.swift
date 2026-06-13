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

    func testAuthErrorsWrappedInTurnErrorAreDetected() {
        // Mid-turn failures arrive wrapped in Agent.TurnError — the retry
        // path must still recognize the underlying 401/403.
        XCTAssertTrue(AppState.isAuthHTTPError(
            Agent.TurnError(underlying: NotionClient.NotionError.http(401, "expired"), completedActions: [])
        ))
        XCTAssertTrue(AppState.isAuthHTTPError(
            Agent.TurnError(underlying: ClaudeClient.ClaudeError.http(403, "forbidden"), completedActions: [])
        ))
        XCTAssertFalse(AppState.isAuthHTTPError(
            Agent.TurnError(underlying: URLError(.timedOut), completedActions: [])
        ))
    }

    // MARK: - Vendo API base validation (poisoned CLI config must not redirect traffic)

    func testMissingOrEmptyAPIBaseUsesDefault() {
        XCTAssertEqual(AppState.validateVendoAPIBase(nil), .useDefault)
        XCTAssertEqual(AppState.validateVendoAPIBase(""), .useDefault)
        XCTAssertEqual(AppState.validateVendoAPIBase("   \n"), .useDefault)
    }

    func testHTTPSVendoRunBasesAreValid() {
        XCTAssertEqual(AppState.validateVendoAPIBase("https://vendo.run"), .valid("https://vendo.run"))
        XCTAssertEqual(
            AppState.validateVendoAPIBase("https://staging.vendo.run"),
            .valid("https://staging.vendo.run")
        )
        XCTAssertEqual(
            AppState.validateVendoAPIBase("https://api.vendo.run/v2"),
            .valid("https://api.vendo.run/v2")
        )
    }

    func testNonHTTPSOrForeignHostBasesAreRejected() {
        // Cleartext would expose the Bearer app key on the wire.
        if case .valid = AppState.validateVendoAPIBase("http://vendo.run") {
            XCTFail("http base must be rejected")
        }
        // Arbitrary hosts would receive the app key on every request.
        if case .valid = AppState.validateVendoAPIBase("https://evil.example.com") {
            XCTFail("foreign host must be rejected")
        }
        // Suffix tricks: evilvendo.run is not a vendo.run subdomain.
        if case .valid = AppState.validateVendoAPIBase("https://evilvendo.run") {
            XCTFail("look-alike host must be rejected")
        }
        if case .valid = AppState.validateVendoAPIBase("https://vendo.run.evil.com") {
            XCTFail("prefix-spoofed host must be rejected")
        }
        if case .valid = AppState.validateVendoAPIBase("not a url") {
            XCTFail("garbage must be rejected")
        }
    }

    func testRejectionCarriesReadableReason() {
        guard case .rejected(let reason) = AppState.validateVendoAPIBase("http://evil.example.com") else {
            return XCTFail("expected rejection")
        }
        XCTAssertTrue(reason.contains("evil.example.com"))
        XCTAssertTrue(reason.contains("vendo.run"))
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
