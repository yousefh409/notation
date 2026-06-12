import XCTest
@testable import NotionAgent

final class VendoServiceTests: XCTestCase {

    // MARK: - CLI config parsing (~/.vendo/config.json)

    func testParseCLIConfigReadsAllFields() throws {
        let json = """
        {"apiKey": "vnd_live_abc123", "apiBase": "https://staging.vendo.run", "tenantId": "t_1", "appId": "app_1"}
        """
        let config = try XCTUnwrap(VendoService.parseCLIConfig(Data(json.utf8)))
        XCTAssertEqual(config.apiKey, "vnd_live_abc123")
        XCTAssertEqual(config.apiBase, "https://staging.vendo.run")
    }

    func testParseCLIConfigToleratesMissingOptionalFields() throws {
        let json = #"{"apiKey": "vnd_live_abc123"}"#
        let config = try XCTUnwrap(VendoService.parseCLIConfig(Data(json.utf8)))
        XCTAssertEqual(config.apiKey, "vnd_live_abc123")
        XCTAssertNil(config.apiBase)
    }

    func testParseCLIConfigRejectsMissingOrEmptyAPIKey() {
        XCTAssertNil(VendoService.parseCLIConfig(Data(#"{"apiBase": "https://vendo.run"}"#.utf8)))
        XCTAssertNil(VendoService.parseCLIConfig(Data(#"{"apiKey": "   "}"#.utf8)))
    }

    func testParseCLIConfigRejectsMalformedJSON() {
        XCTAssertNil(VendoService.parseCLIConfig(Data("not json".utf8)))
        XCTAssertNil(VendoService.parseCLIConfig(Data()))
    }

    func testCLIConfigURLPointsAtDotVendoConfig() {
        XCTAssertTrue(VendoService.cliConfigURL.path.hasSuffix("/.vendo/config.json"))
    }

    // MARK: - Connection status interpretation (status is an untyped string)

    func testConnectedStatusIsConnected() {
        XCTAssertEqual(VendoService.interpretStatus("connected"), .connected)
        XCTAssertEqual(VendoService.interpretStatus("CONNECTED"), .connected)
    }

    func testErrorRevokedAndNeedsStatusesAreFailed() {
        XCTAssertEqual(
            VendoService.interpretStatus("error", errorMessage: "boom"),
            .failed("boom")
        )
        XCTAssertEqual(
            VendoService.interpretStatus("revoked"),
            .failed("Connection status: revoked")
        )
        XCTAssertEqual(
            VendoService.interpretStatus("needs_reauth"),
            .failed("Connection status: needs_reauth")
        )
    }

    func testOtherStatusesArePending() {
        XCTAssertEqual(VendoService.interpretStatus("pending"), .pending)
        XCTAssertEqual(VendoService.interpretStatus("awaiting_callback"), .pending)
        XCTAssertEqual(VendoService.interpretStatus(""), .pending)
    }

    // MARK: - Poll scheduling math

    func testPollAttemptsDividesTimeoutByInterval() {
        XCTAssertEqual(VendoService.pollAttempts(timeout: 180, interval: 2), 90)
    }

    func testPollAttemptsIsAtLeastOneForPositiveTimeout() {
        XCTAssertEqual(VendoService.pollAttempts(timeout: 1, interval: 2), 1)
    }

    func testPollAttemptsIsZeroForNonPositiveInputs() {
        XCTAssertEqual(VendoService.pollAttempts(timeout: 10, interval: 0), 0)
        XCTAssertEqual(VendoService.pollAttempts(timeout: 0, interval: 2), 0)
    }
}
