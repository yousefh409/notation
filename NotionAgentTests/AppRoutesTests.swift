import XCTest
@testable import NotionAgent

final class AppRoutesTests: XCTestCase {

    private var suite: UserDefaults!
    private let suiteName = "NotionAgentTests.AppRoutes"

    override func setUp() {
        super.setUp()
        suite = UserDefaults(suiteName: suiteName)
        suite.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        suite.removePersistentDomain(forName: suiteName)
        suite = nil
        super.tearDown()
    }

    // MARK: - Persistence

    func testLoadEmptyByDefault() {
        XCTAssertEqual(AppRoutesStore.load(defaults: suite), [])
    }

    func testSaveAndLoadRoundTrip() {
        let r = AppRouteRule(pattern: "Slack", title: "Team Notes", pageId: "p1", pageUrl: "https://notion.so/p1")
        AppRoutesStore.save([r], defaults: suite)

        let out = AppRoutesStore.load(defaults: suite)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out.first?.pattern, "Slack")
        XCTAssertEqual(out.first?.pageId, "p1")
    }

    func testSavePostsAppRoutesDidChangeNotification() {
        let exp = expectation(forNotification: .appRoutesDidChange, object: nil)
        AppRoutesStore.save([], defaults: suite)
        wait(for: [exp], timeout: 1.0)
    }

    // MARK: - match

    func testMatchByAppNameCaseInsensitive() {
        AppRoutesStore.save(
            [AppRouteRule(pattern: "slack", title: "Team", pageId: "p1")],
            defaults: suite
        )
        let hit = AppRoutesStore.match(bundleId: nil, appName: "Slack", defaults: suite)
        XCTAssertEqual(hit?.pageId, "p1")
    }

    func testMatchByBundleIdCaseInsensitive() {
        AppRoutesStore.save(
            [AppRouteRule(pattern: "TINYspeck", title: "T", pageId: "p2")],
            defaults: suite
        )
        let hit = AppRoutesStore.match(bundleId: "com.tinyspeck.slackmacgap", appName: "Slack", defaults: suite)
        XCTAssertEqual(hit?.pageId, "p2")
    }

    func testMatchSubstringOfAppName() {
        AppRoutesStore.save(
            [AppRouteRule(pattern: "visual studio", title: "VS Code Notes", pageId: "p3")],
            defaults: suite
        )
        let hit = AppRoutesStore.match(bundleId: nil, appName: "Visual Studio Code", defaults: suite)
        XCTAssertEqual(hit?.pageId, "p3")
    }

    func testMatchReturnsFirstMatchingRuleInOrder() {
        AppRoutesStore.save([
            AppRouteRule(pattern: "chrome", title: "Web", pageId: "first"),
            AppRouteRule(pattern: "chrome", title: "Other", pageId: "second"),
        ], defaults: suite)

        let hit = AppRoutesStore.match(bundleId: "com.google.Chrome", appName: "Google Chrome", defaults: suite)
        XCTAssertEqual(hit?.pageId, "first")
    }

    func testMatchIgnoresRulesWithEmptyPattern() {
        AppRoutesStore.save([
            AppRouteRule(pattern: "", title: "Bad", pageId: "pBad"),
            AppRouteRule(pattern: "slack", title: "OK", pageId: "pOK"),
        ], defaults: suite)

        let hit = AppRoutesStore.match(bundleId: nil, appName: "Slack", defaults: suite)
        XCTAssertEqual(hit?.pageId, "pOK")
    }

    func testMatchIgnoresRulesWithEmptyPageId() {
        AppRoutesStore.save([
            AppRouteRule(pattern: "slack", title: "Bad", pageId: ""),
        ], defaults: suite)

        XCTAssertNil(AppRoutesStore.match(bundleId: nil, appName: "Slack", defaults: suite))
    }

    func testMatchIgnoresWhitespaceOnlyPattern() {
        AppRoutesStore.save([
            AppRouteRule(pattern: "   ", title: "Bad", pageId: "pBad"),
        ], defaults: suite)

        XCTAssertNil(AppRoutesStore.match(bundleId: "anything", appName: "something", defaults: suite))
    }

    func testMatchReturnsNilWhenNoPatternMatches() {
        AppRoutesStore.save([
            AppRouteRule(pattern: "slack", title: "OK", pageId: "p"),
        ], defaults: suite)

        XCTAssertNil(AppRoutesStore.match(bundleId: "com.apple.Finder", appName: "Finder", defaults: suite))
    }

    func testMatchHandlesNilInputs() {
        AppRoutesStore.save([
            AppRouteRule(pattern: "slack", title: "OK", pageId: "p"),
        ], defaults: suite)

        XCTAssertNil(AppRoutesStore.match(bundleId: nil, appName: nil, defaults: suite))
    }
}
