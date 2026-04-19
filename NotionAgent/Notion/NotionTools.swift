import Foundation

/// Tool definitions exposed to Claude + dispatcher that runs them against Notion.
enum NotionTools {

    /// An externally visible action the dispatcher performed (for notifications etc.).
    struct ToolAction {
        let label: String
        let url: String
        /// Rich record for the ActionLog (undo/history). `nil` for read-only tools.
        let logEntry: ActionLog.Entry?
    }

    /// JSON Schemas for each tool. Passed to Claude as the `tools` array.
    static let definitions: [[String: Any]] = [
        [
            "name": "search_pages",
            "description": "Search Notion pages by title/keywords. Use when the user refers to an existing page vaguely ('my book notes', 'the planning doc'). Returns up to 5 matches with their page IDs and titles.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "query": ["type": "string", "description": "Freeform search query (partial title is fine)."]
                ],
                "required": ["query"],
            ],
        ],
        [
            "name": "list_recent_pages",
            "description": "List the user's most recently edited Notion pages, newest first. Useful when the user says 'the doc I just edited', 'my latest notes', or you need to pick a likely-relevant page without a clear title.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "limit": ["type": "integer", "description": "Max pages to return (default 10, max 30)."]
                ],
            ],
        ],
        [
            "name": "read_page",
            "description": "Fetch a page's title, plain-text content, and any '🤖 Agent instructions' toggle content found on it. ALWAYS call this before making non-trivial edits to an existing page so you respect its per-page instructions and don't duplicate existing content.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "page_id": ["type": "string", "description": "Notion page ID or URL."],
                ],
                "required": ["page_id"],
            ],
        ],
        [
            "name": "create_page",
            "description": "Create a new Notion page as a child of a parent page (or the user's default notes page if parent_id is omitted). Use for 'make a new notes page', 'start a doc for X'.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "description": "Title of the new page."],
                    "parent_id": ["type": "string", "description": "Optional parent page ID. If omitted, the user's default notes parent is used."],
                    "blocks": [
                        "type": "array",
                        "description": "Optional initial content blocks for the page.",
                        "items": blockSchema,
                    ],
                ],
                "required": ["title"],
            ],
        ],
        [
            "name": "update_block",
            "description": "Rewrite the text of a single existing block in place. Use for voice edits like 'fix that typo', 'rewrite the last bullet to say …', or 'change that paragraph to …'. You'll need the block's ID — call read_page first to find it, or search for the text. Supports paragraph, heading_1/2/3, bulleted_list_item, numbered_list_item, to_do, quote, callout, toggle, and code blocks.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "block_id": ["type": "string", "description": "Notion block ID to rewrite."],
                    "text": ["type": "string", "description": "New plain-text content for the block."],
                ],
                "required": ["block_id", "text"],
            ],
        ],
        [
            "name": "append_blocks",
            "description": "Append content blocks to an existing Notion page. Use for 'add this to my notes', 'take a note on this', 'append to [page]'. Prefer calling read_page first if you're unsure whether the page already covers this content.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "page_id": ["type": "string", "description": "The Notion page ID to append to."],
                    "blocks": [
                        "type": "array",
                        "description": "Content blocks to append.",
                        "items": blockSchema,
                    ],
                ],
                "required": ["page_id", "blocks"],
            ],
        ],
        [
            "name": "speak",
            "description": "Answer the user out loud via text-to-speech. Call this ONLY when the user asked a question they need spoken back — e.g. 'what's on my daily page?', 'how many todos do I have left?', 'read me my notes on X'. Do NOT call for write-confirmations ('note added', 'page created') — a silent toast already covers those. Keep the spoken text short (1–3 sentences), conversational, and free of markdown or block IDs. You may still issue a brief final text reply after speaking; it will also appear as a toast.",
            "input_schema": [
                "type": "object",
                "properties": [
                    "text": ["type": "string", "description": "The exact words to say aloud. Plain prose only — no markdown, bullets, or URLs."],
                ],
                "required": ["text"],
            ],
        ],
    ]

    /// Compact block schema the agent produces; we translate to Notion's block JSON.
    private static var blockSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "type": [
                    "type": "string",
                    "enum": ["paragraph", "heading", "bullet", "quote", "bookmark"],
                ],
                "text": ["type": "string", "description": "Text content for the block (required for paragraph, heading, bullet, quote)."],
                "level": ["type": "integer", "description": "Heading level 1-3 when type=heading."],
                "url": ["type": "string", "description": "URL when type=bookmark."],
            ],
            "required": ["type"],
        ]
    }

    /// User-supplied gate called before any write (create/append). Returns true to
    /// proceed, false to skip. Default = always approve.
    typealias WriteApprover = (_ summary: String) async -> Bool

    /// Called by the `speak` tool. Default synthesizes via the shared TTS engine;
    /// tests inject a closure that captures the text.
    typealias Speaker = (_ text: String) -> Void

    /// Executes a single tool call from Claude. Returns a short string for the tool_result
    /// and appends any user-visible actions (created/updated pages) to `actions`.
    static func execute(
        name: String,
        input: [String: Any],
        client: NotionClient,
        defaultParentPageId: String?,
        transcript: String,
        approver: WriteApprover = { _ in true },
        speaker: @escaping Speaker = { SpeechSynthesizer.shared.speak($0) },
        actions: inout [ToolAction]
    ) async throws -> String {
        switch name {
        case "search_pages":
            let q = (input["query"] as? String) ?? ""
            let results = try await client.searchPages(query: q)
            if results.isEmpty { return "No matching pages." }
            return results.enumerated().map { "\($0 + 1). \($1.title) — id=\($1.id)" }.joined(separator: "\n")

        case "list_recent_pages":
            let n = max(1, min(30, (input["limit"] as? Int) ?? 10))
            let results = try await client.listRecentPages(limit: n)
            if results.isEmpty { return "No pages found." }
            return results.enumerated().map { "\($0 + 1). \($1.title) — id=\($1.id)" }.joined(separator: "\n")

        case "read_page":
            let pageInput = (input["page_id"] as? String) ?? ""
            guard let pageId = NotionClient.normalizePageId(pageInput) else {
                return "Error: invalid page_id."
            }
            let page = try await client.readPageDetailed(id: pageId)
            var out = "TITLE: \(page.title)\nURL: \(page.url)\n"
            if let instr = page.instructions {
                out += "\nPAGE-SPECIFIC AGENT INSTRUCTIONS:\n\(instr)\n"
            }
            out += "\nCONTENT:\n\(page.text.isEmpty ? "(empty)" : page.text)"
            if !page.blocks.isEmpty {
                out += "\n\nBLOCK INDEX (for update_block — id, type, snippet):\n"
                out += page.blocks.enumerated().map { idx, b in
                    "\(idx + 1). id=\(b.id)  type=\(b.type)  \"\(b.snippet)\""
                }.joined(separator: "\n")
            }
            return out

        case "create_page":
            let title = (input["title"] as? String) ?? "Untitled"
            let parentInput = (input["parent_id"] as? String) ?? defaultParentPageId ?? ""
            guard let parentId = NotionClient.normalizePageId(parentInput) else {
                return "Error: no parent_id provided and no default parent is set in Settings."
            }
            let notionBlocks = translateBlocks(input["blocks"] as? [[String: Any]] ?? [])
            let summary = "Create page \"\(title)\" (\(notionBlocks.count) blocks)"
            if await approver(summary) == false {
                return "User declined: \(summary). Do not retry without new instruction."
            }
            let (pageId, url) = try await client.createPage(
                parentId: parentId,
                parentIsDatabase: false,
                title: title,
                childBlocks: notionBlocks
            )
            let entry = ActionLog.Entry(
                id: UUID().uuidString,
                timestamp: Date(),
                kind: .createdPage,
                pageId: pageId,
                pageUrl: url,
                title: title,
                appendedBlockIds: [],
                transcript: transcript
            )
            actions.append(ToolAction(label: "Created \(title)", url: url, logEntry: entry))
            return "Created page \"\(title)\" (id=\(pageId)) at \(url)"

        case "update_block":
            let blockInput = (input["block_id"] as? String) ?? ""
            let newText = (input["text"] as? String) ?? ""
            guard !blockInput.isEmpty, !newText.isEmpty else {
                return "Error: update_block requires block_id and non-empty text."
            }
            let existing: (type: String, text: String, parentPageId: String?)
            do {
                existing = try await client.readBlock(id: blockInput)
            } catch {
                return "Error reading block: \(error.localizedDescription)"
            }
            let supported: Set<String> = [
                "paragraph", "heading_1", "heading_2", "heading_3",
                "bulleted_list_item", "numbered_list_item", "to_do",
                "quote", "callout", "toggle", "code",
            ]
            guard supported.contains(existing.type) else {
                return "Error: block type \"\(existing.type)\" cannot be text-updated. Use append_blocks to add new content instead."
            }
            let summary = "Rewrite \(existing.type) block to: \"\(newText.prefix(80))\""
            if await approver(summary) == false {
                return "User declined: \(summary). Do not retry without new instruction."
            }
            _ = try await client.updateBlockText(id: blockInput, type: existing.type, text: newText)

            let pageId = existing.parentPageId ?? ""
            var pageTitle = "page"
            var pageUrl = ""
            if !pageId.isEmpty, let page = try? await client.readPage(id: pageId, maxChars: 0) {
                pageTitle = page.title
                pageUrl = page.url
            }
            let entry = ActionLog.Entry(
                id: UUID().uuidString,
                timestamp: Date(),
                kind: .updatedBlock,
                pageId: pageId,
                pageUrl: pageUrl,
                title: pageTitle,
                appendedBlockIds: [],
                transcript: transcript,
                updatedBlockId: blockInput,
                previousBlockText: existing.text,
                previousBlockType: existing.type
            )
            actions.append(ToolAction(label: "Edited block on \(pageTitle)", url: pageUrl, logEntry: entry))
            return "Updated block \(blockInput) on page \"\(pageTitle)\"."

        case "append_blocks":
            let pageInput = (input["page_id"] as? String) ?? ""
            guard let pageId = NotionClient.normalizePageId(pageInput) else {
                return "Error: invalid page_id."
            }
            let notionBlocks = translateBlocks(input["blocks"] as? [[String: Any]] ?? [])
            let summary = "Append \(notionBlocks.count) block(s) to page \(pageId)"
            if await approver(summary) == false {
                return "User declined: \(summary). Do not retry without new instruction."
            }
            let appendedIds = try await client.appendBlocks(to: pageId, blocks: notionBlocks)

            // Best-effort: fetch instructions + title/URL for post-hoc visibility.
            var url = ""
            var pageTitle = ""
            var instructionsNote = ""
            if let page = try? await client.readPage(id: pageId, maxChars: 0) {
                url = page.url
                pageTitle = page.title
                if let instr = page.instructions {
                    instructionsNote = "\nNote: this page has agent instructions: \(instr.prefix(300))"
                }
            }
            let entry = ActionLog.Entry(
                id: UUID().uuidString,
                timestamp: Date(),
                kind: .appendedBlocks,
                pageId: pageId,
                pageUrl: url,
                title: pageTitle.isEmpty ? "page" : pageTitle,
                appendedBlockIds: appendedIds,
                transcript: transcript
            )
            let label = "Updated \(pageTitle.isEmpty ? "page" : pageTitle)"
            actions.append(ToolAction(label: label, url: url, logEntry: entry))
            return "Appended \(notionBlocks.count) block(s) to page \(pageId).\(instructionsNote)"

        case "speak":
            let text = (input["text"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else {
                return "Error: speak requires non-empty text."
            }
            speaker(text)
            return "Spoke: \"\(text.prefix(60))\""

        default:
            return "Unknown tool: \(name)"
        }
    }

    private static func translateBlocks(_ raw: [[String: Any]]) -> [[String: Any]] {
        raw.compactMap { b in
            let type = (b["type"] as? String) ?? "paragraph"
            let text = (b["text"] as? String) ?? ""
            switch type {
            case "paragraph": return NotionClient.paragraph(text)
            case "heading":
                let level = (b["level"] as? Int) ?? 2
                return NotionClient.heading(text, level: level)
            case "bullet": return NotionClient.bullet(text)
            case "quote": return NotionClient.quote(text)
            case "bookmark":
                if let url = b["url"] as? String, !url.isEmpty { return NotionClient.bookmark(url) }
                return nil
            default: return NotionClient.paragraph(text)
            }
        }
    }
}
