import Foundation

/// Orchestrates one voice-note turn: transcript + captured context → Claude → Notion.
/// Carries sliding-window conversation memory across turns and injects the user's
/// global `NOTION.md` instructions into the system prompt.
final class Agent {

    private let claude = ClaudeClient()
    private let notion = NotionClient()
    private let memory = ConversationStore()
    private let instructions = InstructionsLoader()
    private let actionLog = ActionLog()

    struct RunOutcome {
        let reply: String
        let actions: [NotionTools.ToolAction]
    }

    /// Thrown when a turn fails partway through: wraps the underlying error
    /// plus any actions that already completed, so the caller can tell whether
    /// re-running the turn is safe (writes that landed would be duplicated).
    struct TurnError: LocalizedError {
        let underlying: Error
        let completedActions: [NotionTools.ToolAction]

        var errorDescription: String? { underlying.localizedDescription }
        /// True when the failed attempt already wrote to Notion.
        var performedWrites: Bool { completedActions.contains { $0.logEntry != nil } }
    }

    /// True for a tool error that signals an expired/revoked Notion token
    /// (HTTP 401/403) — the one kind of tool failure the caller can fix with
    /// a Vendo token refresh, so it must abort the turn instead of being
    /// relayed to Claude as a tool_result string.
    static func isAuthToolError(_ error: Error) -> Bool {
        if case NotionClient.NotionError.http(let code, _) = error { return code == 401 || code == 403 }
        return false
    }

    func run(
        transcript: String,
        context: CapturedContext?,
        defaultParentPageId: String?,
        dryRun: Bool = false,
        routeHint: String? = nil,
        model: String = ClaudeClient.defaultModel,
        approver: @escaping NotionTools.WriteApprover = { _ in true },
        onToolCall: @escaping (String, [String: Any]) -> Void = { _, _ in }
    ) async throws -> RunOutcome {
        let system = Self.systemPrompt(
            defaultParentPageId: defaultParentPageId,
            extra: instructions.systemPromptFragment(),
            memoryActive: memory.isActive,
            lastTurnAge: memory.lastTurnAgeSeconds,
            dryRun: dryRun,
            routeHint: routeHint
        )

        // Start from the saved window, append the new user message.
        var messages: [[String: Any]] = memory.recentMessages()
        let newTurnStartIndex = messages.count
        messages.append([
            "role": "user",
            "content": Self.buildUserMessage(transcript: transcript, context: context),
        ])

        var actions: [NotionTools.ToolAction] = []

        do {
            for _ in 0..<6 {
                let response = try await claude.send(
                    system: system,
                    messages: messages,
                    tools: NotionTools.definitions,
                    model: model
                )

                messages.append(["role": "assistant", "content": response.rawContent])

                if response.toolUses.isEmpty {
                    let reply = response.textBlocks.joined(separator: "\n").nonEmpty ?? "Done."
                    if !dryRun {
                        memory.append(messages: Array(messages[newTurnStartIndex...]))
                        logActions(actions)
                    }
                    return RunOutcome(reply: reply, actions: actions)
                }

                var toolResults: [[String: Any]] = []
                for use in response.toolUses {
                    onToolCall(use.name, use.input)
                    let resultText: String
                    do {
                        resultText = try await NotionTools.execute(
                            name: use.name,
                            input: use.input,
                            client: notion,
                            defaultParentPageId: defaultParentPageId.flatMap(NotionClient.normalizePageId),
                            transcript: transcript,
                            approver: approver,
                            actions: &actions
                        )
                    } catch {
                        // Auth failures must reach AppState's token
                        // refresh-and-retry layer; every other tool error goes
                        // back to Claude as text.
                        if Self.isAuthToolError(error) { throw error }
                        resultText = "Error: \(error.localizedDescription)"
                    }
                    toolResults.append([
                        "type": "tool_result",
                        "tool_use_id": use.id,
                        "content": resultText,
                    ])
                }
                messages.append(["role": "user", "content": toolResults])
            }
        } catch {
            // A turn can fail after writes already landed (e.g. an append
            // succeeded, then the follow-up Claude call threw). Log them so
            // Undo/History still see them, and hand them to the caller so it
            // can avoid re-running a turn whose writes already happened.
            if !dryRun { logActions(actions) }
            throw TurnError(underlying: error, completedActions: actions)
        }

        memory.append(messages: Array(messages[newTurnStartIndex...]))
        logActions(actions)
        return RunOutcome(reply: "Stopped: tool-use loop exceeded iteration limit.", actions: actions)
    }

    /// Persist every action emitted by the most recent turn to the log.
    func logActions(_ list: [NotionTools.ToolAction]) {
        for a in list {
            if let entry = a.logEntry { actionLog.append(entry) }
        }
    }

    /// Undo the most recent write. Archives the page (for create) or deletes the
    /// appended blocks (for append). Returns a human-readable summary.
    @discardableResult
    func undoLastAction() async throws -> String? {
        guard let entry = actionLog.last() else { return nil }
        switch entry.kind {
        case .createdPage:
            try await notion.archivePage(id: entry.pageId)
            actionLog.remove(id: entry.id)
            return "Archived \"\(entry.title)\"."
        case .appendedBlocks:
            var failures = 0
            for blockId in entry.appendedBlockIds {
                do { try await notion.deleteBlock(id: blockId) } catch { failures += 1 }
            }
            actionLog.remove(id: entry.id)
            if failures == 0 {
                return "Reverted append to \"\(entry.title)\" (\(entry.appendedBlockIds.count) blocks)."
            }
            return "Partially reverted \"\(entry.title)\" (\(failures) block(s) could not be deleted)."
        case .updatedBlock:
            guard let blockId = entry.updatedBlockId,
                  let previousType = entry.previousBlockType,
                  let previousText = entry.previousBlockText else {
                actionLog.remove(id: entry.id)
                return "Cannot undo block edit (missing snapshot)."
            }
            try await notion.updateBlockText(id: blockId, type: previousType, text: previousText)
            actionLog.remove(id: entry.id)
            return "Reverted block edit on \"\(entry.title)\"."
        }
    }

    var lastActionSummary: String? {
        guard let entry = actionLog.last() else { return nil }
        switch entry.kind {
        case .createdPage: return "Created \"\(entry.title)\""
        case .appendedBlocks: return "Appended to \"\(entry.title)\""
        case .updatedBlock: return "Edited block on \"\(entry.title)\""
        }
    }

    func history() -> [ActionLog.Entry] { actionLog.all() }

    /// User-requested reset (menu bar "Reset conversation").
    func resetMemory() { memory.reset() }

    /// For UI: is there an active session that a new turn would continue?
    var hasActiveMemory: Bool { memory.isActive }

    /// Expose for Settings "Edit NOTION.md" button.
    var instructionsFileURL: URL { instructions.fileURL }

    // MARK: - Prompts

    static func systemPrompt(
        defaultParentPageId: String?,
        extra: String?,
        memoryActive: Bool,
        lastTurnAge: TimeInterval?,
        dryRun: Bool,
        routeHint: String? = nil
    ) -> String {
        var s = """
        You are Notion Agent, a voice-driven assistant that captures notes and snippets into the user's Notion workspace.

        Each turn you receive:
          1. The user's spoken instruction (transcribed).
          2. Context from the frontmost app at push-to-talk: app name, optional URL/title (if a browser), selected text, window text, clipboard, AND a screenshot of the focused window as an image. Use the screenshot to understand visual content (diagrams, images, page layouts) the text context can't represent. Don't describe the screenshot unless asked.
          3. A configured default parent page ID for new notes.
          4. The recent conversation (previous turns), when still active — so "add this as well" or pronouns refer back correctly.

        Tools:
          • search_pages(query) — find pages by keywords.
          • list_recent_pages(limit) — newest-first recent pages.
          • read_page(page_id) — get a page's title, content, and any "🤖 Agent instructions" toggle. ALWAYS call this before making non-trivial edits to an existing page so you respect its rules. Read also exposes block IDs so you can update_block.
          • create_page(title, parent_id?, blocks?) — new child page.
          • append_blocks(page_id, blocks) — add content to a page.
          • update_block(block_id, text) — rewrite the text of one existing block in place (for "fix that typo", "rewrite the last bullet as …").
          • speak(text) — reply to the user OUT LOUD via text-to-speech. Use ONLY for spoken questions that deserve a spoken answer (e.g. "what's on my daily page?", "how many todos are left?", "read me the top bullet"). Do NOT use for write-confirmations — those surface as a silent toast.

        Behavior:
          • For clear creation commands ("new notes page for X"), call create_page. Use the default parent unless told otherwise.
          • For additions ("take a note on this", "add this"), locate the right page via the conversation history if relevant, else search_pages or list_recent_pages. Read the page first if unclear.
          • When quoting selected text, use a quote block, followed by a paragraph with the user's commentary. Add a bookmark block for the source URL when it clarifies provenance.
          • For questions ABOUT the user's notes (no writing involved), gather info with read-only tools, then call speak(text) with a 1–3 sentence plain-prose answer — conversational, no markdown, no IDs. Finish with a short matching final text reply.
          • Follow any global or page-specific instructions you see.
          • Prefer a single tool call per turn unless you genuinely need more. Never narrate your plan — act. After the write, reply with ONE short confirmation sentence.
          • If the transcript is empty/ambiguous, reply with a one-line clarification question instead of calling tools.
        """

        if let pid = defaultParentPageId, !pid.isEmpty {
            s += "\n\nDefault parent page ID: \(pid)"
        } else {
            s += "\n\nNo default parent page is set. If the user omits a parent and wants a new page, ask them to set one in Settings."
        }

        if memoryActive, let age = lastTurnAge {
            s += """


            Recent turns from this session are included in the messages above (last one \(Self.humanizeAge(age)) ago). They may or may not be relevant to the current request — use your judgment:
              • If the user says 'this', 'that page', 'add as well', 'also', or uses pronouns with no antecedent in the new transcript, resolve them from prior turns.
              • If the current turn is clearly a new, unrelated topic (different subject, no referring expressions, no continuity cue), ignore the prior context and treat this as a fresh request.
              • Age is just a hint, not a cutoff — a 2-hour-old turn can still be the right antecedent if the user explicitly refers back.
            """
        }

        if let extra, !extra.isEmpty {
            s += "\n\n---\nUSER'S GLOBAL INSTRUCTIONS (NOTION.md):\n\(extra)"
        }

        if let hint = routeHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            s += "\n\n---\nROUTING HINT FOR THIS TURN:\n\(hint)\n\nHonor this hint unless the user's request explicitly contradicts it."
        }

        if dryRun {
            s += """


            DRY RUN MODE — This turn is a preview. DO NOT call create_page, append_blocks, or any write tool. You MAY call search_pages, list_recent_pages, read_page to understand the request. After gathering context, respond with a plain-text plan: 2–4 bullet points describing exactly what you would write, to which page, with what block types. Start your response with \"Would:\". End there — no tool calls, no follow-up questions.
            """
        }

        return s
    }

    static func humanizeAge(_ seconds: TimeInterval) -> String {
        let mins = Int(seconds / 60)
        if mins < 1 { return "just now" }
        if mins < 60 { return "~\(mins) min" }
        let hours = mins / 60
        if hours < 24 { return "~\(hours) hour\(hours == 1 ? "" : "s")" }
        let days = hours / 24
        return "~\(days) day\(days == 1 ? "" : "s")"
    }

    static func buildUserMessage(transcript: String, context: CapturedContext?) -> [[String: Any]] {
        var lines: [String] = []
        lines.append("SPOKEN INSTRUCTION:\n\(transcript)")

        if let c = context {
            lines.append("\nCONTEXT:")
            lines.append("- frontmost app: \(c.appName)")
            if let url = c.url { lines.append("- url: \(url)") }
            if let t = c.pageTitle { lines.append("- page title: \(t)") }
            if let s = c.selectedText { lines.append("- selected text: \"\"\"\n\(s)\n\"\"\"") }
            if let wt = c.windowText, c.selectedText == nil {
                lines.append("- window text (first \(wt.count) chars): \"\"\"\n\(wt)\n\"\"\"")
            }
            if let clip = c.clipboardText {
                lines.append("- clipboard: \"\"\"\n\(clip)\n\"\"\"")
            }
            if c.screenshotPNGBase64 != nil {
                lines.append("- (a screenshot of the focused window is attached as an image below; use it as additional context for what the user is looking at)")
            }
        }

        var content: [[String: Any]] = []
        if let b64 = context?.screenshotPNGBase64 {
            content.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": "image/png",
                    "data": b64,
                ],
            ])
        }
        content.append(["type": "text", "text": lines.joined(separator: "\n")])
        return content
    }
}

private extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
