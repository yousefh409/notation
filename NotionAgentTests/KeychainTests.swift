import XCTest
@testable import NotionAgent

/// Keychain writes go into the real login keychain under the app's service name.
/// To keep these tests non-destructive, every test uses uniquely-suffixed keys
/// that could never collide with production keys, and deletes them in tearDown.
final class KeychainTests: XCTestCase {

    private var keys: [String] = []

    override func tearDown() {
        for k in keys { Keychain.set(nil, for: k) }
        keys.removeAll()
        super.tearDown()
    }

    private func uniqueKey(_ tag: String) -> String {
        let key = "notionagent.tests.\(tag).\(UUID().uuidString)"
        keys.append(key)
        return key
    }

    func testGetReturnsNilForUnknownKey() {
        let key = uniqueKey("unknown")
        XCTAssertNil(Keychain.get(key))
    }

    func testSetAndGetRoundTrip() {
        let key = uniqueKey("roundtrip")
        Keychain.set("value-123", for: key)
        XCTAssertEqual(Keychain.get(key), "value-123")
    }

    func testSetOverwritesPreviousValue() {
        let key = uniqueKey("overwrite")
        Keychain.set("old", for: key)
        XCTAssertEqual(Keychain.get(key), "old")
        Keychain.set("new", for: key)
        XCTAssertEqual(Keychain.get(key), "new")
    }

    func testSetNilDeletesValue() {
        let key = uniqueKey("delete")
        Keychain.set("exists", for: key)
        XCTAssertEqual(Keychain.get(key), "exists")
        Keychain.set(nil, for: key)
        XCTAssertNil(Keychain.get(key))
    }

    func testHandlesUnicodePayload() {
        let key = uniqueKey("unicode")
        let value = "héllo 🌍 — Unicode ✓"
        Keychain.set(value, for: key)
        XCTAssertEqual(Keychain.get(key), value)
    }

    func testSeparateKeysAreIsolated() {
        let a = uniqueKey("iso-a")
        let b = uniqueKey("iso-b")
        Keychain.set("A", for: a)
        Keychain.set("B", for: b)
        XCTAssertEqual(Keychain.get(a), "A")
        XCTAssertEqual(Keychain.get(b), "B")
        Keychain.set(nil, for: a)
        XCTAssertNil(Keychain.get(a))
        XCTAssertEqual(Keychain.get(b), "B", "deleting one key must not affect another")
    }

    func testEmptyStringIsPersistedAsEmptyString() {
        let key = uniqueKey("empty")
        Keychain.set("", for: key)
        XCTAssertEqual(Keychain.get(key), "")
    }

    func testKeyNamesAreStableConstants() {
        // Regression guard — these are referenced throughout the app and must not
        // silently change key names (that would orphan previously-stored secrets).
        XCTAssertEqual(Keychain.Key.anthropicAPIKey, "anthropic_api_key")
        XCTAssertEqual(Keychain.Key.notionClientId, "notion_client_id")
        XCTAssertEqual(Keychain.Key.notionClientSecret, "notion_client_secret")
        XCTAssertEqual(Keychain.Key.notionAccessToken, "notion_access_token")
        XCTAssertEqual(Keychain.Key.notionWorkspaceName, "notion_workspace_name")
        XCTAssertEqual(Keychain.Key.notionBotId, "notion_bot_id")
        XCTAssertEqual(Keychain.Key.vendoAPIKey, "vendo_api_key")
        XCTAssertEqual(Keychain.Key.vendoNotionToken, "vendo_notion_token")
        XCTAssertEqual(Keychain.Key.vendoAnthropicKey, "vendo_anthropic_key")
        XCTAssertEqual(Keychain.Key.vendoWorkspaceName, "vendo_workspace_name")
    }
}
