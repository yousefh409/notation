import XCTest
@testable import NotionAgent

final class InstructionsLoaderTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotionAgentTests-Instr-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDir)
        tempDir = nil
        super.tearDown()
    }

    private func url(named name: String = "NOTION.md") -> URL {
        tempDir.appendingPathComponent(name)
    }

    // MARK: - first-run template

    func testFirstRunWritesDefaultTemplate() throws {
        let fileURL = url()
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))

        let loader = InstructionsLoader(fileURL: fileURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(loader.fileURL, fileURL)
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertTrue(content.contains("NOTION.md"))
        XCTAssertTrue(content.contains("# My Notion Agent"))
    }

    func testFirstRunDoesNotOverwriteExistingFile() throws {
        let fileURL = url()
        try "custom contents".write(to: fileURL, atomically: true, encoding: .utf8)

        _ = InstructionsLoader(fileURL: fileURL)

        let content = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(content, "custom contents")
    }

    // MARK: - current

    func testCurrentReturnsFileContents() throws {
        let fileURL = url()
        try "hello world".write(to: fileURL, atomically: true, encoding: .utf8)
        let loader = InstructionsLoader(fileURL: fileURL)
        XCTAssertEqual(loader.current(), "hello world")
    }

    func testCurrentReturnsEmptyWhenFileMissing() throws {
        let fileURL = url()
        let loader = InstructionsLoader(fileURL: fileURL)
        // Remove the file that the initializer just created.
        try FileManager.default.removeItem(at: fileURL)
        XCTAssertEqual(loader.current(), "")
    }

    // MARK: - systemPromptFragment

    func testSystemPromptFragmentStripsCommentLines() throws {
        let fileURL = url()
        let body = """
        <!-- leading comment -->
        Rule 1: always be terse.
        Rule 2: no emojis.
        <!-- trailing comment -->
        """
        try body.write(to: fileURL, atomically: true, encoding: .utf8)
        let loader = InstructionsLoader(fileURL: fileURL)
        let fragment = loader.systemPromptFragment()
        XCTAssertNotNil(fragment)
        XCTAssertFalse(fragment!.contains("leading comment"))
        XCTAssertFalse(fragment!.contains("trailing comment"))
        XCTAssertTrue(fragment!.contains("Rule 1"))
        XCTAssertTrue(fragment!.contains("Rule 2"))
    }

    func testSystemPromptFragmentReturnsNilWhenOnlyWhitespace() throws {
        let fileURL = url()
        try "   \n\t\n  \n".write(to: fileURL, atomically: true, encoding: .utf8)
        let loader = InstructionsLoader(fileURL: fileURL)
        XCTAssertNil(loader.systemPromptFragment())
    }

    func testSystemPromptFragmentReturnsNilWhenOnlyComments() throws {
        let fileURL = url()
        try "<!-- a -->\n<!-- b -->".write(to: fileURL, atomically: true, encoding: .utf8)
        let loader = InstructionsLoader(fileURL: fileURL)
        XCTAssertNil(loader.systemPromptFragment())
    }

    func testSystemPromptFragmentReturnsNilWhenFileMissing() throws {
        let fileURL = url()
        let loader = InstructionsLoader(fileURL: fileURL)
        try FileManager.default.removeItem(at: fileURL)
        XCTAssertNil(loader.systemPromptFragment())
    }

    func testDefaultTemplateProducesUsableFragment() {
        // Exercise the real default template that ships to users.
        let fileURL = url()
        let loader = InstructionsLoader(fileURL: fileURL)
        let fragment = loader.systemPromptFragment()
        XCTAssertNotNil(fragment)
        XCTAssertTrue(fragment!.contains("My Notion Agent"))
        XCTAssertTrue(fragment!.contains("Style"))
    }
}
