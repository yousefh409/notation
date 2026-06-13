import SwiftUI
import Combine
import Vendo

/// UI-renderable state of the Vendo connection flow.
/// `connected(workspace: nil)` means the Vendo key is saved and valid but the
/// Notion connection hasn't completed yet; a non-nil workspace means Notion is
/// connected through Vendo.
enum VendoConnectionState: Equatable {
    case notConnected
    case validating
    case awaitingNotion
    case connected(workspace: String?)
    case error(String)
}

@MainActor
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var isRecording = false
    @Published var transcript = ""
    @Published var liveTranscript = ""
    @Published var lastContext: CapturedContext?
    @Published var status: String = "Idle"
    @Published var errorMessage: String?
    @Published var isAuthenticatedWithNotion: Bool = false
    @Published var workspaceName: String = ""
    @Published var conversationActive: Bool = false
    @Published var favorites: [Favorite] = FavoritesStore.load()
    @Published var appRoutes: [AppRouteRule] = AppRoutesStore.load()
    @Published var credentialsMode: CredentialsMode = CredentialsMode.current()
    @Published var vendoConnectionState: VendoConnectionState = .notConnected
    /// Message from a failed browser-based Notion connect, shown on the
    /// Notion row. Kept separate from `vendoConnectionState` because the
    /// Vendo key is still saved and valid when the Notion step fails — the
    /// card must stay connected and the Connect button available for retry.
    @Published var notionConnectError: String?
    /// Which Settings tab is showing — lets onboarding buttons jump tabs.
    @Published var settingsTab: SettingsTab = .welcome

    // User settings (persisted in UserDefaults)
    @AppStorage("defaultParentPageId") var defaultParentPageId: String = ""
    @AppStorage("redirectPort") var redirectPort: Int = 53682
    /// When true, every Notion write asks for explicit approval via a modal
    /// before the API call is made. Default off — the undo HUD is the safety net.
    @AppStorage("confirmationMode") var confirmationMode: Bool = false
    /// Seconds the undo HUD stays visible after a write.
    @AppStorage("undoWindowSeconds") var undoWindowSeconds: Double = 5
    /// Recording mode: false = hold-to-talk (default), true = tap-toggle.
    @AppStorage("toggleRecording") var toggleRecording: Bool = false {
        didSet { hotkey.toggleMode = toggleRecording }
    }
    /// Play subtle earcons on record start / stop.
    @AppStorage("earconsEnabled") var earconsEnabled: Bool = true
    /// Quick-capture mode: skip Claude entirely, dump transcript as a bullet on the
    /// default parent (or favorite target) so the capture feels instant.
    @AppStorage("quickCaptureMode") var quickCaptureMode: Bool = false
    /// Anthropic model to use. Defaults to Sonnet — good balance of speed and tool-use quality.
    @AppStorage("claudeModel") var claudeModel: String = ClaudeClient.defaultModel
    /// Persisted hotkey: default ⌥Space (keyCode 49, option flag).
    @AppStorage("hotkeyKeyCode") var hotkeyKeyCode: Int = 49 {
        didSet { applyHotkeyBinding() }
    }
    @AppStorage("hotkeyFlagsRaw") var hotkeyFlagsRaw: Int = Int(NSEvent.ModifierFlags.option.rawValue) {
        didSet { applyHotkeyBinding() }
    }

    private let hotkey = HotkeyManager()
    private let favoritesHotkey = FavoritesHotkey()
    /// Control+Option+R (keyCode 15) — resets conversation memory from anywhere.
    private let resetMemoryHotkey = SecondaryHotkey(keyCode: 15, requiredFlags: [.control, .option])
    private let speech = SpeechRecognizer()
    private let capture = ContextCapture()
    private let agent = Agent()

    /// Whether the current turn is a dry run (press started with Shift held).
    private var dryRunThisTurn = false
    /// Parent page for the current turn — set by a favorite hotkey, consumed by runAgent.
    private var pendingParentOverride: String?
    /// Friendly label describing the favorite for the live HUD.
    private var pendingFavoriteLabel: String?
    /// Optional routing hint handed to the agent (e.g. daily-journal instructions).
    private var pendingRouteHint: String?

    /// Vendo SDK wrapper, built lazily from the stored key. Nil until first use
    /// or when no key is saved.
    private var vendoService: VendoService?

    /// In-flight browser-based Notion connect flow, kept so the UI can cancel it.
    private var notionConnectTask: Task<Void, Never>?

    /// Identifies the turn the in-flight screenshot capture belongs to, so a
    /// slow capture can't land its image in a later turn's context.
    private var screenshotTurn: UUID?

    private init() {
        if credentialsMode == .vendo, Keychain.get(Keychain.Key.vendoAPIKey) != nil {
            let workspace = Keychain.get(Keychain.Key.vendoWorkspaceName)
            isAuthenticatedWithNotion = Keychain.get(Keychain.Key.vendoNotionToken) != nil
            workspaceName = workspace ?? ""
            vendoConnectionState = .connected(workspace: isAuthenticatedWithNotion ? workspace : nil)
        } else {
            isAuthenticatedWithNotion = Keychain.get(Keychain.Key.notionAccessToken) != nil
            workspaceName = Keychain.get(Keychain.Key.notionWorkspaceName) ?? ""
        }
        conversationActive = agent.hasActiveMemory
    }

    /// Called once at app launch.
    func bootstrap() {
        hotkey.toggleMode = toggleRecording
        hotkey.bind(
            keyCode: UInt16(hotkeyKeyCode),
            flags: NSEvent.ModifierFlags(rawValue: UInt(hotkeyFlagsRaw))
        )
        hotkey.onPress = { [weak self] dryRun in
            Task { @MainActor in self?.handleHotkeyPressed(dryRun: dryRun) }
        }
        hotkey.onRelease = { [weak self] in Task { @MainActor in self?.handleHotkeyReleased() } }
        hotkey.register()

        favoritesHotkey.onPress = { [weak self] slot, dryRun in
            Task { @MainActor in self?.handleFavoritePressed(slot: slot, dryRun: dryRun) }
        }
        favoritesHotkey.onRelease = { [weak self] _ in
            Task { @MainActor in self?.handleHotkeyReleased() }
        }
        favoritesHotkey.register()

        resetMemoryHotkey.onTrigger = { [weak self] in
            Task { @MainActor in
                self?.resetConversation()
                self?.status = "Memory cleared."
                NotificationService.shared.post(title: "Notion Agent", body: "Conversation memory cleared.", url: nil)
            }
        }
        resetMemoryHotkey.register()

        NotificationCenter.default.addObserver(
            forName: .favoritesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.favorites = FavoritesStore.load() }
        }

        NotificationCenter.default.addObserver(
            forName: .appRoutesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.appRoutes = AppRoutesStore.load() }
        }

        NotificationService.shared.requestAuthorization()

        if credentialsMode == .vendo {
            Task { await self.refreshVendoTokens() }
        }
    }

    // MARK: - Favorites

    func saveFavorites(_ list: [Favorite]) {
        favorites = list
        FavoritesStore.save(list)
    }

    func saveAppRoutes(_ rules: [AppRouteRule]) {
        appRoutes = rules
        AppRoutesStore.save(rules)
    }

    /// Resolve the parent page for the current turn.
    /// Priority: explicit favorite override → app-routing rule match → workspace default.
    private func resolvedTurnParent() -> String? {
        if let override = pendingParentOverride, !override.isEmpty { return override }
        if let route = AppRoutesStore.match(bundleId: lastContext?.bundleId, appName: lastContext?.appName),
           !route.pageId.isEmpty {
            return route.pageId
        }
        return defaultParentPageId.isEmpty ? nil : defaultParentPageId
    }

    /// Human-readable routing label for the current turn (used in the HUD badge).
    private func routingLabelForTurn() -> String? {
        if let fav = pendingFavoriteLabel { return fav }
        if let route = AppRoutesStore.match(bundleId: lastContext?.bundleId, appName: lastContext?.appName) {
            return "auto → \(route.title)"
        }
        return nil
    }

    private func handleFavoritePressed(slot: Int, dryRun: Bool) {
        guard !isRecording else { return }
        guard let fav = FavoritesStore.favorite(forSlot: slot) else {
            errorMessage = "No favorite bound to slot \(slot). Add one in Settings → Favorites."
            return
        }
        pendingParentOverride = fav.pageId
        if fav.isDaily {
            let today = fav.todaysDailyTitle()
            pendingFavoriteLabel = "\(fav.title) · \(today)"
            pendingRouteHint = """
            This turn is for a DAILY JOURNAL. Today is \(today).
            Target: a child page of parent \(fav.pageId) whose title is exactly "\(today)".
            Procedure:
              1. Call search_pages with query "\(today)" to see if today's page already exists under that parent.
              2. If found, append_blocks to it.
              3. If not found, create_page with title "\(today)" and parent_id "\(fav.pageId)", then (if needed) append_blocks for anything extra.
            Do NOT create the page under the user's default parent — use \(fav.pageId).
            """
        } else {
            pendingFavoriteLabel = fav.title
            pendingRouteHint = nil
        }
        handleHotkeyPressed(dryRun: dryRun)
    }

    /// Re-bind the global hotkey after the user changes it in Settings.
    private func applyHotkeyBinding() {
        hotkey.bind(
            keyCode: UInt16(hotkeyKeyCode),
            flags: NSEvent.ModifierFlags(rawValue: UInt(hotkeyFlagsRaw))
        )
        hotkey.register()
    }

    func resetHotkeyToDefault() {
        hotkeyKeyCode = 49
        hotkeyFlagsRaw = Int(NSEvent.ModifierFlags.option.rawValue)
    }

    func resetConversation() {
        agent.resetMemory()
        conversationActive = false
    }

    var instructionsFileURL: URL { agent.instructionsFileURL }

    func openInstructionsFile() {
        NSWorkspace.shared.open(instructionsFileURL)
    }

    // MARK: - Recording flow

    private func handleHotkeyPressed(dryRun: Bool) {
        guard !isRecording else { return }
        errorMessage = nil
        dryRunThisTurn = dryRun
        lastContext = capture.grabFromFrontmostApp()
        // The window screenshot is captured concurrently: blocking here on
        // ScreenCaptureKit (an IPC round trip, 100 ms–2 s) would freeze the
        // main actor and delay the microphone start, losing the user's first
        // words. The image merges into lastContext before runAgent reads it
        // at hotkey release.
        let turn = UUID()
        screenshotTurn = turn
        Task { [weak self] in
            guard let shot = await ScreenshotCapture.focusedWindowBase64() else { return }
            guard let self, self.screenshotTurn == turn else { return }
            self.lastContext?.screenshotPNGBase64 = shot
        }
        let routeLabel = routingLabelForTurn()
        status = [
            dryRun ? "Listening… (dry run)" : "Listening…",
            routeLabel.map { "→ \($0)" },
        ].compactMap { $0 }.joined(separator: " ")
        liveTranscript = ""
        transcript = ""
        isRecording = true
        if earconsEnabled { Earcons.start() }
        let badge = Self.contextBadge(from: lastContext, routing: routeLabel)
        LiveStatusHUDController.shared.updateTranscript("", context: badge)
        speech.start { [weak self] partial in
            Task { @MainActor in
                self?.liveTranscript = partial
                let b = Self.contextBadge(from: self?.lastContext, routing: self?.routingLabelForTurn())
                LiveStatusHUDController.shared.updateTranscript(partial, context: b)
            }
        } onError: { [weak self] err in
            Task { @MainActor in
                self?.errorMessage = err
                self?.isRecording = false
                self?.status = "Error"
                LiveStatusHUDController.shared.set(.hidden)
                if self?.earconsEnabled == true { Earcons.error() }
            }
        }
    }

    private static func contextBadge(from ctx: CapturedContext?, routing: String? = nil) -> String? {
        let routeStr = routing.map { "→ \($0)" }
        let ctxStr: String? = {
            guard let ctx else { return nil }
            if let t = ctx.pageTitle, !t.isEmpty { return "\(ctx.appName) — \(t)" }
            if let u = ctx.url, !u.isEmpty { return "\(ctx.appName) — \(u)" }
            return ctx.appName
        }()
        let parts = [routeStr, ctxStr].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "  •  ")
    }

    private func handleHotkeyReleased() {
        guard isRecording else { return }
        isRecording = false
        status = "Transcribing…"
        if earconsEnabled { Earcons.stop() }
        LiveStatusHUDController.shared.setProcessing("Transcribing…")
        speech.stop { [weak self] finalText in
            Task { @MainActor in
                guard let self else { return }
                self.transcript = finalText
                if finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.status = "Idle"
                    LiveStatusHUDController.shared.set(.hidden)
                    return
                }
                await self.runAgent()
            }
        }
    }

    /// Quick-capture flow: bypass the LLM entirely and append the transcript as a
    /// single bullet to the target page. Used when the user wants an instant dump
    /// and doesn't need any routing / formatting intelligence.
    private func runQuickCapture() async {
        status = "Capturing…"
        LiveStatusHUDController.shared.setProcessing("Capturing…")
        defer {
            pendingParentOverride = nil
            pendingFavoriteLabel = nil
            pendingRouteHint = nil
        }
        guard let parent = (resolvedTurnParent()).flatMap(NotionClient.normalizePageId) else {
            errorMessage = "Set a default parent page in Settings → Agent first."
            status = "Error"
            LiveStatusHUDController.shared.set(.hidden)
            if earconsEnabled { Earcons.error() }
            return
        }
        do {
            let block = NotionClient.bullet(transcript)
            let client = NotionClient()
            let ids = try await client.appendBlocks(to: parent, blocks: [block])
            let entry = ActionLog.Entry(
                id: UUID().uuidString,
                timestamp: Date(),
                kind: .appendedBlocks,
                pageId: parent,
                pageUrl: "",
                title: "quick capture",
                appendedBlockIds: ids,
                transcript: transcript
            )
            agent.logActions([NotionTools.ToolAction(label: "Captured", url: "", logEntry: entry)])
            status = "Captured."
            LiveStatusHUDController.shared.set(.hidden)
            UndoHUDController.shared.present(label: "Captured to Notion", seconds: undoWindowSeconds) { [weak self] in
                Task { @MainActor in await self?.undoLast() }
            }
            NotificationService.shared.post(title: "Notion Agent", body: "Captured: \(transcript.prefix(80))", url: nil)
        } catch {
            errorMessage = error.localizedDescription
            status = "Error"
            LiveStatusHUDController.shared.set(.hidden)
            if earconsEnabled { Earcons.error() }
        }
    }

    private func runAgent() async {
        // A new turn always starts clean — stale errors from a previous turn
        // shouldn't linger in the popover.
        errorMessage = nil

        // Quick-capture bypass: no LLM, just dump a bullet straight to the target.
        if quickCaptureMode && !dryRunThisTurn {
            await runQuickCapture()
            return
        }

        status = dryRunThisTurn ? "Previewing…" : "Thinking…"
        LiveStatusHUDController.shared.set(.tooling(trace: []))

        let approver: NotionTools.WriteApprover = { [weak self] summary in
            guard let self else { return true }
            if !self.confirmationMode { return true }
            return await ConfirmationPrompter.approve(summary: summary)
        }

        let onToolCall: (String, [String: Any]) -> Void = { name, input in
            Task { @MainActor in
                LiveStatusHUDController.shared.appendTrace(Self.traceLine(name: name, input: input))
            }
        }

        let turnParent: String? = resolvedTurnParent()

        var retriedAfterAuthFailure = false
        while true {
            do {
                let outcome = try await agent.run(
                    transcript: transcript,
                    context: lastContext,
                    defaultParentPageId: turnParent,
                    dryRun: dryRunThisTurn,
                    routeHint: pendingRouteHint,
                    model: claudeModel,
                    approver: approver,
                    onToolCall: onToolCall
                )
                status = outcome.reply
                conversationActive = agent.hasActiveMemory
                LiveStatusHUDController.shared.set(.hidden)

                if let primary = outcome.actions.last, !dryRunThisTurn {
                    UndoHUDController.shared.present(
                        label: primary.label,
                        seconds: undoWindowSeconds
                    ) { [weak self] in
                        Task { @MainActor in await self?.undoLast() }
                    }
                    NotificationService.shared.post(
                        title: "Notion Agent",
                        body: outcome.reply,
                        url: primary.url
                    )
                }
            } catch {
                // In Vendo mode an expired managed token surfaces as a 401/403.
                // Refresh tokens once and retry the turn before giving up.
                if !retriedAfterAuthFailure, credentialsMode == .vendo, Self.isAuthHTTPError(error) {
                    retriedAfterAuthFailure = true
                    if let service = try? activeVendoService() {
                        await service.invalidateTokens()
                        await service.refreshTokens()
                    }
                    // Re-running is only safe when the failed attempt wrote
                    // nothing yet — a replay would duplicate writes that
                    // already landed in Notion (the agent has logged them).
                    if (error as? Agent.TurnError)?.performedWrites != true {
                        continue
                    }
                }
                errorMessage = error.localizedDescription
                status = "Error"
                LiveStatusHUDController.shared.set(.hidden)
                if earconsEnabled { Earcons.error() }
            }
            break
        }
        dryRunThisTurn = false
        pendingParentOverride = nil
        pendingFavoriteLabel = nil
        pendingRouteHint = nil
    }

    /// Maps a tool call to an SF Symbol + human-readable line for the live HUD.
    nonisolated static func traceLine(name: String, input: [String: Any]) -> ToolTraceLine {
        switch name {
        case "search_pages":      return ToolTraceLine(symbol: "magnifyingglass", text: "Searching \u{201C}\(input["query"] as? String ?? "")\u{201D}")
        case "list_recent_pages": return ToolTraceLine(symbol: "list.bullet", text: "Listing recent pages")
        case "read_page":         return ToolTraceLine(symbol: "book", text: "Reading \(input["page_id"] as? String ?? "page")")
        case "create_page":       return ToolTraceLine(symbol: "doc.badge.plus", text: "Creating \u{201C}\(input["title"] as? String ?? "")\u{201D}")
        case "append_blocks":     return ToolTraceLine(symbol: "text.append", text: "Appending to \(input["page_id"] as? String ?? "page")")
        case "update_block":      return ToolTraceLine(symbol: "pencil", text: "Editing block \(input["block_id"] as? String ?? "")")
        default:                  return ToolTraceLine(symbol: "wrench.and.screwdriver", text: name)
        }
    }

    // MARK: - Hotkey display

    /// Display string for the recorded global hotkey, e.g. "⌥Space".
    /// UI copy should always use this instead of hard-coding a combo.
    var hotkeyDisplayName: String {
        Self.hotkeyDescription(keyCode: hotkeyKeyCode, flagsRaw: hotkeyFlagsRaw)
    }

    /// The recorded hotkey with Shift added — the dry-run variant, e.g. "⇧⌥Space".
    var dryRunHotkeyDisplayName: String {
        Self.dryRunHotkeyDescription(keyCode: hotkeyKeyCode, flagsRaw: hotkeyFlagsRaw)
    }

    nonisolated static func hotkeyDescription(keyCode: Int, flagsRaw: Int) -> String {
        HotkeyRecorder.format(
            keyCode: UInt16(clamping: keyCode),
            flags: NSEvent.ModifierFlags(rawValue: UInt(bitPattern: flagsRaw))
        )
    }

    nonisolated static func dryRunHotkeyDescription(keyCode: Int, flagsRaw: Int) -> String {
        HotkeyRecorder.format(
            keyCode: UInt16(clamping: keyCode),
            flags: NSEvent.ModifierFlags(rawValue: UInt(bitPattern: flagsRaw)).union(.shift)
        )
    }

    // MARK: - Undo / Retry

    func undoLast() async {
        do {
            if let summary = try await agent.undoLastAction() {
                status = summary
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var lastActionSummary: String? { agent.lastActionSummary }

    func actionHistory() -> [ActionLog.Entry] { agent.history() }

    func retryLast() {
        guard !transcript.isEmpty else { return }
        RetryWindowController.shared.present(initialText: transcript) { [weak self] edited in
            Task { @MainActor in
                guard let self else { return }
                self.transcript = edited
                self.lastContext = nil
                self.dryRunThisTurn = false
                self.errorMessage = nil
                await self.runAgent()
            }
        }
    }

    // MARK: - Auth

    func signInToNotion() {
        Task {
            do {
                let result = try await NotionOAuth.shared.run(port: redirectPort)
                Keychain.set(result.accessToken, for: Keychain.Key.notionAccessToken)
                Keychain.set(result.workspaceName, for: Keychain.Key.notionWorkspaceName)
                Keychain.set(result.botId, for: Keychain.Key.notionBotId)
                await MainActor.run {
                    self.isAuthenticatedWithNotion = true
                    self.workspaceName = result.workspaceName
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = "Notion sign-in failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func signOutOfNotion() {
        Keychain.set(nil, for: Keychain.Key.notionAccessToken)
        Keychain.set(nil, for: Keychain.Key.notionWorkspaceName)
        Keychain.set(nil, for: Keychain.Key.notionBotId)
        isAuthenticatedWithNotion = false
        workspaceName = ""
    }

    // MARK: - Vendo

    /// True for HTTP 401/403 from either API client — the signature of an
    /// expired/revoked token that a Vendo token refresh can fix. Unwraps
    /// `Agent.TurnError`, which is how mid-turn failures arrive from the agent.
    nonisolated static func isAuthHTTPError(_ error: Error) -> Bool {
        if let turn = error as? Agent.TurnError { return isAuthHTTPError(turn.underlying) }
        if case ClaudeClient.ClaudeError.http(let code, _) = error { return code == 401 || code == 403 }
        if case NotionClient.NotionError.http(let code, _) = error { return code == 401 || code == 403 }
        return false
    }

    /// UserDefaults key for the optional Vendo API base override (from the CLI config).
    static let vendoAPIBaseDefaultsKey = "vendoAPIBase"

    /// Outcome of vetting an alternate Vendo API base (from the CLI config).
    enum VendoAPIBaseValidation: Equatable {
        /// No override supplied — use the SDK default.
        case useDefault
        case valid(String)
        case rejected(reason: String)
    }

    /// Every SDK call sends the Vendo app key as a Bearer token to this base,
    /// and the browser connect URL embeds the key as a query item — so a
    /// poisoned base (e.g. a tampered ~/.vendo/config.json) would exfiltrate
    /// the key and capture any key pasted or rotated later. Only https URLs
    /// on vendo.run (or a subdomain) are trusted.
    nonisolated static func validateVendoAPIBase(_ apiBase: String?) -> VendoAPIBaseValidation {
        guard let raw = apiBase?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .useDefault
        }
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              host == "vendo.run" || host.hasSuffix(".vendo.run") else {
            return .rejected(reason: "Refusing Vendo API base \u{201C}\(raw)\u{201D} — only https://…vendo.run is supported.")
        }
        return .valid(raw)
    }

    /// Returns the live VendoService, constructing it from the stored key on
    /// first use. Throws when no Vendo key is saved.
    private func activeVendoService() throws -> VendoService {
        if let service = vendoService { return service }
        guard let key = Keychain.get(Keychain.Key.vendoAPIKey) else {
            throw VendoServiceError.missingKey
        }
        // Re-validate the persisted base — a value poisoned after it was
        // stored must not silently redirect future sessions to another host.
        var apiBase: String?
        if case .valid(let base) = Self.validateVendoAPIBase(
            UserDefaults.standard.string(forKey: Self.vendoAPIBaseDefaultsKey)
        ) {
            apiBase = base
        }
        let service = try VendoService(apiKey: key, apiBase: apiBase)
        vendoService = service
        return service
    }

    /// Validates a pasted Vendo key with a live connections.list() call, stores
    /// it, switches the app to Vendo mode, and pulls any available tokens.
    func connectVendo(key: String, apiBase: String? = nil) async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            vendoConnectionState = .error("Vendo key is empty.")
            return
        }
        let validatedBase: String?
        switch Self.validateVendoAPIBase(apiBase) {
        case .useDefault:
            validatedBase = nil
        case .valid(let base):
            validatedBase = base
        case .rejected(let reason):
            vendoConnectionState = .error(reason)
            return
        }
        notionConnectError = nil
        vendoConnectionState = .validating
        do {
            let service = try VendoService(apiKey: trimmed, apiBase: validatedBase)
            let connections = try await service.listConnections()
            Keychain.set(trimmed, for: Keychain.Key.vendoAPIKey)
            if let validatedBase {
                UserDefaults.standard.set(validatedBase, forKey: Self.vendoAPIBaseDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.vendoAPIBaseDefaultsKey)
            }
            CredentialsMode.set(.vendo)
            credentialsMode = .vendo
            vendoService = service
            await service.refreshTokens()
            let notion = connections.first { $0.slug == "notion" }
            if let notion,
               VendoService.interpretStatus(notion.status, errorMessage: notion.errorMessage) == .connected {
                Keychain.set(notion.displayName, for: Keychain.Key.vendoWorkspaceName)
                isAuthenticatedWithNotion = Keychain.get(Keychain.Key.vendoNotionToken) != nil
                workspaceName = notion.displayName
                vendoConnectionState = .connected(workspace: notion.displayName)
            } else {
                isAuthenticatedWithNotion = false
                workspaceName = ""
                vendoConnectionState = .connected(workspace: nil)
            }
        } catch {
            vendoConnectionState = .error(error.localizedDescription)
        }
    }

    /// Reads the key written by `vendo login` (~/.vendo/config.json) and connects.
    func importVendoKeyFromCLI() async {
        // File I/O happens off the main actor — a slow or cloud-synced home
        // directory must not stall the UI.
        let configURL = VendoService.cliConfigURL
        let data = await Task.detached(priority: .userInitiated) {
            try? Data(contentsOf: configURL)
        }.value
        guard let data, let config = VendoService.parseCLIConfig(data) else {
            vendoConnectionState = .error("No Vendo CLI config found at ~/.vendo/config.json. Run `vendo login` first.")
            return
        }
        await connectVendo(key: config.apiKey, apiBase: config.apiBase)
    }

    /// Opens Vendo's hosted Notion connect page in the browser and polls until
    /// the connection completes, then stores tokens + workspace name.
    func connectNotionViaVendo() async {
        notionConnectError = nil
        do {
            let service = try activeVendoService()
            let url = try await service.connectURL(slug: "notion")
            // A flow superseded/cancelled while fetching the URL must not
            // open a browser tab or claim the UI.
            try Task.checkCancellation()
            vendoConnectionState = .awaitingNotion
            NSWorkspace.shared.open(url)
            let connection = try await service.waitForConnection(slug: "notion")
            // Cancel/disconnect may have raced the browser flow — completing
            // now would re-write credentials the user just removed.
            guard !Task.isCancelled, credentialsMode == .vendo else { return }
            await service.refreshTokens()
            Keychain.set(connection.displayName, for: Keychain.Key.vendoWorkspaceName)
            isAuthenticatedWithNotion = Keychain.get(Keychain.Key.vendoNotionToken) != nil
            workspaceName = connection.displayName
            vendoConnectionState = .connected(workspace: connection.displayName)
        } catch VendoServiceError.missingKey {
            // No saved key — the card legitimately returns to the prompt.
            vendoConnectionState = .error(VendoServiceError.missingKey.localizedDescription)
        } catch {
            // A cancelled flow no longer owns the UI — whoever cancelled it
            // (Cancel button, a newer connect, disconnect) already set the
            // state it wants, so don't overwrite it.
            if error is CancellationError || Task.isCancelled { return }
            // The Vendo key is still saved and valid: a failed or timed-out
            // Notion connect must not reset the card to the key prompt. Stay
            // connected and surface the failure on the Notion row, whose
            // Connect button remains available for retry.
            vendoConnectionState = .connected(workspace: nil)
            notionConnectError = error.localizedDescription
        }
    }

    /// Kicks off `connectNotionViaVendo()` in a tracked task so the UI can
    /// offer a cancel while the browser flow is pending.
    func startNotionConnect() {
        notionConnectTask?.cancel()
        notionConnectTask = Task {
            await self.connectNotionViaVendo()
            // A cancelled flow has been superseded (or explicitly cancelled)
            // and must not clear a newer flow's handle — that would break the
            // newer flow's Cancel button.
            if !Task.isCancelled { self.notionConnectTask = nil }
        }
    }

    /// Cancels a pending browser-based Notion connect flow. The cancelled
    /// task itself never touches UI state (it may already have been
    /// superseded), so the card is reset here.
    func cancelNotionConnect() {
        notionConnectTask?.cancel()
        notionConnectTask = nil
        if vendoConnectionState == .awaitingNotion {
            vendoConnectionState = .connected(workspace: nil)
        }
    }

    /// Switches the active credential source to manual (BYOK) keys without
    /// touching stored Vendo credentials.
    func activateManualMode() {
        // A pending Notion connect is moot in manual mode — and its later
        // completion must not write Vendo state over the manual setup.
        cancelNotionConnect()
        CredentialsMode.set(.manual)
        credentialsMode = .manual
        isAuthenticatedWithNotion = Keychain.get(Keychain.Key.notionAccessToken) != nil
        workspaceName = Keychain.get(Keychain.Key.notionWorkspaceName) ?? ""
    }

    /// Switches back to Vendo-managed credentials. No-op when no Vendo key is saved.
    func activateVendoMode() {
        guard Keychain.get(Keychain.Key.vendoAPIKey) != nil else { return }
        CredentialsMode.set(.vendo)
        credentialsMode = .vendo
        notionConnectError = nil
        let workspace = Keychain.get(Keychain.Key.vendoWorkspaceName)
        isAuthenticatedWithNotion = Keychain.get(Keychain.Key.vendoNotionToken) != nil
        workspaceName = (isAuthenticatedWithNotion ? workspace : nil) ?? ""
        vendoConnectionState = .connected(workspace: isAuthenticatedWithNotion ? workspace : nil)
        Task { await refreshVendoTokens() }
    }

    /// Wipes the persisted action history (History tab → Clear).
    func clearActionHistory() {
        ActionLog().clear()
        objectWillChange.send()
    }

    /// Clears all Vendo credentials and falls back to manual mode.
    func disconnectVendo() {
        // A pending browser connect would otherwise complete later and
        // silently re-write the credentials being removed here.
        cancelNotionConnect()
        VendoService.clearStoredCredentials()
        UserDefaults.standard.removeObject(forKey: Self.vendoAPIBaseDefaultsKey)
        CredentialsMode.set(.manual)
        credentialsMode = .manual
        vendoService = nil
        vendoConnectionState = .notConnected
        notionConnectError = nil
        isAuthenticatedWithNotion = Keychain.get(Keychain.Key.notionAccessToken) != nil
        workspaceName = Keychain.get(Keychain.Key.notionWorkspaceName) ?? ""
    }

    /// Fetches fresh Vendo-managed tokens into the Keychain. Per-slug failures
    /// are tolerated (e.g. Notion not connected yet).
    func refreshVendoTokens() async {
        guard credentialsMode == .vendo, let service = try? activeVendoService() else { return }
        await service.refreshTokens()
        isAuthenticatedWithNotion = Keychain.get(Keychain.Key.vendoNotionToken) != nil
    }

    /// Current Vendo credit balance formatted for display (e.g. "$12.34"),
    /// or nil when unavailable.
    func vendoBalanceDescription() async -> String? {
        guard credentialsMode == .vendo,
              let service = try? activeVendoService(),
              let balance = try? await service.balance() else { return nil }
        let amount = Double(balance.creditsRemainingMicros) / 1_000_000
        let prefix = balance.currency == "USD" ? "$" : balance.currency + " "
        return String(format: "%@%.2f", prefix, amount)
    }
}
