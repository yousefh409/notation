import Foundation

/// Loads the user-editable global instructions file (`NOTION.md`) and exposes
/// its location for UI "edit" buttons. Creates a sample file on first run.
final class InstructionsLoader {

    let fileURL: URL

    init(fileURL: URL? = nil) {
        let fm = FileManager.default
        if let fileURL {
            self.fileURL = fileURL
            try? fm.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } else {
            let appSupport = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
                ?? fm.temporaryDirectory
            let dir = appSupport.appendingPathComponent("NotionAgent", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("NOTION.md")
        }

        if !fm.fileExists(atPath: self.fileURL.path) {
            try? Self.defaultTemplate.write(to: self.fileURL, atomically: true, encoding: .utf8)
        }
    }

    /// Returns the current contents, or empty string if the file is missing.
    func current() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
    }

    /// Formatted for inclusion at the bottom of the system prompt.
    /// Returns nil if the file is empty or all-commented.
    func systemPromptFragment() -> String? {
        let raw = current().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        // Strip lines beginning with `<!--` to support editable comments in the template.
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("<!--") && !$0.contains("-->") }
        let stripped = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    private static let defaultTemplate = """
    <!--
    NOTION.md — your global instructions for the Notion Agent.
    These are appended to every turn's system prompt.
    Edit freely. Lines wrapped in HTML comments are ignored.
    -->

    # My Notion Agent

    ## Style
    - Keep notes terse and direct. No filler.
    - When quoting, use a quote block; keep commentary in a separate paragraph below.

    ## Naming conventions
    - Book notes pages are titled "[Book Title] — Notes".
    - Articles are logged under the "Reading log" page as bullets with the title + source URL.

    ## Default behaviors
    - If I'm on a webpage and say "note this", append a bullet to "Reading log" with the page title, URL, and my commentary.
    """
}
