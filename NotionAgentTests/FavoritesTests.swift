import XCTest
@testable import NotionAgent

final class FavoritesTests: XCTestCase {

    private var suite: UserDefaults!
    private let suiteName = "NotionAgentTests.Favorites"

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

    // MARK: - Favorite

    func testTodaysDailyTitleUsesYYYYMMDD() {
        let fav = Favorite(slot: 1, title: "Journal", pageId: "x", pageUrl: nil, isDaily: true)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let comps = DateComponents(year: 2026, month: 4, day: 19, hour: 12)
        let date = cal.date(from: comps)!
        XCTAssertEqual(fav.todaysDailyTitle(calendar: cal, now: date), "2026-04-19")
    }

    func testTodaysDailyTitleDiffersAcrossDates() {
        let fav = Favorite(slot: 2, title: "Log", pageId: "p", isDaily: true)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let d1 = Date(timeIntervalSince1970: 1_000_000_000) // 2001-09-09
        let d2 = Date(timeIntervalSince1970: 1_100_000_000) // 2004-11-09
        XCTAssertNotEqual(
            fav.todaysDailyTitle(calendar: cal, now: d1),
            fav.todaysDailyTitle(calendar: cal, now: d2)
        )
    }

    // MARK: - FavoritesStore

    func testLoadReturnsEmptyWhenNothingStored() {
        XCTAssertEqual(FavoritesStore.load(defaults: suite), [])
    }

    func testSaveThenLoadRoundTrip() {
        let a = Favorite(slot: 1, title: "Inbox", pageId: "abc", pageUrl: "https://notion.so/abc")
        let b = Favorite(slot: 3, title: "Journal", pageId: "def", isDaily: true)
        FavoritesStore.save([a, b], defaults: suite)

        let loaded = FavoritesStore.load(defaults: suite)
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded[0].title, "Inbox")
        XCTAssertEqual(loaded[0].slot, 1)
        XCTAssertEqual(loaded[0].pageUrl, "https://notion.so/abc")
        XCTAssertEqual(loaded[1].isDaily, true)
    }

    func testFavoriteForSlotReturnsMatchingEntry() {
        let a = Favorite(slot: 1, title: "Inbox", pageId: "aaaa")
        let b = Favorite(slot: 2, title: "Scratch", pageId: "bbbb")
        FavoritesStore.save([a, b], defaults: suite)

        let hit = FavoritesStore.favorite(forSlot: 2, defaults: suite)
        XCTAssertNotNil(hit)
        XCTAssertEqual(hit?.pageId, "bbbb")
    }

    func testFavoriteForSlotIgnoresRowsWithEmptyPageId() {
        let a = Favorite(slot: 1, title: "Placeholder", pageId: "")
        FavoritesStore.save([a], defaults: suite)

        XCTAssertNil(FavoritesStore.favorite(forSlot: 1, defaults: suite))
    }

    func testFavoriteForSlotReturnsNilWhenSlotUnused() {
        let a = Favorite(slot: 1, title: "Inbox", pageId: "aaaa")
        FavoritesStore.save([a], defaults: suite)

        XCTAssertNil(FavoritesStore.favorite(forSlot: 5, defaults: suite))
    }

    func testSavePostsFavoritesDidChangeNotification() {
        let exp = expectation(forNotification: .favoritesDidChange, object: nil)
        FavoritesStore.save([], defaults: suite)
        wait(for: [exp], timeout: 1.0)
    }

    func testSaveOverwritesPreviousList() {
        FavoritesStore.save([Favorite(slot: 1, title: "Old", pageId: "old")], defaults: suite)
        FavoritesStore.save([Favorite(slot: 2, title: "New", pageId: "new")], defaults: suite)

        let loaded = FavoritesStore.load(defaults: suite)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.title, "New")
    }
}
