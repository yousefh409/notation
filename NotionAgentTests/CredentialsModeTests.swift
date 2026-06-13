import XCTest
@testable import NotionAgent

final class CredentialsModeTests: XCTestCase {

    private let suiteName = "NotionAgentTests.CredentialsMode"
    private var suite: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = UserDefaults(suiteName: suiteName)
        suite.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        suite.removePersistentDomain(forName: suiteName)
        suite = nil
        super.tearDown()
    }

    // MARK: - Persistence

    func testDefaultModeIsManual() {
        XCTAssertEqual(CredentialsMode.current(defaults: suite), .manual)
    }

    func testSetAndCurrentRoundTrip() {
        CredentialsMode.set(.vendo, defaults: suite)
        XCTAssertEqual(CredentialsMode.current(defaults: suite), .vendo)
        CredentialsMode.set(.manual, defaults: suite)
        XCTAssertEqual(CredentialsMode.current(defaults: suite), .manual)
    }

    func testGarbageStoredValueFallsBackToManual() {
        suite.set("not-a-mode", forKey: CredentialsMode.defaultsKey)
        XCTAssertEqual(CredentialsMode.current(defaults: suite), .manual)
    }

    func testRawValuesAreStable() {
        // Persisted in UserDefaults — must not silently change.
        XCTAssertEqual(CredentialsMode.vendo.rawValue, "vendo")
        XCTAssertEqual(CredentialsMode.manual.rawValue, "manual")
        XCTAssertEqual(CredentialsMode.defaultsKey, "credentialsMode")
    }

    // MARK: - Credential resolution

    func testAnthropicKeyReadsManualKeyInManualMode() {
        let key = CredentialsMode.anthropicKey(defaults: suite) { account in
            account == Keychain.Key.anthropicAPIKey ? "sk-manual" : nil
        }
        XCTAssertEqual(key, "sk-manual")
    }

    func testAnthropicKeyReadsVendoKeyInVendoMode() {
        CredentialsMode.set(.vendo, defaults: suite)
        let key = CredentialsMode.anthropicKey(defaults: suite) { account in
            account == Keychain.Key.vendoAnthropicKey ? "sk-vendo" : nil
        }
        XCTAssertEqual(key, "sk-vendo")
    }

    func testNotionTokenReadsManualTokenInManualMode() {
        let token = CredentialsMode.notionToken(defaults: suite) { account in
            account == Keychain.Key.notionAccessToken ? "ntn-manual" : nil
        }
        XCTAssertEqual(token, "ntn-manual")
    }

    func testNotionTokenReadsVendoTokenInVendoMode() {
        CredentialsMode.set(.vendo, defaults: suite)
        let token = CredentialsMode.notionToken(defaults: suite) { account in
            account == Keychain.Key.vendoNotionToken ? "ntn-vendo" : nil
        }
        XCTAssertEqual(token, "ntn-vendo")
    }

    // MARK: - Instance accessors (mode snapshotted once per request)

    func testInstanceAnthropicKeyResolvesPerMode() {
        XCTAssertEqual(
            CredentialsMode.manual.anthropicKey { $0 == Keychain.Key.anthropicAPIKey ? "sk-manual" : nil },
            "sk-manual"
        )
        XCTAssertEqual(
            CredentialsMode.vendo.anthropicKey { $0 == Keychain.Key.vendoAnthropicKey ? "sk-vendo" : nil },
            "sk-vendo"
        )
    }

    func testInstanceNotionTokenResolvesPerMode() {
        XCTAssertEqual(
            CredentialsMode.manual.notionToken { $0 == Keychain.Key.notionAccessToken ? "ntn-manual" : nil },
            "ntn-manual"
        )
        XCTAssertEqual(
            CredentialsMode.vendo.notionToken { $0 == Keychain.Key.vendoNotionToken ? "ntn-vendo" : nil },
            "ntn-vendo"
        )
    }

    func testInstanceClaudeEndpointResolvesPerMode() {
        XCTAssertEqual(
            CredentialsMode.manual.claudeEndpoint.absoluteString,
            "https://api.anthropic.com/v1/messages"
        )
        XCTAssertEqual(
            CredentialsMode.vendo.claudeEndpoint.absoluteString,
            "https://anthropic-proxy.vendo.run/v1/messages"
        )
    }

    // MARK: - Claude endpoint

    func testClaudeEndpointIsAnthropicAPIInManualMode() {
        XCTAssertEqual(
            CredentialsMode.claudeEndpoint(defaults: suite).absoluteString,
            "https://api.anthropic.com/v1/messages"
        )
    }

    func testClaudeEndpointIsVendoProxyInVendoMode() {
        CredentialsMode.set(.vendo, defaults: suite)
        XCTAssertEqual(
            CredentialsMode.claudeEndpoint(defaults: suite).absoluteString,
            "https://anthropic-proxy.vendo.run/v1/messages"
        )
    }
}
