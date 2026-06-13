import Foundation

/// Minimal Anthropic Messages API client (tool use + prompt caching).
/// No SDK — plain URLSession.
final class ClaudeClient {
    /// Explicitly injected endpoint, or nil to resolve per request from the
    /// active CredentialsMode (manual → api.anthropic.com, vendo → Vendo proxy).
    /// Resolved per request because client instances outlive mode switches;
    /// the mode is snapshotted once per request so the key and the endpoint
    /// can never come from two different modes.
    private let fixedEndpoint: URL?
    private let session: URLSession
    private let keyProvider: (CredentialsMode) -> String?

    /// Default model. Sonnet 4.6 — strong tool use, fast, cheap enough for this use case.
    static let defaultModel = "claude-sonnet-4-6"

    init(
        session: URLSession = URLSession(configuration: .default),
        keyProvider: @escaping (CredentialsMode) -> String? = { $0.anthropicKey() },
        endpoint: URL? = nil
    ) {
        self.session = session
        self.keyProvider = keyProvider
        self.fixedEndpoint = endpoint
    }

    enum ClaudeError: LocalizedError {
        case missingKey
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .missingKey: return "Anthropic API key missing. Set it in Settings."
            case .http(let code, let body): return "Anthropic API \(code): \(body)"
            }
        }
    }

    struct Response {
        let stopReason: String
        /// Raw content blocks as returned by the API, used as the assistant turn in the next request.
        let rawContent: [[String: Any]]
        let textBlocks: [String]
        let toolUses: [ToolUse]
    }

    struct ToolUse {
        let id: String
        let name: String
        let input: [String: Any]
    }

    func send(
        system: String,
        messages: [[String: Any]],
        tools: [[String: Any]],
        model: String = defaultModel,
        maxTokens: Int = 2048
    ) async throws -> Response {
        // Snapshot the mode once so the key and the endpoint always resolve
        // from the same mode, even if the user flips modes mid-request.
        let mode = CredentialsMode.current()
        guard let apiKey = keyProvider(mode)?.nonEmpty else {
            throw ClaudeError.missingKey
        }

        let endpoint = fixedEndpoint ?? mode.claudeEndpoint
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        req.setValue("application/json", forHTTPHeaderField: "content-type")

        // Cache the (stable) system prompt + tools so subsequent turns are cheap.
        let systemBlocks: [[String: Any]] = [[
            "type": "text",
            "text": system,
            "cache_control": ["type": "ephemeral"],
        ]]

        var cachedTools = tools
        if var last = cachedTools.last {
            last["cache_control"] = ["type": "ephemeral"]
            cachedTools[cachedTools.count - 1] = last
        }

        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": systemBlocks,
            "messages": messages,
            "tools": cachedTools,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw ClaudeError.http(-1, "no response")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ClaudeError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]] else {
            throw ClaudeError.http(http.statusCode, "malformed response")
        }

        let stop = (json["stop_reason"] as? String) ?? "end_turn"

        var texts: [String] = []
        var uses: [ToolUse] = []
        for block in content {
            guard let type = block["type"] as? String else { continue }
            switch type {
            case "text":
                if let t = block["text"] as? String { texts.append(t) }
            case "tool_use":
                let id = (block["id"] as? String) ?? ""
                let name = (block["name"] as? String) ?? ""
                let input = (block["input"] as? [String: Any]) ?? [:]
                uses.append(ToolUse(id: id, name: name, input: input))
            default:
                break
            }
        }

        return Response(stopReason: stop, rawContent: content, textBlocks: texts, toolUses: uses)
    }
}

private extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
