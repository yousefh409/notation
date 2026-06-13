import XCTest
import Vendo
@testable import NotionAgent

/// Live end-to-end tests against real Vendo + Notion + the Anthropic proxy.
/// Skipped unless LIVE_E2E=1 (pass TEST_RUNNER_LIVE_E2E=1 to xcodebuild) so
/// the normal suite stays hermetic. Runs inside the real app binary
/// (TEST_HOST), so Keychain writes land exactly where the shipping app reads
/// them.
///
/// Stage order matters:
///   1. testStage1_ConnectVendoAndNotion — validates the CLI key live, stores
///      it, and (if Notion isn't connected yet) opens the hosted connect page
///      in the default browser, then polls until the connection appears.
///      Complete the browser OAuth while this test waits (240 s budget).
///   2. testStage2_RealAgentTurnWritesToNotion — full engine turn: Claude via
///      the Vendo Anthropic proxy drives the Notion tools to create a real
///      page under LIVE_E2E_PARENT. The page is left in place as evidence.
final class LiveVendoE2ETests: XCTestCase {

    /// Enabled by either LIVE_E2E=1 in the environment (works when the test
    /// host inherits it) or the presence of /tmp/nap-live-e2e — a file the
    /// app-hosted test runner can always read, since Xcode launches the .app
    /// TEST_HOST without propagating arbitrary shell env.
    private var live: Bool {
        ProcessInfo.processInfo.environment["LIVE_E2E"] == "1"
            || FileManager.default.fileExists(atPath: "/tmp/nap-live-e2e")
    }

    func testStage1_ConnectVendoAndNotion() async throws {
        try XCTSkipUnless(live, "live E2E disabled (set LIVE_E2E=1)")

        let data = try Data(contentsOf: VendoService.cliConfigURL)
        let config = try XCTUnwrap(VendoService.parseCLIConfig(data), "no usable ~/.vendo/config.json")
        let apiBase: String?
        switch AppState.validateVendoAPIBase(config.apiBase) {
        case .valid(let base): apiBase = base
        case .useDefault: apiBase = nil
        case .rejected(let reason): XCTFail(reason); return
        }

        let service = try VendoService(apiKey: config.apiKey, apiBase: apiBase)
        let connections = try await service.listConnections()
        XCTAssertFalse(connections.isEmpty, "key validation: expected at least one connection")

        // Persist exactly what the Connections UI persists.
        Keychain.set(config.apiKey, for: Keychain.Key.vendoAPIKey)
        CredentialsMode.set(.vendo)

        let existing = connections.first { $0.slug == "notion" }
        let notion: Connection
        if let existing, VendoService.interpretStatus(existing.status, errorMessage: existing.errorMessage) == .connected {
            notion = existing
        } else {
            let url = try await service.connectURL(slug: "notion")
            // Surface the URL for the orchestrator (contains the app key — file only, never logged).
            try? url.absoluteString.write(toFile: "/tmp/nap-e2e-connect-url.txt", atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(url)
            notion = try await service.waitForConnection(slug: "notion", timeout: 240, interval: 3)
        }
        XCTAssertEqual(VendoService.interpretStatus(notion.status, errorMessage: notion.errorMessage), .connected)
        Keychain.set(notion.displayName.isEmpty ? "Notion" : notion.displayName, for: Keychain.Key.vendoWorkspaceName)

        let failures = await service.refreshTokens()
        XCTAssertNil(failures["notion"], "notion token refresh failed: \(String(describing: failures["notion"]))")
        XCTAssertNotNil(Keychain.get(Keychain.Key.vendoNotionToken), "notion token not in Keychain")
        XCTAssertNotNil(Keychain.get(Keychain.Key.vendoAnthropicKey), "anthropic (proxy) key not in Keychain")
    }

    /// Proves the app's Vendo-mode Anthropic path end to end in the real
    /// binary: a default ClaudeClient (mode = vendo) routes to the Vendo
    /// proxy with the app key and gets a real, billed Claude completion.
    /// Self-contained — does not depend on the Notion binding.
    func testVendoModeAnthropicProxyRoundTrip() async throws {
        try XCTSkipUnless(live, "live E2E disabled (set LIVE_E2E=1)")

        let data = try Data(contentsOf: VendoService.cliConfigURL)
        let config = try XCTUnwrap(VendoService.parseCLIConfig(data), "no usable ~/.vendo/config.json")

        // Stand the app up exactly as connectVendo would: store the key,
        // switch mode, mirror the app key into the Anthropic slot.
        Keychain.set(config.apiKey, for: Keychain.Key.vendoAPIKey)
        Keychain.set(config.apiKey, for: Keychain.Key.vendoAnthropicKey)
        CredentialsMode.set(.vendo)

        XCTAssertEqual(CredentialsMode.claudeEndpoint(), CredentialsMode.vendoClaudeEndpoint,
                       "vendo mode must target the Vendo Anthropic proxy")
        XCTAssertEqual(CredentialsMode.anthropicKey(), config.apiKey)

        // Default client → resolves vendo endpoint + app key per request.
        let claude = ClaudeClient()
        let resp = try await claude.send(
            system: "Reply with exactly the two characters: OK",
            messages: [["role": "user", "content": "ping"]],
            tools: [],
            model: "claude-haiku-4-5-20251001"
        )
        XCTAssertTrue(resp.textBlocks.joined().contains("OK"),
                      "expected a real proxy completion, got: \(resp.textBlocks)")
    }

    func testStage2_RealAgentTurnWritesToNotion() async throws {
        try XCTSkipUnless(live, "live E2E disabled (set LIVE_E2E=1)")
        try XCTSkipUnless(CredentialsMode.current() == .vendo, "run stage 1 first")
        let parent = try XCTUnwrap(
            ProcessInfo.processInfo.environment["LIVE_E2E_PARENT"],
            "set LIVE_E2E_PARENT (TEST_RUNNER_LIVE_E2E_PARENT) to the Notion parent page id"
        )

        // Claude through the Vendo proxy, inside the app process.
        let claude = ClaudeClient()
        let ping = try await claude.send(
            system: "Reply with exactly: OK",
            messages: [["role": "user", "content": "ping"]],
            tools: []
        )
        XCTAssertTrue(ping.textBlocks.joined().contains("OK"), "proxy round-trip failed: \(ping.textBlocks)")

        // Notion with the Vendo-vended token.
        let notion = NotionClient()
        _ = try await notion.readPage(id: parent)

        // Full engine turn — the same call the hotkey path makes.
        let stamp = ISO8601DateFormatter().string(from: Date())
        let outcome = try await Agent().run(
            transcript: "Create a page titled 'Vendo E2E \(stamp)' with one paragraph saying this page was created by the Notion Agent live end-to-end test through the Vendo proxy.",
            context: nil,
            defaultParentPageId: parent
        )
        XCTAssertFalse(outcome.reply.isEmpty)
        let write = outcome.actions.first { $0.logEntry != nil }
        let created = try XCTUnwrap(write, "agent reported no write action; reply: \(outcome.reply)")
        XCTAssertFalse(created.url.isEmpty, "created page has no URL")
        // Leave the page in place — it is the human-checkable evidence.
        try? created.url.write(toFile: "/tmp/nap-e2e-created-page.txt", atomically: true, encoding: .utf8)
    }
}
