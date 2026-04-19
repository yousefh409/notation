import AppKit
import ApplicationServices

struct CapturedContext: Equatable {
    var appName: String
    var bundleId: String?
    var url: String?
    var pageTitle: String?
    var selectedText: String?
    /// Readable text from the frontmost window's AX tree, truncated. Populated when
    /// nothing is selected so the agent still has something to work with.
    var windowText: String?
    /// Base64-encoded PNG of the focused window at capture time. Sent to Claude as
    /// vision input so it can see diagrams, images, and layout the AX tree misses.
    var screenshotPNGBase64: String?
    /// Clipboard text at capture time (if any). Often the thing a user is about to
    /// note on, so we pass it through as supplemental context.
    var clipboardText: String?

    var isBrowser: Bool { url != nil }
}

/// Grabs context from whichever app was frontmost when the hotkey fired.
/// Tries browser (AppleScript) first, then Accessibility API selected text.
final class ContextCapture {

    func grabFromFrontmostApp() -> CapturedContext? {
        guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
        let name = front.localizedName ?? "Unknown"
        let bid = front.bundleIdentifier

        var ctx = CapturedContext(appName: name, bundleId: bid)

        if let bid, let browser = BrowserScripting.browser(for: bid) {
            if let (url, title, selection) = browser.query() {
                ctx.url = url
                ctx.pageTitle = title
                ctx.selectedText = selection?.nonEmpty
            }
        }

        // Always try the AX selection as a fallback / augmentation.
        if ctx.selectedText == nil, let sel = Self.selectionViaAX() {
            ctx.selectedText = sel
        }

        // If there's still no selection, grab the window's readable text so the agent
        // has context for things like "what is this article about".
        if ctx.selectedText == nil {
            ctx.windowText = Self.frontmostWindowText(maxChars: 3500)
        }

        // Clipboard as supplemental context — cheap and often exactly what the user
        // is about to note on.
        if let clip = NSPasteboard.general.string(forType: .string)?.nonEmpty,
           clip.count <= 4000 {
            ctx.clipboardText = clip
        }

        // Screenshot of the focused window for Claude vision. Done last so a failure
        // here (missing Screen Recording permission) doesn't drop the textual context.
        ctx.screenshotPNGBase64 = ScreenshotCapture.focusedWindowBase64()

        return ctx
    }

    /// Reads the selected text from the focused UI element via the Accessibility API.
    private static func selectionViaAX() -> String? {
        guard AXIsProcessTrusted() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused)
        guard status == .success, let element = focused else { return nil }

        var selected: CFTypeRef?
        let r = AXUIElementCopyAttributeValue(element as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected)
        guard r == .success, let text = selected as? String else { return nil }
        return text.nonEmpty
    }

    /// Walks the frontmost app's focused window AX subtree and concatenates any
    /// `AXValue` / `AXTitle` / `AXDescription` strings it finds, up to `maxChars`.
    /// Returns nil if Accessibility isn't granted or no window is readable.
    static func frontmostWindowText(maxChars: Int) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }

        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let window = focusedWindow else { return nil }

        var collected: [String] = []
        var total = 0
        var visited = 0
        walkAX(element: window as! AXUIElement, depth: 0, maxDepth: 14, visited: &visited, maxNodes: 3000) { text in
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.count > 1 else { return true }
            collected.append(t)
            total += t.count + 1
            return total < maxChars
        }
        let joined = collected.joined(separator: "\n")
        return joined.isEmpty ? nil : String(joined.prefix(maxChars))
    }

    /// Recursive AX walker. `handler` returns false to abort traversal.
    private static func walkAX(
        element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        visited: inout Int,
        maxNodes: Int,
        handler: (String) -> Bool
    ) {
        visited += 1
        if visited > maxNodes || depth > maxDepth { return }

        for attr in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
               let s = value as? String, !s.isEmpty {
                if !handler(s) { return }
                break
            }
        }

        var children: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
           let arr = children as? [AXUIElement] {
            for child in arr {
                if visited > maxNodes { return }
                walkAX(element: child, depth: depth + 1, maxDepth: maxDepth, visited: &visited, maxNodes: maxNodes, handler: handler)
            }
        }
    }
}

// MARK: - Browser scripting

private enum BrowserScripting {

    static func browser(for bundleId: String) -> BrowserDriver? {
        switch bundleId {
        case "com.google.Chrome",
             "com.google.Chrome.canary",
             "com.brave.Browser",
             "com.microsoft.edgemac",
             "com.vivaldi.Vivaldi",
             "company.thebrowser.Browser":
            return ChromiumDriver(bundleId: bundleId)
        case "com.apple.Safari", "com.apple.SafariTechnologyPreview":
            return SafariDriver(bundleId: bundleId)
        default:
            return nil
        }
    }

    protocol BrowserDriver {
        /// (url, title, optional selection). Returns nil if the script fails.
        func query() -> (String, String, String?)?
    }

    struct ChromiumDriver: BrowserDriver {
        let bundleId: String

        func query() -> (String, String, String?)? {
            // "Google Chrome" application name varies by variant.
            let appName = Self.appName(for: bundleId)
            let urlScript = "tell application \"\(appName)\" to get URL of active tab of front window"
            let titleScript = "tell application \"\(appName)\" to get title of active tab of front window"
            // JS requires "Allow JavaScript from Apple Events" in the browser's Developer menu.
            let selScript = "tell application \"\(appName)\" to tell active tab of front window to execute javascript \"window.getSelection().toString()\""

            guard let url = runAppleScript(urlScript)?.nonEmpty,
                  let title = runAppleScript(titleScript) else { return nil }
            let sel = runAppleScript(selScript)?.nonEmpty
            return (url, title, sel)
        }

        private static func appName(for bundleId: String) -> String {
            switch bundleId {
            case "com.google.Chrome": return "Google Chrome"
            case "com.google.Chrome.canary": return "Google Chrome Canary"
            case "com.brave.Browser": return "Brave Browser"
            case "com.microsoft.edgemac": return "Microsoft Edge"
            case "com.vivaldi.Vivaldi": return "Vivaldi"
            case "company.thebrowser.Browser": return "Arc"
            default: return "Google Chrome"
            }
        }
    }

    struct SafariDriver: BrowserDriver {
        let bundleId: String

        func query() -> (String, String, String?)? {
            let appName = bundleId == "com.apple.SafariTechnologyPreview" ? "Safari Technology Preview" : "Safari"
            let urlScript = "tell application \"\(appName)\" to get URL of current tab of front window"
            let titleScript = "tell application \"\(appName)\" to get name of current tab of front window"
            let selScript = "tell application \"\(appName)\" to do JavaScript \"window.getSelection().toString()\" in current tab of front window"

            guard let url = runAppleScript(urlScript)?.nonEmpty,
                  let title = runAppleScript(titleScript) else { return nil }
            let sel = runAppleScript(selScript)?.nonEmpty
            return (url, title, sel)
        }
    }
}

private func runAppleScript(_ source: String) -> String? {
    var error: NSDictionary?
    guard let script = NSAppleScript(source: source) else { return nil }
    let result = script.executeAndReturnError(&error)
    if error != nil { return nil }
    return result.stringValue
}

extension String {
    fileprivate var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
