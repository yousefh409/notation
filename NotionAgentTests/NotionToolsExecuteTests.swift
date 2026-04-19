import XCTest
@testable import NotionAgent

final class NotionToolsExecuteTests: XCTestCase {

    private var client: NotionClient!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        client = NotionClient(session: MockURLProtocol.makeSession(), tokenProvider: { "tok" })
    }

    override func tearDown() {
        MockURLProtocol.reset()
        client = nil
        super.tearDown()
    }

    // Helper: a fully-approving approver that records the summaries it saw.
    private class ApproveAll {
        var summaries: [String] = []
        func approver(_ summary: String) async -> Bool {
            summaries.append(summary)
            return true
        }
    }

    private class DenyAll {
        var summaries: [String] = []
        func approver(_ summary: String) async -> Bool {
            summaries.append(summary)
            return false
        }
    }

    // MARK: - Tool definitions (schema surface)

    func testToolDefinitionsCoverAllExpectedTools() {
        let names = NotionTools.definitions.compactMap { $0["name"] as? String }
        XCTAssertEqual(Set(names), [
            "search_pages",
            "list_recent_pages",
            "read_page",
            "create_page",
            "update_block",
            "append_blocks",
            "speak",
        ])
    }

    func testToolDefinitionsAreWellFormed() {
        for t in NotionTools.definitions {
            XCTAssertNotNil(t["name"] as? String)
            XCTAssertNotNil(t["description"] as? String)
            let schema = t["input_schema"] as? [String: Any]
            XCTAssertEqual(schema?["type"] as? String, "object")
            XCTAssertNotNil(schema?["properties"])
        }
    }

    // MARK: - Unknown tool

    func testUnknownToolReturnsError() async throws {
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "nope_never_real",
            input: [:],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertEqual(result, "Unknown tool: nope_never_real")
        XCTAssertTrue(actions.isEmpty)
    }

    // MARK: - search_pages

    func testSearchPagesFormatsNumberedList() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "results": [
                    ["id": "p1", "properties": ["title": ["title": [["plain_text": "One"]]]]],
                    ["id": "p2", "properties": ["title": ["title": [["plain_text": "Two"]]]]],
                ],
            ]))
        }
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "search_pages",
            input: ["query": "x"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertTrue(result.contains("1. One — id=p1"))
        XCTAssertTrue(result.contains("2. Two — id=p2"))
        XCTAssertTrue(actions.isEmpty, "read-only tool should log no actions")
    }

    func testSearchPagesReturnsNoMatchesStringWhenEmpty() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "search_pages",
            input: ["query": "x"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertEqual(result, "No matching pages.")
    }

    // MARK: - list_recent_pages (limit clamping)

    func testListRecentPagesClampsLimitBelow1() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        var actions: [NotionTools.ToolAction] = []
        _ = try await NotionTools.execute(
            name: "list_recent_pages",
            input: ["limit": 0],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        XCTAssertEqual(body["page_size"] as? Int, 1)
    }

    func testListRecentPagesClampsLimitAbove30() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        var actions: [NotionTools.ToolAction] = []
        _ = try await NotionTools.execute(
            name: "list_recent_pages",
            input: ["limit": 999],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        XCTAssertEqual(body["page_size"] as? Int, 30)
    }

    func testListRecentPagesDefaultsTo10WhenLimitMissing() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        var actions: [NotionTools.ToolAction] = []
        _ = try await NotionTools.execute(
            name: "list_recent_pages",
            input: [:],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        XCTAssertEqual(body["page_size"] as? Int, 10)
    }

    // MARK: - read_page

    func testReadPageRejectsInvalidId() async throws {
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "read_page",
            input: ["page_id": "not-a-valid-id"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertEqual(result, "Error: invalid page_id.")
        XCTAssertTrue(MockURLProtocol.requests.isEmpty, "bail out before any network")
    }

    func testReadPageRendersTitleAndBlockIndex() async throws {
        let pageId = "12345678abcd1234abcd1234567890ab"
        let normalized = "12345678-abcd-1234-abcd-1234567890ab"
        let pageJSON: [String: Any] = [
            "url": "https://notion.so/\(pageId)",
            "properties": ["title": ["title": [["plain_text": "Hello"]]]],
        ]
        let blocksJSON: [String: Any] = [
            "results": [
                ["id": "b1", "type": "paragraph",
                 "paragraph": ["rich_text": [["plain_text": "alpha"]]]],
            ],
            "has_more": false,
        ]
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            if p == "/v1/pages/\(normalized)" { return (200, JSONFixture.data(pageJSON)) }
            if p == "/v1/blocks/\(normalized)/children" { return (200, JSONFixture.data(blocksJSON)) }
            return (404, Data())
        }
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "read_page",
            input: ["page_id": pageId],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertTrue(result.contains("TITLE: Hello"))
        XCTAssertTrue(result.contains("URL: https://notion.so/\(pageId)"))
        XCTAssertTrue(result.contains("BLOCK INDEX"))
        XCTAssertTrue(result.contains("id=b1"))
        XCTAssertTrue(result.contains("type=paragraph"))
    }

    func testReadPageShowsEmptyMarkerWhenNoContent() async throws {
        let pageId = String(repeating: "a", count: 32)
        let normalized = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        let pageJSON: [String: Any] = [
            "url": "u",
            "properties": ["title": ["title": [["plain_text": "Empty"]]]],
        ]
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            if p == "/v1/pages/\(normalized)" { return (200, JSONFixture.data(pageJSON)) }
            if p == "/v1/blocks/\(normalized)/children" {
                return (200, JSONFixture.data(["results": [], "has_more": false]))
            }
            return (404, Data())
        }
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "read_page",
            input: ["page_id": pageId],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertTrue(result.contains("CONTENT:\n(empty)"))
        XCTAssertFalse(result.contains("BLOCK INDEX"))
    }

    // MARK: - create_page

    private func fixtureCreatePage(id: String = "new-id", url: String = "https://notion.so/n") -> [String: Any] {
        ["id": id, "url": url]
    }

    func testCreatePageSucceedsAndLogsAction() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(self.fixtureCreatePage())) }
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "create_page",
            input: [
                "title": "My New Page",
                "parent_id": "12345678abcd1234abcd1234567890ab",
                "blocks": [["type": "bullet", "text": "first"]],
            ],
            client: client,
            defaultParentPageId: nil,
            transcript: "make me a page",
            actions: &actions
        )
        XCTAssertTrue(result.contains("Created page \"My New Page\""))
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.label, "Created My New Page")
        XCTAssertEqual(actions.first?.logEntry?.kind, .createdPage)
        XCTAssertEqual(actions.first?.logEntry?.title, "My New Page")
        XCTAssertEqual(actions.first?.logEntry?.transcript, "make me a page")
    }

    func testCreatePageUsesDefaultParentWhenMissing() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(self.fixtureCreatePage())) }
        var actions: [NotionTools.ToolAction] = []
        _ = try await NotionTools.execute(
            name: "create_page",
            input: ["title": "Doc"],
            client: client,
            defaultParentPageId: "12345678abcd1234abcd1234567890ab",
            transcript: "",
            actions: &actions
        )
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        let parent = body["parent"] as? [String: Any]
        // normalized with dashes
        XCTAssertEqual(parent?["page_id"] as? String, "12345678-abcd-1234-abcd-1234567890ab")
    }

    func testCreatePageErrorsWhenNoParentAvailable() async throws {
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "create_page",
            input: ["title": "Doc"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertTrue(result.contains("no parent_id provided"))
        XCTAssertTrue(MockURLProtocol.requests.isEmpty)
        XCTAssertTrue(actions.isEmpty)
    }

    func testCreatePageApproverDenyShortCircuits() async throws {
        let deny = DenyAll()
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "create_page",
            input: [
                "title": "Doc",
                "parent_id": "12345678abcd1234abcd1234567890ab",
            ],
            client: client,
            defaultParentPageId: nil,
            transcript: "t",
            approver: deny.approver,
            actions: &actions
        )
        XCTAssertTrue(result.contains("User declined"))
        XCTAssertEqual(deny.summaries.count, 1)
        XCTAssertTrue(deny.summaries[0].hasPrefix("Create page \"Doc\""))
        XCTAssertTrue(MockURLProtocol.requests.isEmpty)
        XCTAssertTrue(actions.isEmpty)
    }

    func testCreatePageTranslatesAllBlockTypes() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(self.fixtureCreatePage())) }
        var actions: [NotionTools.ToolAction] = []
        _ = try await NotionTools.execute(
            name: "create_page",
            input: [
                "title": "Mix",
                "parent_id": "12345678abcd1234abcd1234567890ab",
                "blocks": [
                    ["type": "paragraph", "text": "p"],
                    ["type": "heading", "text": "h", "level": 3],
                    ["type": "bullet", "text": "b"],
                    ["type": "quote", "text": "q"],
                    ["type": "bookmark", "url": "https://example.com"],
                    ["type": "bookmark"],                                 // no URL — dropped
                    ["type": "weird_future_type", "text": "wf"],          // default → paragraph
                ],
            ],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        let children = body["children"] as? [[String: Any]]
        XCTAssertEqual(children?.count, 6, "bookmark-without-url should be dropped")
        let types = children?.compactMap { $0["type"] as? String }
        XCTAssertEqual(types, [
            "paragraph", "heading_3", "bulleted_list_item", "quote", "bookmark", "paragraph",
        ])
    }

    // MARK: - update_block

    func testUpdateBlockRejectsEmptyBlockID() async throws {
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "update_block",
            input: ["block_id": "", "text": "hi"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertEqual(result, "Error: update_block requires block_id and non-empty text.")
        XCTAssertTrue(MockURLProtocol.requests.isEmpty)
    }

    func testUpdateBlockRejectsEmptyText() async throws {
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "update_block",
            input: ["block_id": "b", "text": ""],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertEqual(result, "Error: update_block requires block_id and non-empty text.")
    }

    func testUpdateBlockRejectsUnsupportedType() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "type": "image",
                "image": [:],
            ]))
        }
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "update_block",
            input: ["block_id": "b1", "text": "new"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertTrue(result.contains("cannot be text-updated"))
        XCTAssertTrue(actions.isEmpty)
        XCTAssertEqual(MockURLProtocol.requests.count, 1, "only the read, no update")
    }

    func testUpdateBlockSuccessRecordsPreviousContent() async throws {
        let readResponse: [String: Any] = [
            "type": "paragraph",
            "paragraph": ["rich_text": [["plain_text": "before text"]]],
            "parent": ["type": "page_id", "page_id": "parent-page"],
        ]
        let pageResponse: [String: Any] = [
            "url": "https://notion.so/pp",
            "properties": ["title": ["title": [["plain_text": "Doc"]]]],
        ]
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            let m = req.httpMethod ?? ""
            if p == "/v1/blocks/b1" && m == "GET" { return (200, JSONFixture.data(readResponse)) }
            if p == "/v1/blocks/b1" && m == "PATCH" { return (200, JSONFixture.data(["id": "b1"])) }
            if p == "/v1/pages/parent-page" { return (200, JSONFixture.data(pageResponse)) }
            if p.hasPrefix("/v1/blocks/parent-page/children") {
                return (200, JSONFixture.data(["results": [], "has_more": false]))
            }
            return (404, Data())
        }
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "update_block",
            input: ["block_id": "b1", "text": "after text"],
            client: client,
            defaultParentPageId: nil,
            transcript: "fix it",
            actions: &actions
        )
        XCTAssertTrue(result.hasPrefix("Updated block b1 on page"))
        XCTAssertEqual(actions.count, 1)
        let entry = try XCTUnwrap(actions.first?.logEntry)
        XCTAssertEqual(entry.kind, .updatedBlock)
        XCTAssertEqual(entry.updatedBlockId, "b1")
        XCTAssertEqual(entry.previousBlockText, "before text")
        XCTAssertEqual(entry.previousBlockType, "paragraph")
        XCTAssertEqual(entry.pageId, "parent-page")
        XCTAssertEqual(entry.title, "Doc")
    }

    func testUpdateBlockApproverDenyDoesNotWrite() async throws {
        let readResponse: [String: Any] = [
            "type": "paragraph",
            "paragraph": ["rich_text": [["plain_text": "old"]]],
        ]
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(readResponse)) }
        let deny = DenyAll()
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "update_block",
            input: ["block_id": "b1", "text": "new"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            approver: deny.approver,
            actions: &actions
        )
        XCTAssertTrue(result.contains("User declined"))
        XCTAssertEqual(MockURLProtocol.requests.count, 1, "read only, no PATCH")
        XCTAssertTrue(actions.isEmpty)
    }

    // MARK: - append_blocks

    func testAppendBlocksSuccessLogsEntry() async throws {
        let normalized = "12345678-abcd-1234-abcd-1234567890ab"
        let input = "12345678abcd1234abcd1234567890ab"
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            if p == "/v1/blocks/\(normalized)/children" && req.httpMethod == "PATCH" {
                return (200, JSONFixture.data([
                    "results": [["id": "new-b1"], ["id": "new-b2"]],
                ]))
            }
            if p == "/v1/pages/\(normalized)" {
                return (200, JSONFixture.data([
                    "url": "https://notion.so/p",
                    "properties": ["title": ["title": [["plain_text": "Target"]]]],
                ]))
            }
            if p == "/v1/blocks/\(normalized)/children" && req.httpMethod == "GET" {
                return (200, JSONFixture.data(["results": [], "has_more": false]))
            }
            return (404, Data())
        }

        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "append_blocks",
            input: [
                "page_id": input,
                "blocks": [["type": "paragraph", "text": "hi"]],
            ],
            client: client,
            defaultParentPageId: nil,
            transcript: "noted",
            actions: &actions
        )
        XCTAssertTrue(result.hasPrefix("Appended 1 block(s)"))
        XCTAssertEqual(actions.count, 1)
        let entry = try XCTUnwrap(actions.first?.logEntry)
        XCTAssertEqual(entry.kind, .appendedBlocks)
        XCTAssertEqual(entry.appendedBlockIds, ["new-b1", "new-b2"])
        XCTAssertEqual(entry.title, "Target")
        XCTAssertEqual(entry.transcript, "noted")
    }

    func testAppendBlocksRejectsInvalidPageId() async throws {
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "append_blocks",
            input: ["page_id": "garbage", "blocks": []],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            actions: &actions
        )
        XCTAssertEqual(result, "Error: invalid page_id.")
        XCTAssertTrue(MockURLProtocol.requests.isEmpty)
    }

    func testAppendBlocksApproverDenyStops() async throws {
        let deny = DenyAll()
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "append_blocks",
            input: [
                "page_id": "12345678abcd1234abcd1234567890ab",
                "blocks": [["type": "paragraph", "text": "hi"]],
            ],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            approver: deny.approver,
            actions: &actions
        )
        XCTAssertTrue(result.contains("User declined"))
        XCTAssertEqual(deny.summaries.count, 1)
        XCTAssertTrue(MockURLProtocol.requests.isEmpty)
    }

    // MARK: - speak

    /// Captures TTS calls so we can verify the agent's `speak` tool dispatches through.
    private final class RecordingSpeaker {
        var spoken: [String] = []
        func say(_ text: String) { spoken.append(text) }
    }

    func testSpeakDispatchesTextToSynthesizer() async throws {
        let spk = RecordingSpeaker()
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "speak",
            input: ["text": "You have three bullets on today's page."],
            client: client,
            defaultParentPageId: nil,
            transcript: "what's on my daily page",
            speaker: spk.say,
            actions: &actions
        )
        XCTAssertEqual(spk.spoken, ["You have three bullets on today's page."])
        XCTAssertTrue(result.hasPrefix("Spoke:"))
        XCTAssertTrue(result.contains("You have three bullets"))
        XCTAssertTrue(actions.isEmpty, "speak must not record an undo-able action")
        XCTAssertTrue(MockURLProtocol.requests.isEmpty, "speak must not hit the network")
    }

    func testSpeakRejectsEmptyText() async throws {
        let spk = RecordingSpeaker()
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "speak",
            input: ["text": ""],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            speaker: spk.say,
            actions: &actions
        )
        XCTAssertEqual(result, "Error: speak requires non-empty text.")
        XCTAssertTrue(spk.spoken.isEmpty)
    }

    func testSpeakTrimsWhitespaceAndRejectsWhitespaceOnly() async throws {
        let spk = RecordingSpeaker()
        var actions: [NotionTools.ToolAction] = []
        let result = try await NotionTools.execute(
            name: "speak",
            input: ["text": "   \n\t  \n"],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            speaker: spk.say,
            actions: &actions
        )
        XCTAssertEqual(result, "Error: speak requires non-empty text.")
        XCTAssertTrue(spk.spoken.isEmpty, "whitespace-only text must not reach the synthesizer")
    }

    func testSpeakTruncatesEchoedTextInToolResult() async throws {
        let spk = RecordingSpeaker()
        var actions: [NotionTools.ToolAction] = []
        let longText = String(repeating: "A", count: 200)
        let result = try await NotionTools.execute(
            name: "speak",
            input: ["text": longText],
            client: client,
            defaultParentPageId: nil,
            transcript: "",
            speaker: spk.say,
            actions: &actions
        )
        XCTAssertEqual(spk.spoken, [longText], "synthesizer must receive the full text")
        // The tool_result echo is truncated so Claude's context isn't blown by a
        // 10,000-char TTS dump.
        XCTAssertLessThanOrEqual(result.count, "Spoke: \"\"".count + 60)
    }

    func testSpeakToolDefinitionHasRequiredTextSchema() {
        let speakDef = NotionTools.definitions.first { ($0["name"] as? String) == "speak" }
        let def = try! XCTUnwrap(speakDef)
        let schema = def["input_schema"] as! [String: Any]
        let required = schema["required"] as? [String] ?? []
        XCTAssertEqual(required, ["text"])
        let props = schema["properties"] as? [String: Any] ?? [:]
        XCTAssertNotNil(props["text"])
    }
}
