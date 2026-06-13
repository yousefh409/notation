import XCTest
@testable import NotionAgent

final class ClaudeClientTests: XCTestCase {

    private var client: ClaudeClient!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        // Endpoint pinned explicitly: the default resolves from the test
        // host's real UserDefaults, which flips to the Vendo proxy once
        // Vendo is connected on this machine.
        client = ClaudeClient(
            session: MockURLProtocol.makeSession(),
            keyProvider: { _ in "sk-ant-test" },
            endpoint: CredentialsMode.manualClaudeEndpoint
        )
    }

    override func tearDown() {
        MockURLProtocol.reset()
        client = nil
        super.tearDown()
    }

    // MARK: - defaultModel / error messages

    func testDefaultModelIsSonnet46() {
        XCTAssertEqual(ClaudeClient.defaultModel, "claude-sonnet-4-6")
    }

    func testMissingKeyErrorDescription() {
        XCTAssertEqual(
            ClaudeClient.ClaudeError.missingKey.errorDescription,
            "Anthropic API key missing. Set it in Settings."
        )
    }

    func testHTTPErrorDescription() {
        XCTAssertEqual(
            ClaudeClient.ClaudeError.http(429, "rate").errorDescription,
            "Anthropic API 429: rate"
        )
    }

    // MARK: - missing / empty key

    func testThrowsMissingKeyWhenProviderReturnsNil() async {
        let c = ClaudeClient(session: MockURLProtocol.makeSession(), keyProvider: { _ in nil })
        do {
            _ = try await c.send(system: "x", messages: [], tools: [])
            XCTFail("expected throw")
        } catch ClaudeClient.ClaudeError.missingKey {
            // ok
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testThrowsMissingKeyWhenProviderReturnsWhitespace() async {
        let c = ClaudeClient(session: MockURLProtocol.makeSession(), keyProvider: { _ in "   \n\t" })
        do {
            _ = try await c.send(system: "x", messages: [], tools: [])
            XCTFail("expected throw")
        } catch ClaudeClient.ClaudeError.missingKey {
            // ok
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    // MARK: - Request shape

    func testSendsCorrectHeadersToMessagesEndpoint() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["content": []])) }
        _ = try await client.send(system: "sys", messages: [], tools: [])
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "x-api-key"), "sk-ant-test")
        XCTAssertEqual(req.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        XCTAssertEqual(req.value(forHTTPHeaderField: "content-type"), "application/json")
    }

    func testBodyIncludesModelMessagesToolsAndSystemWithCacheControl() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["content": []])) }

        let tools: [[String: Any]] = [
            ["name": "a", "description": "A"],
            ["name": "b", "description": "B"],
        ]
        let messages: [[String: Any]] = [["role": "user", "content": "hi"]]
        _ = try await client.send(
            system: "SYS PROMPT",
            messages: messages,
            tools: tools,
            model: "claude-opus-4-7",
            maxTokens: 1234
        )

        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))

        XCTAssertEqual(body["model"] as? String, "claude-opus-4-7")
        XCTAssertEqual(body["max_tokens"] as? Int, 1234)

        let sys = body["system"] as? [[String: Any]]
        XCTAssertEqual(sys?.count, 1)
        XCTAssertEqual(sys?.first?["type"] as? String, "text")
        XCTAssertEqual(sys?.first?["text"] as? String, "SYS PROMPT")
        let sysCache = sys?.first?["cache_control"] as? [String: Any]
        XCTAssertEqual(sysCache?["type"] as? String, "ephemeral")

        let sentTools = body["tools"] as? [[String: Any]]
        XCTAssertEqual(sentTools?.count, 2)
        // cache_control applied to LAST tool only (prompt-cache pivot)
        let first = sentTools?.first
        let last = sentTools?.last
        XCTAssertNil(first?["cache_control"])
        let lastCache = last?["cache_control"] as? [String: Any]
        XCTAssertEqual(lastCache?["type"] as? String, "ephemeral")

        let sentMessages = body["messages"] as? [[String: Any]]
        XCTAssertEqual(sentMessages?.count, 1)
        XCTAssertEqual(sentMessages?.first?["content"] as? String, "hi")
    }

    func testEmptyToolsArrayDoesNotCrash() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["content": []])) }
        _ = try await client.send(system: "s", messages: [], tools: [])
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        let sentTools = body["tools"] as? [[String: Any]]
        XCTAssertEqual(sentTools?.count, 0)
    }

    func testEndpointIsInjectable() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["content": []])) }
        let proxy = URL(string: "https://anthropic-proxy.vendo.run/v1/messages")!
        let c = ClaudeClient(
            session: MockURLProtocol.makeSession(),
            keyProvider: { _ in "vendo-anthropic-token" },
            endpoint: proxy
        )
        _ = try await c.send(system: "s", messages: [], tools: [])
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.url?.absoluteString, "https://anthropic-proxy.vendo.run/v1/messages")
        XCTAssertEqual(req.value(forHTTPHeaderField: "x-api-key"), "vendo-anthropic-token")
    }

    // MARK: - Response parsing

    func testParsesStopReasonAndTextBlocks() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "stop_reason": "end_turn",
                "content": [
                    ["type": "text", "text": "Hello there."],
                ],
            ]))
        }
        let response = try await client.send(system: "s", messages: [], tools: [])
        XCTAssertEqual(response.stopReason, "end_turn")
        XCTAssertEqual(response.textBlocks, ["Hello there."])
        XCTAssertTrue(response.toolUses.isEmpty)
        XCTAssertEqual(response.rawContent.count, 1)
    }

    func testParsesToolUseBlocks() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "stop_reason": "tool_use",
                "content": [
                    ["type": "text", "text": "Calling search"],
                    [
                        "type": "tool_use",
                        "id": "tool_123",
                        "name": "search_pages",
                        "input": ["query": "book notes"],
                    ],
                ],
            ]))
        }
        let response = try await client.send(system: "s", messages: [], tools: [])
        XCTAssertEqual(response.stopReason, "tool_use")
        XCTAssertEqual(response.toolUses.count, 1)
        XCTAssertEqual(response.toolUses[0].id, "tool_123")
        XCTAssertEqual(response.toolUses[0].name, "search_pages")
        XCTAssertEqual(response.toolUses[0].input["query"] as? String, "book notes")
    }

    func testIgnoresUnknownContentBlockTypes() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "content": [
                    ["type": "text", "text": "kept"],
                    ["type": "mystery_future"],
                ],
            ]))
        }
        let response = try await client.send(system: "s", messages: [], tools: [])
        XCTAssertEqual(response.textBlocks, ["kept"])
        // rawContent still carries everything
        XCTAssertEqual(response.rawContent.count, 2)
    }

    func testDefaultsStopReasonToEndTurnWhenAbsent() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["content": []])) }
        let response = try await client.send(system: "s", messages: [], tools: [])
        XCTAssertEqual(response.stopReason, "end_turn")
    }

    // MARK: - Error surfaces

    func testNon2xxStatusThrowsHTTPError() async {
        MockURLProtocol.handler = { _ in (429, Data("slow down".utf8)) }
        do {
            _ = try await client.send(system: "s", messages: [], tools: [])
            XCTFail("expected throw")
        } catch ClaudeClient.ClaudeError.http(let code, let body) {
            XCTAssertEqual(code, 429)
            XCTAssertEqual(body, "slow down")
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testMalformedBodyThrowsHTTPError() async {
        // Valid 200 but missing "content" key → malformed
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["no_content": true])) }
        do {
            _ = try await client.send(system: "s", messages: [], tools: [])
            XCTFail("expected throw")
        } catch ClaudeClient.ClaudeError.http(_, let body) {
            XCTAssertEqual(body, "malformed response")
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }
}
