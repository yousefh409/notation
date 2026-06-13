import XCTest
@testable import NotionAgent

final class AgentHelperTests: XCTestCase {

    // MARK: - isAuthToolError (401/403 must abort the turn, not feed Claude)

    func testNotion401And403AreAuthToolErrors() {
        XCTAssertTrue(Agent.isAuthToolError(NotionClient.NotionError.http(401, "unauthorized")))
        XCTAssertTrue(Agent.isAuthToolError(NotionClient.NotionError.http(403, "forbidden")))
    }

    func testOtherToolErrorsAreNotAuthToolErrors() {
        XCTAssertFalse(Agent.isAuthToolError(NotionClient.NotionError.http(404, "missing")))
        XCTAssertFalse(Agent.isAuthToolError(NotionClient.NotionError.http(500, "boom")))
        XCTAssertFalse(Agent.isAuthToolError(NotionClient.NotionError.notAuthenticated))
        XCTAssertFalse(Agent.isAuthToolError(URLError(.timedOut)))
    }

    // MARK: - TurnError

    private static func writeAction() -> NotionTools.ToolAction {
        let entry = ActionLog.Entry(
            id: UUID().uuidString,
            timestamp: Date(),
            kind: .appendedBlocks,
            pageId: "p1",
            pageUrl: "",
            title: "page",
            appendedBlockIds: ["b1"],
            transcript: "t"
        )
        return NotionTools.ToolAction(label: "Updated page", url: "", logEntry: entry)
    }

    func testTurnErrorForwardsUnderlyingDescription() {
        let err = Agent.TurnError(
            underlying: ClaudeClient.ClaudeError.http(401, "expired"),
            completedActions: []
        )
        XCTAssertEqual(err.localizedDescription, "Anthropic API 401: expired")
    }

    func testTurnErrorPerformedWritesReflectsLoggedActions() {
        let none = Agent.TurnError(underlying: URLError(.timedOut), completedActions: [])
        XCTAssertFalse(none.performedWrites)

        let readOnly = Agent.TurnError(
            underlying: URLError(.timedOut),
            completedActions: [NotionTools.ToolAction(label: "Spoke", url: "", logEntry: nil)]
        )
        XCTAssertFalse(readOnly.performedWrites)

        let wrote = Agent.TurnError(underlying: URLError(.timedOut), completedActions: [Self.writeAction()])
        XCTAssertTrue(wrote.performedWrites)
    }

    // MARK: - humanizeAge

    func testHumanizeAgeJustNowUnderAMinute() {
        XCTAssertEqual(Agent.humanizeAge(0), "just now")
        XCTAssertEqual(Agent.humanizeAge(59), "just now")
    }

    func testHumanizeAgeMinutes() {
        XCTAssertEqual(Agent.humanizeAge(60), "~1 min")
        XCTAssertEqual(Agent.humanizeAge(600), "~10 min")
        XCTAssertEqual(Agent.humanizeAge(59 * 60), "~59 min")
    }

    func testHumanizeAgeHoursSingularAndPlural() {
        XCTAssertEqual(Agent.humanizeAge(3600), "~1 hour")
        XCTAssertEqual(Agent.humanizeAge(2 * 3600), "~2 hours")
        XCTAssertEqual(Agent.humanizeAge(23 * 3600), "~23 hours")
    }

    func testHumanizeAgeDaysSingularAndPlural() {
        XCTAssertEqual(Agent.humanizeAge(24 * 3600), "~1 day")
        XCTAssertEqual(Agent.humanizeAge(3 * 24 * 3600), "~3 days")
    }

    // MARK: - systemPrompt

    func testSystemPromptIncludesToolDescriptions() {
        let s = Agent.systemPrompt(
            defaultParentPageId: nil,
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false
        )
        XCTAssertTrue(s.contains("search_pages"))
        XCTAssertTrue(s.contains("list_recent_pages"))
        XCTAssertTrue(s.contains("read_page"))
        XCTAssertTrue(s.contains("create_page"))
        XCTAssertTrue(s.contains("append_blocks"))
        XCTAssertTrue(s.contains("update_block"))
        XCTAssertTrue(s.contains("speak"))
    }

    func testSystemPromptMentionsDefaultParentWhenProvided() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "abc-123",
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false
        )
        XCTAssertTrue(s.contains("Default parent page ID: abc-123"))
        XCTAssertFalse(s.contains("No default parent page is set"))
    }

    func testSystemPromptPromptsUserWhenNoDefaultParent() {
        let s = Agent.systemPrompt(
            defaultParentPageId: nil,
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false
        )
        XCTAssertTrue(s.contains("No default parent page is set"))
    }

    func testSystemPromptEmptyParentIsTreatedAsNone() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "",
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false
        )
        XCTAssertTrue(s.contains("No default parent page is set"))
    }

    func testSystemPromptIncludesMemoryBlockWhenActive() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "p",
            extra: nil,
            memoryActive: true,
            lastTurnAge: 120,
            dryRun: false
        )
        XCTAssertTrue(s.contains("Recent turns from this session"))
        XCTAssertTrue(s.contains("~2 min ago"))
        XCTAssertTrue(s.contains("Age is just a hint"))
    }

    func testSystemPromptOmitsMemoryBlockWhenInactive() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "p",
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false
        )
        XCTAssertFalse(s.contains("Recent turns from this session"))
    }

    func testSystemPromptAppendsGlobalInstructions() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "p",
            extra: "Use Spanish. No emojis.",
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false
        )
        XCTAssertTrue(s.contains("USER'S GLOBAL INSTRUCTIONS (NOTION.md)"))
        XCTAssertTrue(s.contains("Use Spanish. No emojis."))
    }

    func testSystemPromptSkipsEmptyExtra() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "p",
            extra: "",
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false
        )
        XCTAssertFalse(s.contains("USER'S GLOBAL INSTRUCTIONS"))
    }

    func testSystemPromptIncludesRouteHintWhenNonEmpty() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "p",
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false,
            routeHint: "Append under today's journal (2026-04-19)."
        )
        XCTAssertTrue(s.contains("ROUTING HINT FOR THIS TURN"))
        XCTAssertTrue(s.contains("2026-04-19"))
        XCTAssertTrue(s.contains("Honor this hint"))
    }

    func testSystemPromptIgnoresWhitespaceOnlyRouteHint() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "p",
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: false,
            routeHint: "   \n   "
        )
        XCTAssertFalse(s.contains("ROUTING HINT FOR THIS TURN"))
    }

    func testSystemPromptDryRunForbidsWriteTools() {
        let s = Agent.systemPrompt(
            defaultParentPageId: "p",
            extra: nil,
            memoryActive: false,
            lastTurnAge: nil,
            dryRun: true
        )
        XCTAssertTrue(s.contains("DRY RUN MODE"))
        XCTAssertTrue(s.contains("DO NOT call create_page"))
        XCTAssertTrue(s.contains("Would:"))
    }

    // MARK: - buildUserMessage

    func testBuildUserMessageWithoutContextHasTextOnly() {
        let out = Agent.buildUserMessage(transcript: "take a note", context: nil)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0]["type"] as? String, "text")
        let text = out[0]["text"] as? String ?? ""
        XCTAssertTrue(text.contains("SPOKEN INSTRUCTION"))
        XCTAssertTrue(text.contains("take a note"))
        XCTAssertFalse(text.contains("CONTEXT"))
    }

    func testBuildUserMessageWithContextFormatsAllFields() {
        let ctx = CapturedContext(
            appName: "Safari",
            bundleId: "com.apple.Safari",
            url: "https://example.com/post",
            pageTitle: "Example Post",
            selectedText: "quoted sentence",
            windowText: nil,
            screenshotPNGBase64: nil,
            clipboardText: "clipped"
        )
        let out = Agent.buildUserMessage(transcript: "add this", context: ctx)
        XCTAssertEqual(out.count, 1)
        let text = out[0]["text"] as? String ?? ""
        XCTAssertTrue(text.contains("frontmost app: Safari"))
        XCTAssertTrue(text.contains("url: https://example.com/post"))
        XCTAssertTrue(text.contains("page title: Example Post"))
        XCTAssertTrue(text.contains("selected text:"))
        XCTAssertTrue(text.contains("quoted sentence"))
        XCTAssertTrue(text.contains("clipboard:"))
        XCTAssertTrue(text.contains("clipped"))
    }

    func testBuildUserMessageWindowTextSuppressedWhenSelectedPresent() {
        let ctx = CapturedContext(
            appName: "Finder",
            selectedText: "selection",
            windowText: "bigger window text"
        )
        let out = Agent.buildUserMessage(transcript: "t", context: ctx)
        let text = out[0]["text"] as? String ?? ""
        XCTAssertFalse(text.contains("window text"))
        XCTAssertTrue(text.contains("selection"))
    }

    func testBuildUserMessageWindowTextIncludedWhenNoSelection() {
        let ctx = CapturedContext(
            appName: "Finder",
            selectedText: nil,
            windowText: "window content here"
        )
        let out = Agent.buildUserMessage(transcript: "t", context: ctx)
        let text = out[0]["text"] as? String ?? ""
        XCTAssertTrue(text.contains("window text"))
        XCTAssertTrue(text.contains("window content here"))
    }

    func testBuildUserMessagePrependsImageBlockWhenScreenshotProvided() {
        let ctx = CapturedContext(
            appName: "Safari",
            screenshotPNGBase64: "SGVsbG8=" // "Hello" base64 — value just needs to be non-nil
        )
        let out = Agent.buildUserMessage(transcript: "what's in this window", context: ctx)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0]["type"] as? String, "image")
        let src = out[0]["source"] as? [String: Any]
        XCTAssertEqual(src?["type"] as? String, "base64")
        XCTAssertEqual(src?["media_type"] as? String, "image/png")
        XCTAssertEqual(src?["data"] as? String, "SGVsbG8=")
        XCTAssertEqual(out[1]["type"] as? String, "text")
        let text = out[1]["text"] as? String ?? ""
        XCTAssertTrue(text.contains("screenshot of the focused window is attached"))
    }

    func testBuildUserMessageOmitsScreenshotNoteWhenAbsent() {
        let ctx = CapturedContext(appName: "X")
        let out = Agent.buildUserMessage(transcript: "t", context: ctx)
        XCTAssertEqual(out.count, 1)
        let text = out[0]["text"] as? String ?? ""
        XCTAssertFalse(text.contains("screenshot"))
    }
}
