import Foundation

/// Thin client for the subset of the Notion API the agent uses:
/// search, create page, append blocks.
final class NotionClient {
    private let base = URL(string: "https://api.notion.com/v1")!
    private let session: URLSession
    private let tokenProvider: () -> String?

    /// Default prod path reads the Notion token for the active CredentialsMode
    /// from the Keychain (manual OAuth token or Vendo-managed token) and uses
    /// the process-wide default URLSession. Tests inject a custom URLSession
    /// (e.g. wired to MockURLProtocol) and a fixed token.
    init(
        session: URLSession = URLSession(configuration: .default),
        tokenProvider: @escaping () -> String? = { CredentialsMode.notionToken() }
    ) {
        self.session = session
        self.tokenProvider = tokenProvider
    }

    enum NotionError: LocalizedError {
        case notAuthenticated
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .notAuthenticated: return "Not signed in to Notion."
            case .http(let code, let body): return "Notion API \(code): \(body)"
            }
        }
    }

    // MARK: - Public methods

    /// Search for pages by title. Returns [(id, title)].
    func searchPages(query: String, limit: Int = 5) async throws -> [(id: String, title: String)] {
        let body: [String: Any] = [
            "query": query,
            "filter": ["property": "object", "value": "page"],
            "page_size": limit,
        ]
        let json = try await post("search", body: body)
        let results = (json["results"] as? [[String: Any]]) ?? []
        return results.compactMap { page in
            guard let id = page["id"] as? String else { return nil }
            let title = extractTitle(from: page) ?? "(untitled)"
            return (id, title)
        }
    }

    /// Create a page as a child of the given parent page (or database).
    func createPage(parentId: String, parentIsDatabase: Bool, title: String, childBlocks: [[String: Any]] = []) async throws -> (id: String, url: String) {
        let parent: [String: Any] = parentIsDatabase
            ? ["type": "database_id", "database_id": parentId]
            : ["type": "page_id", "page_id": parentId]

        let titleProp: [String: Any] = parentIsDatabase
            ? ["Name": ["title": [["type": "text", "text": ["content": title]]]]]
            : ["title": ["title": [["type": "text", "text": ["content": title]]]]]

        var body: [String: Any] = [
            "parent": parent,
            "properties": titleProp,
        ]
        if !childBlocks.isEmpty { body["children"] = childBlocks }

        let json = try await post("pages", body: body)
        let id = (json["id"] as? String) ?? ""
        let url = (json["url"] as? String) ?? ""
        return (id, url)
    }

    /// Append blocks to a page or parent block. Returns the IDs of the created blocks
    /// so callers (e.g., ActionLog) can target them for undo.
    @discardableResult
    func appendBlocks(to parentId: String, blocks: [[String: Any]]) async throws -> [String] {
        let json = try await patch("blocks/\(parentId)/children", body: ["children": blocks])
        let results = (json["results"] as? [[String: Any]]) ?? []
        return results.compactMap { $0["id"] as? String }
    }

    /// Archive a page (Notion's "delete" — it goes to trash, recoverable from the UI).
    func archivePage(id: String) async throws {
        _ = try await patch("pages/\(id)", body: ["archived": true])
    }

    /// Delete a single block (archives it).
    func deleteBlock(id: String) async throws {
        _ = try await delete("blocks/\(id)")
    }

    /// Fetch a single block. Returns its type and current plain text (if any).
    func readBlock(id: String) async throws -> (type: String, text: String, parentPageId: String?) {
        let json = try await get("blocks/\(id)")
        let type = (json["type"] as? String) ?? ""
        let payload = json[type] as? [String: Any] ?? [:]
        let text = Self.plainText(fromRichText: payload["rich_text"] as? [[String: Any]])
        var parent: String?
        if let p = json["parent"] as? [String: Any], let pid = p["page_id"] as? String {
            parent = pid
        }
        return (type, text, parent)
    }

    /// Replace the text content of a block. Supports text-bearing block types
    /// (paragraph, heading_1-3, bullet, to_do, quote, callout, toggle, code).
    /// Returns the updated block.
    @discardableResult
    func updateBlockText(id: String, type: String, text: String) async throws -> [String: Any] {
        let richText: [[String: Any]] = [["type": "text", "text": ["content": text]]]
        let body: [String: Any] = [type: ["rich_text": richText]]
        return try await patch("blocks/\(id)", body: body)
    }

    /// List the most recently edited pages in the workspace.
    func listRecentPages(limit: Int = 20) async throws -> [(id: String, title: String, url: String)] {
        let body: [String: Any] = [
            "page_size": limit,
            "filter": ["property": "object", "value": "page"],
            "sort": ["direction": "descending", "timestamp": "last_edited_time"],
        ]
        let json = try await post("search", body: body)
        let results = (json["results"] as? [[String: Any]]) ?? []
        return results.compactMap { page in
            guard let id = page["id"] as? String else { return nil }
            let title = extractTitle(from: page) ?? "(untitled)"
            let url = (page["url"] as? String) ?? ""
            return (id, title, url)
        }
    }

    /// Retrieve a page's title, flattened text content, URL, and any detected "🤖 Agent instructions" toggle content.
    func readPage(id: String, maxChars: Int = 4000) async throws -> (title: String, text: String, url: String, instructions: String?) {
        let result = try await readPageDetailed(id: id, maxChars: maxChars)
        return (result.title, result.text, result.url, result.instructions)
    }

    /// Like `readPage` but also returns a block index: for each top-level block,
    /// its id, type, and a short snippet of its text. Used by the update_block tool.
    func readPageDetailed(id: String, maxChars: Int = 4000)
        async throws -> (title: String, text: String, url: String, instructions: String?, blocks: [(id: String, type: String, snippet: String)])
    {
        let page = try await get("pages/\(id)")
        let title = extractTitle(from: page) ?? "(untitled)"
        let url = (page["url"] as? String) ?? ""

        let topBlocks = try await fetchBlockChildren(blockId: id)
        let instructions = try await collectInheritedInstructions(
            leafId: id, leafPage: page, leafTopBlocks: topBlocks
        )
        let text = Self.flattenBlocksToText(topBlocks, maxChars: maxChars)

        let index: [(id: String, type: String, snippet: String)] = topBlocks.compactMap { block in
            guard let bid = block["id"] as? String,
                  let type = block["type"] as? String else { return nil }
            let payload = block[type] as? [String: Any] ?? [:]
            let snippet = Self.plainText(fromRichText: payload["rich_text"] as? [[String: Any]])
            return (bid, type, String(snippet.prefix(100)))
        }
        return (title, text, url, instructions, index)
    }

    /// Fetch instructions only (used by the dispatcher to enrich write operations).
    /// Inherits "🤖 Agent instructions" from ancestor pages, root → leaf.
    func fetchAgentInstructions(forPageId id: String) async throws -> String? {
        try await collectInheritedInstructions(leafId: id)
    }

    // MARK: - Blocks

    private func fetchBlockChildren(blockId: String, cursor: String? = nil, collected: [[String: Any]] = []) async throws -> [[String: Any]] {
        var path = "blocks/\(blockId)/children?page_size=100"
        if let cursor { path += "&start_cursor=\(cursor)" }
        let json = try await get(path)
        let batch = (json["results"] as? [[String: Any]]) ?? []
        let all = collected + batch
        if let next = json["next_cursor"] as? String, (json["has_more"] as? Bool) == true {
            return try await fetchBlockChildren(blockId: blockId, cursor: next, collected: all)
        }
        return all
    }

    /// Looks for the first top-level toggle block whose heading mentions "agent instructions" or starts with 🤖.
    /// Returns the toggle's *children* flattened to plain text.
    private func extractAgentInstructions(from topBlocks: [[String: Any]]) async throws -> String? {
        for block in topBlocks {
            guard (block["type"] as? String) == "toggle",
                  let toggle = block["toggle"] as? [String: Any],
                  let blockId = block["id"] as? String else { continue }
            let label = Self.plainText(fromRichText: toggle["rich_text"] as? [[String: Any]]).lowercased()
            let matches = label.contains("agent instructions") || label.hasPrefix("🤖")
            guard matches else { continue }

            let children = try await fetchBlockChildren(blockId: blockId)
            let text = Self.flattenBlocksToText(children, maxChars: 2000)
            return text.isEmpty ? nil : text
        }
        return nil
    }

    /// Walks up the parent-page chain from `leafId` (inclusive), collecting
    /// "🤖 Agent instructions" toggles found on each ancestor. Returns a combined
    /// string in root → leaf order with `# From "Page Title"` section headers
    /// so the model knows which rule came from where. Leaf rules appear last, so
    /// they naturally override earlier ones on conflict.
    ///
    /// If the caller has already fetched the leaf page and its top-level blocks,
    /// they can be passed in to avoid a redundant round-trip.
    private func collectInheritedInstructions(
        leafId: String,
        leafPage: [String: Any]? = nil,
        leafTopBlocks: [[String: Any]]? = nil
    ) async throws -> String? {
        // Accumulate in leaf → root order, then reverse at the end.
        var sections: [(title: String, text: String)] = []
        var currentId: String? = leafId
        var currentPage: [String: Any]? = leafPage
        var currentBlocks: [[String: Any]]? = leafTopBlocks
        var visited: Set<String> = []

        while let id = currentId {
            if visited.contains(id) { break } // cycle guard — malformed parent chain
            visited.insert(id)

            let page: [String: Any]
            if let cached = currentPage {
                page = cached
            } else {
                page = try await get("pages/\(id)")
            }
            let title = extractTitle(from: page) ?? "(untitled)"

            let blocks: [[String: Any]]
            if let cached = currentBlocks {
                blocks = cached
            } else {
                blocks = try await fetchBlockChildren(blockId: id)
            }

            if let instr = try await extractAgentInstructions(from: blocks) {
                sections.append((title: title, text: instr))
            }

            guard let parent = page["parent"] as? [String: Any],
                  (parent["type"] as? String) == "page_id",
                  let parentId = parent["page_id"] as? String else {
                break
            }
            currentId = parentId
            currentPage = nil
            currentBlocks = nil
        }

        guard !sections.isEmpty else { return nil }
        // Flip to root → leaf so precedence is obvious to the model.
        let ordered = Array(sections.reversed())
        if ordered.count == 1 { return ordered[0].text }
        return ordered.map { "# From \"\($0.title)\"\n\($0.text)" }.joined(separator: "\n\n")
    }

    // MARK: - Block builders

    static func paragraph(_ text: String) -> [String: Any] {
        block(type: "paragraph", text: text)
    }

    static func heading(_ text: String, level: Int = 2) -> [String: Any] {
        let key = "heading_\(max(1, min(3, level)))"
        return block(type: key, text: text)
    }

    static func bullet(_ text: String) -> [String: Any] {
        block(type: "bulleted_list_item", text: text)
    }

    static func quote(_ text: String) -> [String: Any] {
        block(type: "quote", text: text)
    }

    static func bookmark(_ url: String) -> [String: Any] {
        ["object": "block", "type": "bookmark", "bookmark": ["url": url]]
    }

    private static func block(type: String, text: String) -> [String: Any] {
        [
            "object": "block",
            "type": type,
            type: ["rich_text": [["type": "text", "text": ["content": text]]]],
        ]
    }

    // MARK: - HTTP

    private func post(_ path: String, body: [String: Any]) async throws -> [String: Any] {
        try await request(method: "POST", path: path, body: body)
    }

    private func patch(_ path: String, body: [String: Any]) async throws -> [String: Any] {
        try await request(method: "PATCH", path: path, body: body)
    }

    private func get(_ path: String) async throws -> [String: Any] {
        try await request(method: "GET", path: path, body: nil)
    }

    private func delete(_ path: String) async throws -> [String: Any] {
        try await request(method: "DELETE", path: path, body: nil)
    }

    private func request(method: String, path: String, body: [String: Any]?) async throws -> [String: Any] {
        guard let token = tokenProvider() else {
            throw NotionError.notAuthenticated
        }
        guard let url = URL(string: base.absoluteString + "/" + path) else {
            throw NotionError.http(-1, "bad URL: \(path)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NotionError.http(-1, "no response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NotionError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    // MARK: - Helpers

    private func extractTitle(from page: [String: Any]) -> String? {
        guard let props = page["properties"] as? [String: Any] else { return nil }
        // Find the title property regardless of its key.
        for (_, any) in props {
            guard let dict = any as? [String: Any],
                  let arr = dict["title"] as? [[String: Any]] else { continue }
            let text = arr.compactMap { ($0["plain_text"] as? String) ?? (($0["text"] as? [String: Any])?["content"] as? String) }.joined()
            if !text.isEmpty { return text }
        }
        return nil
    }

    /// Flattens an array of Notion blocks to a readable plain-text digest,
    /// truncated to `maxChars`. Covers the block types most users author.
    static func flattenBlocksToText(_ blocks: [[String: Any]], maxChars: Int) -> String {
        var out: [String] = []
        var total = 0
        for block in blocks {
            let line = render(block: block)
            guard !line.isEmpty else { continue }
            out.append(line)
            total += line.count + 1
            if total >= maxChars { out.append("…"); break }
        }
        return out.joined(separator: "\n")
    }

    private static func render(block: [String: Any]) -> String {
        guard let type = block["type"] as? String else { return "" }
        let payload = block[type] as? [String: Any] ?? [:]
        let text = plainText(fromRichText: payload["rich_text"] as? [[String: Any]])
        switch type {
        case "paragraph": return text
        case "heading_1": return "# \(text)"
        case "heading_2": return "## \(text)"
        case "heading_3": return "### \(text)"
        case "bulleted_list_item": return "• \(text)"
        case "numbered_list_item": return "1. \(text)"
        case "to_do":
            let checked = (payload["checked"] as? Bool) ?? false
            return "\(checked ? "[x]" : "[ ]") \(text)"
        case "toggle": return "▸ \(text)"
        case "quote": return "> \(text)"
        case "callout": return "💡 \(text)"
        case "code": return "```\n\(text)\n```"
        case "bookmark":
            let url = (payload["url"] as? String) ?? ""
            return "🔗 \(url)"
        case "divider": return "---"
        default: return text
        }
    }

    static func plainText(fromRichText arr: [[String: Any]]?) -> String {
        guard let arr else { return "" }
        return arr.compactMap { $0["plain_text"] as? String }.joined()
    }

    /// Normalizes a Notion page URL or bare ID to a dashed UUID.
    static func normalizePageId(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip everything before the last dash-group of 32 hex.
        let pattern = "([0-9a-fA-F]{32}|[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = trimmed as NSString
        let matches = regex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
        guard let last = matches.last else { return nil }
        let raw = ns.substring(with: last.range).lowercased().replacingOccurrences(of: "-", with: "")
        guard raw.count == 32 else { return nil }
        let a = raw.index(raw.startIndex, offsetBy: 8)
        let b = raw.index(a, offsetBy: 4)
        let c = raw.index(b, offsetBy: 4)
        let d = raw.index(c, offsetBy: 4)
        return "\(raw[..<a])-\(raw[a..<b])-\(raw[b..<c])-\(raw[c..<d])-\(raw[d...])"
    }
}
