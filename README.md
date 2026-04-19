# Notion Agent

A menu-bar Mac app: hold a push-to-talk key anywhere on your Mac to send a voice note plus the current app's context (URL, page title, selected text) to Claude, which routes the note into your Notion workspace.

- **Works everywhere**: Chrome, Safari, Arc, Brave, Edge, Preview, Books, Mail — any app the macOS Accessibility API or AppleScript can read from.
- **On-device transcription**: Apple `SFSpeechRecognizer`. No audio leaves your machine.
- **Full workspace access**: Claude drives a tool-use loop over `search_pages`, `list_recent_pages`, `read_page`, `create_page`, `append_blocks` — no local index, always fresh.
- **Conversation memory**: Follow-ups within ~10 minutes carry context, so "add this as well" targets the same page as the previous turn.
- **Global + per-page instructions**: A `NOTION.md` file is injected into every system prompt. Per-page rules go in a leading toggle block titled "🤖 Agent instructions" — `read_page` surfaces them so Claude honors them before editing.
- **Screen-wide context**: When nothing is selected, the agent can fall back to the frontmost window's readable text (via the Accessibility tree), so "what is this article about" works outside browsers too.
- **Follow-up notifications**: After a write, a notification with an **Open Page** action points straight at the affected Notion page.

## Quick start

### 1. Generate the Xcode project

Install [XcodeGen](https://github.com/yonaskolb/XcodeGen) once, then generate:

```
brew install xcodegen
xcodegen
open NotionAgent.xcodeproj
```

Build and run from Xcode (`⌘R`). The app appears as a menu bar icon (no dock icon).

### 2. Register a Notion public integration

1. Go to https://www.notion.so/my-integrations and create a new integration.
2. Type: **Public integration**.
3. Under **OAuth Domain & URIs** → redirect URI, add:
   `http://localhost:53682/callback`
4. Copy the **OAuth client ID** and **OAuth client secret**.

### 3. Get an Anthropic API key

https://console.anthropic.com — create a key starting with `sk-ant-…`.

### 4. Configure the app

Open **Settings** from the menu bar icon:
- **Accounts** tab: paste your Anthropic key, Notion client ID + secret, then click **Sign in to Notion** and authorize your workspace.
- **Agent** tab: paste the URL of the Notion page where new notes should be created (the "parent"), and optionally click **Edit NOTION.md** to set workspace-wide instructions for the agent.

### 5. Grant system permissions

**Permissions** tab in Settings has quick-open buttons for each. Notion Agent needs:

| Permission | Why |
|---|---|
| Microphone | Record while you hold the hotkey |
| Speech Recognition | On-device transcription |
| Accessibility | Read the selected text from the focused UI element in any app |
| Automation (Apple Events) | Query Chrome / Safari / Arc / Brave / Edge for the URL, title, and selection |

For **selected-text-in-browser** to work via JavaScript, also enable *"Allow JavaScript from Apple Events"* once in the browser's Develop menu (Safari: Develop menu → Allow JavaScript from Apple Events; Chrome/Arc/Brave/Edge: View → Developer → Allow JavaScript from Apple Events).

### 6. Use it

Hold **⌥ Space** anywhere on your Mac. Speak. Release.

Examples:
- While looking at an article: *"Start a notes page for this article."*
- After selecting a passage: *"Add this to my notes on Thinking Fast and Slow."*
- With nothing selected: *"Create a doc called weekly planning."*
- Follow-up within ~10 min: *"Add this as well"* — targets the same page as the previous turn without naming it.

The menu bar icon shows the status; open the menu to see the live transcript and last result. When a conversation is active, a **Reset** button appears in the menu so you can end the thread manually.

## Guiding the agent

- **Workspace-wide rules** — edit `~/Library/Application Support/NotionAgent/NOTION.md` (or click **Edit NOTION.md** in Settings → Agent). Anything here is prepended to the system prompt.
- **Per-page rules** — at the top of a Notion page, add a toggle block titled `🤖 Agent instructions` (or anything starting with "Agent instructions"). `read_page` pulls these out and returns them alongside the page contents, so Claude obeys them before editing.

## Stack

- Swift + SwiftUI (macOS 14+)
- `MenuBarExtra` for the menu bar UI
- `NSEvent` global monitors for the push-to-talk hotkey
- `SFSpeechRecognizer` + `AVAudioEngine` for on-device STT
- `NSAppleScript` for browser context, `AXUIElement` for everything else
- `Network.framework` mini HTTP server for the Notion OAuth callback
- Direct Anthropic Messages API (tool use + prompt caching on system prompt and tools)

## File tree

```
NotionAgent/
├── App/                   # @main, AppDelegate, AppState
├── UI/                    # MenuBarView, SettingsView
├── Hotkey/                # HotkeyManager (⌥ Space push-to-talk)
├── Speech/                # SpeechRecognizer (SFSpeechRecognizer wrapper)
├── Context/               # ContextCapture (browser AppleScript + AX tree walk)
├── Notion/                # OAuth, REST client, tool definitions
├── Claude/                # Anthropic Messages API client
├── Agent/                 # Tool-use loop
├── Memory/                # ConversationStore (JSON sliding window)
├── Instructions/          # InstructionsLoader (NOTION.md)
├── Notifications/         # NotificationService (UNUserNotificationCenter)
├── Keychain/              # Secret storage
└── Resources/             # Info.plist, entitlements
```

## Known limitations

- Hotkey is hard-coded to ⌥ Space. Rebinding lives on the roadmap.
- Selection-from-browser relies on AppleScript JavaScript execution, which the user must enable per-browser once.
- The app is unsandboxed (needed for AppleScript + global event monitoring + Accessibility). This means it's not distributable via the Mac App Store, which is fine for a personal tool.
- Voice notes longer than ~60 seconds may hit `SFSpeechRecognizer`'s continuous on-device limits on some machines.
