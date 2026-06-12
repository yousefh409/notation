# Vendo Integration, UI Overhaul & Publish Readiness — Implementation Plan

> **For agentic workers:** Executed via dynamic Workflow orchestration (subagent-driven). Tasks are sequenced to avoid file conflicts; verification gates between phases.

**Goal:** Make Notion Agent a Vendo-native downloadable tool — one-click Notion connection and Anthropic billing through Vendo, a production-quality UI, and a publishable artifact — verified end to end on this Mac.

**Architecture:** A new Vendo service layer (Swift SDK, Vendo mode via injected env dict) resolves Notion and Anthropic credentials and writes them into the Keychain; the existing injectable `tokenProvider`/`keyProvider` closures in `NotionClient`/`ClaudeClient` become mode-aware reads, so all 211 existing tests stay green. Manual (BYOK) setup remains as an advanced fallback. Claude traffic in Vendo mode goes through `anthropic-proxy.vendo.run` (billed to the Vendo balance).

**Tech stack:** Swift/SwiftUI (macOS 14+), XcodeGen, vendo-sdk-swift 1.0.0 (SPM, GitHub), XCTest.

---

## Decisions (locked)

1. **Dual credential modes.** `vendo` (preferred) and `manual` (today's flow, kept under "Advanced"). Persisted app-wide; Vendo mode activates when a Vendo key is saved and validated.
2. **Desktop SDK init.** The SDK only enters Vendo mode via its env dict — the service constructs it with the stored key injected (`VENDO_API_KEY`), never relying on shell env.
3. **Token plumbing = refresh-into-Keychain.** Vendo tokens are fetched async at launch, after connect, and on auth failure, then stored in new Keychain keys (`vendo_api_key`, `vendo_notion_token`, `vendo_anthropic_key`). Client closures stay synchronous.
4. **Claude base URL is injectable.** Default Anthropic API; Vendo mode switches to the Vendo Anthropic proxy. Existing tests pin the default.
5. **Notion connect flow.** Open the SDK's hosted connect URL in the browser; poll `connections.list()` until the Notion connection reports connected (with timeout), then fetch + store the token and workspace name.
6. **Vendo key acquisition.** Paste field plus "Import from Vendo CLI" (reads `~/.vendo/config.json`, written by `vendo login`). Validate the key with a live `connections.list()` call before accepting.
7. **SPM dependency is remote** (`github.com/runvendo/vendo-sdk-swift` @ 1.0.0) so the project stays publishable.
8. **Settings restructure.** 7 cramped tabs → 5 in a wider window: Welcome (onboarding + permissions), Connections (Vendo-first accounts), Agent, Capture (favorites + routing + hotkeys), History.
9. **Publish as a Vendo downloadable.** Add `vendo.yaml` (integrations: notion, anthropic), validated with the `vendo` CLI.
10. **Out of scope** (recorded as known items, not built): Sparkle auto-update, Mac App Store sandboxing, multi-tenant JWT scoping.

## Phase 1 — Vendo core (sequential, one agent)

- Add the SPM package to `project.yml`; regenerate; confirm build.
- New `NotionAgent/Vendo/VendoService.swift`: holds the SDK client; key validation; connection listing; connect-URL opening; Notion-connection polling; token refresh that writes Keychain; balance lookup; clear-on-disconnect.
- New Keychain keys + `CredentialsMode` resolution; mode-aware default providers for `NotionClient` and `ClaudeClient`; injectable Claude base URL.
- `AppState` wiring: connect/disconnect actions, refresh-on-launch, refresh-on-auth-error retry (once) during agent runs.
- TDD throughout: new tests for the resolver, base-URL selection, VendoService behavior against `MockURLProtocol` (token fetch, poll loop, key validation), Keychain keys pinned. All existing tests must stay green. Frequent commits.

## Phase 2 — UI overhaul (after Phase 1; owns all UI files)

- Connections tab redesigned Vendo-first: connect cards for Vendo / Notion / Claude with status, workspace name, balance; manual setup collapsed under "Advanced".
- Onboarding: auto-open Welcome on first launch; checklist gains Accessibility + Automation steps; every step gets an action button; test-write honesty (report archive failures).
- Fix the full audit list: status text line limits, dynamic hotkey names in copy (no hard-coded "⌥Space"), Permissions copy count, routing rule delete buttons, History empty state + Clear, Undo HUD Esc handling, saved-feedback on all save actions, page-picker URL loss, stale error auto-clear, empty-workspace-name display, model picker safety for unknown tags.
- Visual polish: consistent SF Symbols (no emoji in HUD traces), semantic colors, smooth transitions in the menu popover, HUD sizing, menu-bar icon states, accessibility labels on icon-only controls, Reduce Motion respect.

## Phase 3 — Publish readiness (parallel with Phase 2; disjoint files)

- App icon: generate a proper icon set (asset catalog + `ASSETCATALOG_COMPILER_APPICON_NAME`).
- `Info.plist`: copyright, `LSApplicationCategoryType` (productivity), bump version to 1.0.0.
- Hardened-runtime-ready entitlements (audio input, Apple Events) and `project.yml` signing knobs (team injectable; ad-hoc default for local).
- Migrate `ScreenshotCapture` off deprecated `CGWindowListCreateImage` to ScreenCaptureKit.
- `vendo.yaml` manifest (downloadable tool; integrations notion + anthropic) validated with `vendo validate`.
- `scripts/package.sh`: archive → export → zip + DMG, with notarization hooks (skipped when no team identity).
- README rewrite to match the Vendo-first reality.

## Phase 4 — Verification gate

- `xcodegen` + full `xcodebuild test` green.
- Multi-agent code review (correctness, concurrency, security) over the diff; verified findings fixed; suite re-run.

## Phase 5 — Live end-to-end (orchestrator, computer use)

- Build Release, launch on this Mac.
- Via computer use + browser: import Vendo key, connect Notion (user authorized this), set parent page, run onboarding test write, exercise a real agent turn through a non-voice path (retry window / quick capture), verify the page appears in Notion, screenshot evidence throughout.
- Final report with what was tested and any caveats.
