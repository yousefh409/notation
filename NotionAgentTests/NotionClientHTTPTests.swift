import XCTest
@testable import NotionAgent

final class NotionClientHTTPTests: XCTestCase {

    private var client: NotionClient!

    override func setUp() {
        super.setUp()
        MockURLProtocol.reset()
        let session = MockURLProtocol.makeSession()
        client = NotionClient(session: session, tokenProvider: { "test-token" })
    }

    override func tearDown() {
        MockURLProtocol.reset()
        client = nil
        super.tearDown()
    }

    // MARK: - Auth / request shape

    func testThrowsNotAuthenticatedWhenTokenMissing() async {
        let noAuth = NotionClient(session: MockURLProtocol.makeSession(), tokenProvider: { nil })
        MockURLProtocol.handler = { _ in (200, Data()) }
        do {
            _ = try await noAuth.searchPages(query: "x")
            XCTFail("expected NotionError.notAuthenticated")
        } catch NotionClient.NotionError.notAuthenticated {
            // ok
        } catch {
            XCTFail("wrong error: \(error)")
        }
        XCTAssertTrue(MockURLProtocol.requests.isEmpty, "must short-circuit before network")
    }

    func testSendsCorrectHeadersAndPath() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        _ = try await client.searchPages(query: "x")
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.url?.absoluteString, "https://api.notion.com/v1/search")
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Notion-Version"), "2022-06-28")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    // MARK: - searchPages

    func testSearchPagesParsesResults() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "results": [
                    [
                        "id": "id-1",
                        "properties": [
                            "title": ["title": [["plain_text": "First"]]],
                        ],
                    ],
                    [
                        "id": "id-2",
                        "properties": [
                            "Name": ["title": [["text": ["content": "Second"]]]],
                        ],
                    ],
                ],
            ]))
        }
        let results = try await client.searchPages(query: "hi")
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results[0].id, "id-1")
        XCTAssertEqual(results[0].title, "First")
        XCTAssertEqual(results[1].id, "id-2")
        XCTAssertEqual(results[1].title, "Second")
    }

    func testSearchPagesFallsBackToUntitledWhenNoTitleString() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "results": [
                    ["id": "id-1", "properties": ["Name": ["title": []]]],
                ],
            ]))
        }
        let results = try await client.searchPages(query: "x")
        XCTAssertEqual(results.first?.title, "(untitled)")
    }

    func testSearchPagesDropsResultsMissingID() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "results": [
                    ["properties": ["Name": ["title": [["plain_text": "no id"]]]]],
                    ["id": "has-id"],
                ],
            ]))
        }
        let results = try await client.searchPages(query: "x")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.id, "has-id")
    }

    func testSearchPagesEmptyResultsIsEmptyArray() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        let results = try await client.searchPages(query: "x")
        XCTAssertTrue(results.isEmpty)
    }

    func testSearchPagesSendsQueryAndFilterInBody() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        _ = try await client.searchPages(query: "rocket science", limit: 7)
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        XCTAssertEqual(body["query"] as? String, "rocket science")
        XCTAssertEqual(body["page_size"] as? Int, 7)
        let filter = body["filter"] as? [String: Any]
        XCTAssertEqual(filter?["property"] as? String, "object")
        XCTAssertEqual(filter?["value"] as? String, "page")
    }

    // MARK: - listRecentPages

    func testListRecentPagesSendsSortDescending() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["results": []])) }
        _ = try await client.listRecentPages(limit: 20)
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        XCTAssertEqual(body["page_size"] as? Int, 20)
        let sort = body["sort"] as? [String: Any]
        XCTAssertEqual(sort?["direction"] as? String, "descending")
        XCTAssertEqual(sort?["timestamp"] as? String, "last_edited_time")
    }

    func testListRecentPagesReturnsURLAsWell() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "results": [
                    [
                        "id": "p-1",
                        "url": "https://notion.so/p1",
                        "properties": ["Name": ["title": [["plain_text": "Recent"]]]],
                    ],
                ],
            ]))
        }
        let results = try await client.listRecentPages()
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.url, "https://notion.so/p1")
    }

    // MARK: - createPage

    func testCreatePageUnderPageParentSendsTitleAndReturnsIDAndURL() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data(["id": "newid", "url": "https://notion.so/newid"]))
        }

        let (id, url) = try await client.createPage(
            parentId: "abcd",
            parentIsDatabase: false,
            title: "New Doc",
            childBlocks: []
        )

        XCTAssertEqual(id, "newid")
        XCTAssertEqual(url, "https://notion.so/newid")
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.httpMethod, "POST")
        XCTAssertEqual(req.url?.absoluteString, "https://api.notion.com/v1/pages")

        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        let parent = body["parent"] as? [String: Any]
        XCTAssertEqual(parent?["type"] as? String, "page_id")
        XCTAssertEqual(parent?["page_id"] as? String, "abcd")

        let props = body["properties"] as? [String: Any]
        let titleProp = props?["title"] as? [String: Any]
        let titleArr = titleProp?["title"] as? [[String: Any]]
        let textObj = (titleArr?.first?["text"] as? [String: Any])
        XCTAssertEqual(textObj?["content"] as? String, "New Doc")

        XCTAssertNil(body["children"], "no children omitted when empty")
    }

    func testCreatePageUnderDatabaseParentUsesNamePropAndDatabaseID() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data(["id": "x", "url": "u"]))
        }
        _ = try await client.createPage(
            parentId: "dbid",
            parentIsDatabase: true,
            title: "Row",
            childBlocks: []
        )
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        let parent = body["parent"] as? [String: Any]
        XCTAssertEqual(parent?["type"] as? String, "database_id")
        XCTAssertEqual(parent?["database_id"] as? String, "dbid")
        let props = body["properties"] as? [String: Any]
        XCTAssertNotNil(props?["Name"])
        XCTAssertNil(props?["title"])
    }

    func testCreatePageIncludesChildrenWhenProvided() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["id": "x", "url": "u"])) }
        _ = try await client.createPage(
            parentId: "p",
            parentIsDatabase: false,
            title: "T",
            childBlocks: [NotionClient.paragraph("hello")]
        )
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        let children = body["children"] as? [[String: Any]]
        XCTAssertEqual(children?.count, 1)
        XCTAssertEqual(children?.first?["type"] as? String, "paragraph")
    }

    func testCreatePageDefaultsToEmptyStringsWhenResponseMissesFields() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["foo": "bar"])) }
        let (id, url) = try await client.createPage(
            parentId: "p", parentIsDatabase: false, title: "T", childBlocks: []
        )
        XCTAssertEqual(id, "")
        XCTAssertEqual(url, "")
    }

    // MARK: - appendBlocks

    func testAppendBlocksReturnsCreatedBlockIDs() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "results": [["id": "b1"], ["id": "b2"], ["nope": "no-id"]],
            ]))
        }
        let ids = try await client.appendBlocks(to: "parent", blocks: [NotionClient.paragraph("hi")])
        XCTAssertEqual(ids, ["b1", "b2"])
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.httpMethod, "PATCH")
        XCTAssertEqual(req.url?.absoluteString, "https://api.notion.com/v1/blocks/parent/children")
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        XCTAssertNotNil(body["children"])
    }

    func testAppendBlocksEmptyResultsReturnsEmptyArray() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data([:])) }
        let ids = try await client.appendBlocks(to: "p", blocks: [])
        XCTAssertTrue(ids.isEmpty)
    }

    // MARK: - archivePage / deleteBlock

    func testArchivePageSendsPATCHWithArchivedTrue() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["archived": true])) }
        try await client.archivePage(id: "page-1")
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.httpMethod, "PATCH")
        XCTAssertEqual(req.url?.absoluteString, "https://api.notion.com/v1/pages/page-1")
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        XCTAssertEqual(body["archived"] as? Bool, true)
    }

    func testDeleteBlockSendsDELETE() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data([:])) }
        try await client.deleteBlock(id: "b1")
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.httpMethod, "DELETE")
        XCTAssertEqual(req.url?.absoluteString, "https://api.notion.com/v1/blocks/b1")
    }

    // MARK: - readBlock

    func testReadBlockReturnsTypeTextAndParentPageID() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "type": "paragraph",
                "paragraph": ["rich_text": [["plain_text": "hello"]]],
                "parent": ["type": "page_id", "page_id": "page-xyz"],
            ]))
        }
        let result = try await client.readBlock(id: "b1")
        XCTAssertEqual(result.type, "paragraph")
        XCTAssertEqual(result.text, "hello")
        XCTAssertEqual(result.parentPageId, "page-xyz")
    }

    func testReadBlockParentNilWhenNotPage() async throws {
        MockURLProtocol.handler = { _ in
            (200, JSONFixture.data([
                "type": "paragraph",
                "paragraph": ["rich_text": [["plain_text": "x"]]],
                "parent": ["type": "workspace"],
            ]))
        }
        let result = try await client.readBlock(id: "b1")
        XCTAssertNil(result.parentPageId)
    }

    // MARK: - updateBlockText

    func testUpdateBlockTextBuildsCorrectRichTextBody() async throws {
        MockURLProtocol.handler = { _ in (200, JSONFixture.data(["id": "b1"])) }
        _ = try await client.updateBlockText(id: "b1", type: "heading_2", text: "New Heading")
        let req = try XCTUnwrap(MockURLProtocol.requests.first)
        XCTAssertEqual(req.httpMethod, "PATCH")
        XCTAssertEqual(req.url?.absoluteString, "https://api.notion.com/v1/blocks/b1")
        let body = try XCTUnwrap(JSONFixture.bodyJSON(of: req))
        let h2 = body["heading_2"] as? [String: Any]
        let rich = h2?["rich_text"] as? [[String: Any]]
        XCTAssertEqual(rich?.count, 1)
        let text = rich?.first?["text"] as? [String: Any]
        XCTAssertEqual(text?["content"] as? String, "New Heading")
    }

    // MARK: - readPage / readPageDetailed

    func testReadPageDetailedReturnsTitleURLBlocksIndex() async throws {
        // First request: GET /pages/:id
        // Second request: GET /blocks/:id/children?page_size=100
        // (InstructionsLoader toggle scan may issue further requests for toggle children)
        let pageJSON: [String: Any] = [
            "url": "https://notion.so/page",
            "properties": ["title": ["title": [["plain_text": "My Page"]]]],
        ]
        let childrenJSON: [String: Any] = [
            "results": [
                [
                    "id": "blk-1", "type": "paragraph",
                    "paragraph": ["rich_text": [["plain_text": "first para"]]],
                ],
                [
                    "id": "blk-2", "type": "bulleted_list_item",
                    "bulleted_list_item": ["rich_text": [["plain_text": "item"]]],
                ],
            ],
            "has_more": false,
        ]

        MockURLProtocol.handler = { req in
            if req.url?.path == "/v1/pages/pg" { return (200, JSONFixture.data(pageJSON)) }
            if req.url?.path == "/v1/blocks/pg/children" { return (200, JSONFixture.data(childrenJSON)) }
            return (404, Data())
        }

        let result = try await client.readPageDetailed(id: "pg")
        XCTAssertEqual(result.title, "My Page")
        XCTAssertEqual(result.url, "https://notion.so/page")
        XCTAssertNil(result.instructions, "no toggle present → no instructions")
        XCTAssertTrue(result.text.contains("first para"))
        XCTAssertTrue(result.text.contains("• item"))
        XCTAssertEqual(result.blocks.count, 2)
        XCTAssertEqual(result.blocks[0].id, "blk-1")
        XCTAssertEqual(result.blocks[0].type, "paragraph")
        XCTAssertEqual(result.blocks[0].snippet, "first para")
    }

    func testReadPageDetailedExtractsAgentInstructionsFromToggle() async throws {
        let pageJSON: [String: Any] = [
            "url": "https://notion.so/page",
            "properties": ["title": ["title": [["plain_text": "Rules"]]]],
        ]
        let topChildren: [String: Any] = [
            "results": [
                [
                    "id": "tog-1", "type": "toggle",
                    "toggle": ["rich_text": [["plain_text": "🤖 Agent instructions"]]],
                ],
            ],
            "has_more": false,
        ]
        let toggleChildren: [String: Any] = [
            "results": [
                [
                    "id": "inner-1", "type": "paragraph",
                    "paragraph": ["rich_text": [["plain_text": "Always reply in Spanish."]]],
                ],
            ],
            "has_more": false,
        ]
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            if p == "/v1/pages/pg" { return (200, JSONFixture.data(pageJSON)) }
            if p == "/v1/blocks/pg/children" { return (200, JSONFixture.data(topChildren)) }
            if p == "/v1/blocks/tog-1/children" { return (200, JSONFixture.data(toggleChildren)) }
            return (404, Data())
        }

        let result = try await client.readPageDetailed(id: "pg")
        XCTAssertEqual(result.instructions, "Always reply in Spanish.")
    }

    // MARK: - Inherited agent instructions

    /// Builds a page fixture with the given title, optional parent_id, and (optionally) a
    /// toggle-based "🤖 Agent instructions" block at the top.
    private func instructionsFixture(
        pageId: String,
        title: String,
        parentPageId: String?,
        instructionsText: String?,
        toggleId: String
    ) -> (page: [String: Any], topChildren: [String: Any], toggleChildren: [String: Any]) {
        var page: [String: Any] = [
            "url": "https://notion.so/\(pageId)",
            "properties": ["title": ["title": [["plain_text": title]]]],
        ]
        if let parentPageId {
            page["parent"] = ["type": "page_id", "page_id": parentPageId]
        } else {
            page["parent"] = ["type": "workspace", "workspace": true]
        }
        var topResults: [[String: Any]] = []
        if instructionsText != nil {
            topResults.append([
                "id": toggleId, "type": "toggle",
                "toggle": ["rich_text": [["plain_text": "🤖 Agent instructions"]]],
            ])
        }
        let topChildren: [String: Any] = ["results": topResults, "has_more": false]
        let toggleChildren: [String: Any] = [
            "results": [
                ["id": "\(toggleId)-inner", "type": "paragraph",
                 "paragraph": ["rich_text": [["plain_text": instructionsText ?? ""]]]],
            ],
            "has_more": false,
        ]
        return (page, topChildren, toggleChildren)
    }

    func testInstructionsInheritFromGrandparent() async throws {
        // Tree: grandparent ("Workspace") → parent ("Area") → leaf ("Note")
        // Only grandparent carries instructions. Leaf should inherit them.
        let grand = instructionsFixture(
            pageId: "gp", title: "Workspace", parentPageId: nil,
            instructionsText: "Write in past tense.", toggleId: "tog-gp"
        )
        let parent = instructionsFixture(
            pageId: "pp", title: "Area", parentPageId: "gp",
            instructionsText: nil, toggleId: "tog-pp"
        )
        let leaf = instructionsFixture(
            pageId: "leaf", title: "Note", parentPageId: "pp",
            instructionsText: nil, toggleId: "tog-leaf"
        )

        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            switch p {
            case "/v1/pages/gp": return (200, JSONFixture.data(grand.page))
            case "/v1/pages/pp": return (200, JSONFixture.data(parent.page))
            case "/v1/pages/leaf": return (200, JSONFixture.data(leaf.page))
            case "/v1/blocks/gp/children": return (200, JSONFixture.data(grand.topChildren))
            case "/v1/blocks/pp/children": return (200, JSONFixture.data(parent.topChildren))
            case "/v1/blocks/leaf/children": return (200, JSONFixture.data(leaf.topChildren))
            case "/v1/blocks/tog-gp/children": return (200, JSONFixture.data(grand.toggleChildren))
            default: return (404, Data())
            }
        }

        let result = try await client.readPageDetailed(id: "leaf")
        // Only one source (grandparent) → raw text, no "From ..." header
        XCTAssertEqual(result.instructions, "Write in past tense.")
    }

    func testInstructionsCombineRootAndLeafInRootToLeafOrder() async throws {
        // grandparent: "Always cite sources."
        // leaf: "Keep it under 3 bullets."
        // Combined fragment must list grandparent first, then leaf.
        let grand = instructionsFixture(
            pageId: "gp", title: "Root", parentPageId: nil,
            instructionsText: "Always cite sources.", toggleId: "tog-gp"
        )
        let parent = instructionsFixture(
            pageId: "pp", title: "Area", parentPageId: "gp",
            instructionsText: nil, toggleId: "tog-pp"
        )
        let leaf = instructionsFixture(
            pageId: "leaf", title: "Today", parentPageId: "pp",
            instructionsText: "Keep it under 3 bullets.", toggleId: "tog-leaf"
        )

        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            switch p {
            case "/v1/pages/gp": return (200, JSONFixture.data(grand.page))
            case "/v1/pages/pp": return (200, JSONFixture.data(parent.page))
            case "/v1/pages/leaf": return (200, JSONFixture.data(leaf.page))
            case "/v1/blocks/gp/children": return (200, JSONFixture.data(grand.topChildren))
            case "/v1/blocks/pp/children": return (200, JSONFixture.data(parent.topChildren))
            case "/v1/blocks/leaf/children": return (200, JSONFixture.data(leaf.topChildren))
            case "/v1/blocks/tog-gp/children": return (200, JSONFixture.data(grand.toggleChildren))
            case "/v1/blocks/tog-leaf/children": return (200, JSONFixture.data(leaf.toggleChildren))
            default: return (404, Data())
            }
        }

        let out = try await client.readPageDetailed(id: "leaf").instructions
        let fragment = try XCTUnwrap(out)
        XCTAssertTrue(fragment.contains("From \"Root\""))
        XCTAssertTrue(fragment.contains("From \"Today\""))
        XCTAssertTrue(fragment.contains("Always cite sources."))
        XCTAssertTrue(fragment.contains("Keep it under 3 bullets."))
        // Root appears before leaf so leaf-wins precedence is natural.
        let rootIdx = fragment.range(of: "Always cite sources.")!.lowerBound
        let leafIdx = fragment.range(of: "Keep it under 3 bullets.")!.lowerBound
        XCTAssertLessThan(rootIdx, leafIdx)
    }

    func testInstructionsStopAtDatabaseParent() async throws {
        // If a page is inside a database (not a page), the walk must stop there.
        let leaf: [String: Any] = [
            "url": "https://notion.so/l",
            "parent": ["type": "database_id", "database_id": "db-123"],
            "properties": ["Name": ["title": [["plain_text": "Row"]]]],
        ]
        let topChildren: [String: Any] = [
            "results": [[
                "id": "tog-leaf", "type": "toggle",
                "toggle": ["rich_text": [["plain_text": "🤖 Agent instructions"]]],
            ]],
            "has_more": false,
        ]
        let toggleChildren: [String: Any] = [
            "results": [["id": "x", "type": "paragraph",
                         "paragraph": ["rich_text": [["plain_text": "Row rule."]]]]],
            "has_more": false,
        ]
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            switch p {
            case "/v1/pages/leaf": return (200, JSONFixture.data(leaf))
            case "/v1/blocks/leaf/children": return (200, JSONFixture.data(topChildren))
            case "/v1/blocks/tog-leaf/children": return (200, JSONFixture.data(toggleChildren))
            default:
                XCTFail("unexpected request: \(p)")
                return (404, Data())
            }
        }
        let out = try await client.readPageDetailed(id: "leaf").instructions
        XCTAssertEqual(out, "Row rule.")
    }

    func testInstructionsReachTopOfDeepChain() async throws {
        // Leaf is L0, nested 7 levels under P7. Only P7 carries rules.
        // No depth cap — walk must reach the top and surface P7's rule.
        let leaf = instructionsFixture(
            pageId: "L0", title: "L0", parentPageId: "P1",
            instructionsText: nil, toggleId: "tog-L0"
        )
        let p1 = instructionsFixture(pageId: "P1", title: "P1", parentPageId: "P2", instructionsText: nil, toggleId: "tog-P1")
        let p2 = instructionsFixture(pageId: "P2", title: "P2", parentPageId: "P3", instructionsText: nil, toggleId: "tog-P2")
        let p3 = instructionsFixture(pageId: "P3", title: "P3", parentPageId: "P4", instructionsText: nil, toggleId: "tog-P3")
        let p4 = instructionsFixture(pageId: "P4", title: "P4", parentPageId: "P5", instructionsText: nil, toggleId: "tog-P4")
        let p5 = instructionsFixture(pageId: "P5", title: "P5", parentPageId: "P6", instructionsText: nil, toggleId: "tog-P5")
        let p6 = instructionsFixture(pageId: "P6", title: "P6", parentPageId: "P7", instructionsText: nil, toggleId: "tog-P6")
        let p7 = instructionsFixture(pageId: "P7", title: "P7", parentPageId: nil, instructionsText: "Deep rule.", toggleId: "tog-P7")

        let fixtures: [(String, (page: [String: Any], topChildren: [String: Any], toggleChildren: [String: Any]))] = [
            ("L0", leaf), ("P1", p1), ("P2", p2), ("P3", p3),
            ("P4", p4), ("P5", p5), ("P6", p6), ("P7", p7),
        ]
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            for (id, f) in fixtures {
                if p == "/v1/pages/\(id)" { return (200, JSONFixture.data(f.page)) }
                if p == "/v1/blocks/\(id)/children" { return (200, JSONFixture.data(f.topChildren)) }
            }
            if p == "/v1/blocks/tog-P7/children" { return (200, JSONFixture.data(p7.toggleChildren)) }
            return (404, Data())
        }

        let out = try await client.readPageDetailed(id: "L0").instructions
        XCTAssertEqual(out, "Deep rule.", "deep ancestor's rule must still surface — no depth cap")
    }

    func testInstructionsGuardAgainstParentCycle() async throws {
        // Self-referential / cyclic parent links must not loop forever.
        let a = instructionsFixture(
            pageId: "A", title: "A", parentPageId: "B",
            instructionsText: "From A.", toggleId: "tog-A"
        )
        let b = instructionsFixture(
            pageId: "B", title: "B", parentPageId: "A",   // cycle
            instructionsText: nil, toggleId: "tog-B"
        )
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            switch p {
            case "/v1/pages/A": return (200, JSONFixture.data(a.page))
            case "/v1/pages/B": return (200, JSONFixture.data(b.page))
            case "/v1/blocks/A/children": return (200, JSONFixture.data(a.topChildren))
            case "/v1/blocks/B/children": return (200, JSONFixture.data(b.topChildren))
            case "/v1/blocks/tog-A/children": return (200, JSONFixture.data(a.toggleChildren))
            default: return (404, Data())
            }
        }
        let out = try await client.readPageDetailed(id: "A").instructions
        XCTAssertEqual(out, "From A.", "must break cycle after revisiting A")
    }

    func testFetchAgentInstructionsInheritsFromParent() async throws {
        // The standalone fetcher (used by append_blocks) should also walk.
        let parent = instructionsFixture(
            pageId: "pp", title: "Project", parentPageId: nil,
            instructionsText: "No emojis on this project.", toggleId: "tog-pp"
        )
        let leaf = instructionsFixture(
            pageId: "leaf", title: "Note", parentPageId: "pp",
            instructionsText: nil, toggleId: "tog-leaf"
        )
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            switch p {
            case "/v1/pages/pp": return (200, JSONFixture.data(parent.page))
            case "/v1/pages/leaf": return (200, JSONFixture.data(leaf.page))
            case "/v1/blocks/pp/children": return (200, JSONFixture.data(parent.topChildren))
            case "/v1/blocks/leaf/children": return (200, JSONFixture.data(leaf.topChildren))
            case "/v1/blocks/tog-pp/children": return (200, JSONFixture.data(parent.toggleChildren))
            default: return (404, Data())
            }
        }
        let instr = try await client.fetchAgentInstructions(forPageId: "leaf")
        XCTAssertEqual(instr, "No emojis on this project.")
    }

    func testReadPagePaginatesWhenHasMore() async throws {
        let pageJSON: [String: Any] = [
            "url": "https://notion.so/p",
            "properties": ["title": ["title": [["plain_text": "Paged"]]]],
        ]
        let page1: [String: Any] = [
            "results": [
                ["id": "b1", "type": "paragraph", "paragraph": ["rich_text": [["plain_text": "A"]]]],
            ],
            "has_more": true,
            "next_cursor": "CURSOR",
        ]
        let page2: [String: Any] = [
            "results": [
                ["id": "b2", "type": "paragraph", "paragraph": ["rich_text": [["plain_text": "B"]]]],
            ],
            "has_more": false,
        ]
        MockURLProtocol.handler = { req in
            let p = req.url?.path ?? ""
            let q = req.url?.query ?? ""
            if p == "/v1/pages/pg" { return (200, JSONFixture.data(pageJSON)) }
            if p == "/v1/blocks/pg/children" {
                return (200, JSONFixture.data(q.contains("start_cursor=CURSOR") ? page2 : page1))
            }
            return (404, Data())
        }
        let result = try await client.readPageDetailed(id: "pg")
        XCTAssertEqual(result.blocks.map { $0.id }, ["b1", "b2"])
    }

    // MARK: - HTTP error surfaces as NotionError.http

    func testNon2xxStatusThrowsHTTPError() async {
        MockURLProtocol.handler = { _ in (404, Data("not found".utf8)) }
        do {
            _ = try await client.searchPages(query: "x")
            XCTFail("expected throw")
        } catch NotionClient.NotionError.http(let code, let body) {
            XCTAssertEqual(code, 404)
            XCTAssertEqual(body, "not found")
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testHTTP5xxIsAlsoReported() async {
        MockURLProtocol.handler = { _ in (500, Data("boom".utf8)) }
        do {
            _ = try await client.appendBlocks(to: "p", blocks: [])
            XCTFail("expected throw")
        } catch NotionClient.NotionError.http(let code, _) {
            XCTAssertEqual(code, 500)
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testTransportErrorPropagates() async {
        struct Boom: Error {}
        MockURLProtocol.handler = { _ in throw Boom() }
        do {
            _ = try await client.searchPages(query: "x")
            XCTFail("expected throw")
        } catch {
            // either Boom (via URLError wrapper) or whichever error URLSession surfaces — that's fine
            XCTAssertNotNil(error)
        }
    }
}
