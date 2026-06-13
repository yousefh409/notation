# Notion Agent

A menu-bar Mac app: hold a push-to-talk key anywhere on your Mac to send a voice note plus the current app's context (URL, page title, selected text, a screenshot of the focused window) to Claude, which routes the note into your Notion workspace.

- **Works everywhere**: Chrome, Safari, Arc, Brave, Edge, Preview, Books, Mail — any app the macOS Accessibility API or AppleScript can read from.
- **One-click setup via Vendo**: connect a [Vendo](https://vendo.run) account and you get Notion access and Claude in one step — no API keys, no integration registration. Claude usage is billed to your Vendo balance.
- **On-device transcription**: Apple `SFSpeechRecognizer`. No audio leaves your machine.
- **Full workspace access**: Claude drives a tool-use loop over `search_pages`, `list_recent_pages`, `read_page`, `create_page`, `append_blocks` — no local index, always fresh.
- **Sees what you see**: selected text, the frontmost window's readable text, the clipboard, and a screenshot of the focused window (Claude vision) all ride along as context.
- **Conversation memory**: Follow-ups within ~10 minutes carry context, so "add this as well" targets the same page as the previous turn.
- **Favorites & routing**: pin favorite Notion pages to their own hotkeys, and route notes per app (e.g. everything captured from Mail goes to the Inbox page).
- **Quick-capture mode**: skip Claude entirely and dump the transcript straight onto a page when speed matters.
- **Safety nets**: an Undo HUD after every write, optional confirm-before-write mode, and a History tab of past actions.
- **Global + per-page instructions**: a `NOTION.md` file is injected into every system prompt. Per-page rules go in a leading toggle block titled "🤖 Agent instructions" — `read_page` surfaces them so Claude honors them before editing.
- **Follow-up notifications**: after a write, a notification with an **Open Page** action points straight at the affected Notion page.

## Install

Grab `NotionAgent.dmg` from a release (or build it yourself, below), drag **Notion Agent** to Applications, and launch. The app lives in the menu bar — no dock icon.

## Quick start

### Option A — Connect with Vendo (recommended)

One account gets you both Notion access and Claude, billed to your Vendo balance.

1. Get a Vendo API key at [vendo.run](https://vendo.run) — or run `vendo login` if you have the CLI.
2. Open **Settings → Connections** from the menu bar icon.
3. Paste the key, or click **Import from Vendo CLI** to pick it up from `~/.vendo/config.json`.
4. Click **Connect Notion** — your browser opens Vendo's hosted flow; authorize your workspace and you're done.

Claude calls go through Vendo's Anthropic proxy and draw on your Vendo balance (top up at [vendo.run/billing](https://vendo.run/billing)). The Connections tab shows your workspace and remaining balance.

### Option B — Bring your own keys (advanced)

Manual setup lives under **Settings → Connections → Advanced**:

1. **Notion**: create a [public integration](https://www.notion.so/my-integrations) with redirect URI `http://localhost:53682/callback`, paste its OAuth client ID + secret, then click **Sign in to Notion**.
2. **Anthropic**: paste an API key (`sk-ant-…`) from [console.anthropic.com](https://console.anthropic.com).

### Pick a destination

In **Settings → Agent**, paste the URL of the Notion page where new notes should be created (the "parent"). Optionally click **Edit NOTION.md** to set workspace-wide instructions for the agent.

### Grant permissions

The **Welcome** tab walks you through these with quick-open buttons:

| Permission | Why |
|---|---|
| Microphone | Record while you hold the hotkey |
| Speech Recognition | On-device transcription |
| Accessibility | Read the selected text from the focused UI element in any app |
| Automation (Apple Events) | Query Chrome / Safari / Arc / Brave / Edge for the URL, title, and selection |
| Screen Recording | Screenshot the focused window so Claude can see diagrams, images, and layout |

For **selected-text-in-browser** to work via JavaScript, also enable *"Allow JavaScript from Apple Events"* once in the browser's Develop menu (Safari: Develop menu → Allow JavaScript from Apple Events; Chrome/Arc/Brave/Edge: View → Developer → Allow JavaScript from Apple Events).

### Use it

Hold the push-to-talk hotkey (default **⌥ Space** — rebindable in **Settings → Capture**, where you can also switch to tap-to-toggle). Speak. Release.

- While looking at an article: *"Start a notes page for this article."*
- After selecting a passage: *"Add this to my notes on Thinking Fast and Slow."*
- With nothing selected: *"Create a doc called weekly planning."*
- Follow-up within ~10 min: *"Add this as well"* — targets the same page as the previous turn without naming it.
- Hold **Shift** with the hotkey for a dry run (the agent plans but writes nothing).

The menu bar icon shows the status; open the menu for the live transcript and last result. **⌃⌥R** resets conversation memory from anywhere.

## Building from source

```sh
brew install xcodegen
xcodegen                      # generates NotionAgent.xcodeproj (gitignored)
open NotionAgent.xcodeproj    # build & run with ⌘R
```

Or from the command line:

```sh
xcodebuild -project NotionAgent.xcodeproj -scheme NotionAgent build
```

To produce distributable artifacts (Release build → `dist/NotionAgent-<version>.zip` + `.dmg`):

```sh
scripts/package.sh
```

Signing defaults to ad-hoc. For a notarized Developer ID build, store the
notarization credentials in a keychain profile once (keeps the app-specific
password out of the process list):

```sh
xcrun notarytool store-credentials notary-profile \
  --apple-id you@example.com --team-id ABCDE12345
```

then:

```sh
DEVELOPMENT_TEAM=ABCDE12345 \
CODE_SIGN_IDENTITY="Developer ID Application" \
NOTARY_KEYCHAIN_PROFILE=notary-profile \
scripts/package.sh
```

(Fallback: `APPLE_TEAM_ID`, `APPLE_ID`, `APPLE_APP_PASSWORD` instead of the
profile — the password is then visible in `ps` while notarytool runs.)

The app icon is generated, not hand-drawn — tweak and re-run `swift scripts/generate-icon.swift`.

## Guiding the agent

- **Workspace-wide rules** — edit `~/Library/Application Support/NotionAgent/NOTION.md` (or click **Edit NOTION.md** in Settings → Agent). Anything here is prepended to the system prompt.
- **Per-page rules** — at the top of a Notion page, add a toggle block titled `🤖 Agent instructions` (or anything starting with "Agent instructions"). `read_page` pulls these out and returns them alongside the page contents, so Claude obeys them before editing.

## Stack

- Swift + SwiftUI (macOS 14+), project generated with XcodeGen
- `MenuBarExtra` for the menu bar UI
- `NSEvent` global monitors for the push-to-talk hotkey
- `SFSpeechRecognizer` + `AVAudioEngine` for on-device STT
- `NSAppleScript` for browser context, `AXUIElement` for everything else, ScreenCaptureKit for the focused-window screenshot
- [vendo-sdk-swift](https://github.com/runvendo/vendo-sdk-swift) for Vendo credentials (Notion token + Claude proxy)
- `Network.framework` mini HTTP server for the manual-mode Notion OAuth callback
- Anthropic Messages API (tool use + prompt caching), routed through Vendo's proxy in Vendo mode

## File tree

```
NotionAgent/
├── App/                   # @main, AppDelegate, AppState
├── UI/                    # Menu bar, settings tabs, HUDs
├── Hotkey/                # Push-to-talk + secondary hotkeys
├── Speech/                # SpeechRecognizer (SFSpeechRecognizer wrapper)
├── Context/               # ContextCapture (AppleScript + AX walk + screenshot)
├── Notion/                # OAuth, REST client, tool definitions
├── Claude/                # Anthropic Messages API client
├── Vendo/                 # VendoService, credential modes
├── Agent/                 # Tool-use loop
├── Favorites/             # Pinned pages + their hotkeys
├── Routing/               # Per-app routing rules
├── Memory/                # ConversationStore (JSON sliding window)
├── Instructions/          # InstructionsLoader (NOTION.md)
├── Notifications/         # NotificationService (UNUserNotificationCenter)
├── Actions/               # Action history log
├── Keychain/              # Secret storage
└── Resources/             # Info.plist, entitlements, asset catalog
```

## Known limitations

- Selection-from-browser relies on AppleScript JavaScript execution, which the user must enable per-browser once.
- The app is unsandboxed (needed for AppleScript + global event monitoring + Accessibility), so it isn't Mac App Store distributable. It does run with the hardened runtime in Release for notarization.
- Voice notes longer than ~60 seconds may hit `SFSpeechRecognizer`'s continuous on-device limits on some machines.
