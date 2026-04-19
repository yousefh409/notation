import Foundation

/// A single favorite: a named Notion page bound to a slot 1-5.
/// Slot N is invoked via ⌥N — recording starts with this page as the parent target.
struct Favorite: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var slot: Int          // 1...5
    var title: String      // user-facing label, e.g. "Daily journal"
    var pageId: String     // Notion page ID (with or without dashes)
    var pageUrl: String?   // optional original URL for opening
    /// When true, `pageId` is treated as the *parent* and the target is a
    /// dated child page (one per day, created on demand).
    var isDaily: Bool = false

    /// Title the daily child page should have (always today, never cached).
    func todaysDailyTitle(calendar: Calendar = .current, now: Date = Date()) -> String {
        let df = DateFormatter()
        df.calendar = calendar
        df.locale = Locale.current
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: now)
    }
}

/// Stores up to 5 favorites, persisted as JSON in UserDefaults.
enum FavoritesStore {
    static let key = "pageFavorites_v1"

    static func load(defaults: UserDefaults = .standard) -> [Favorite] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([Favorite].self, from: data) else {
            return []
        }
        return list
    }

    static func save(_ favorites: [Favorite], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(favorites) else { return }
        defaults.set(data, forKey: key)
        NotificationCenter.default.post(name: .favoritesDidChange, object: nil)
    }

    static func favorite(forSlot slot: Int, defaults: UserDefaults = .standard) -> Favorite? {
        load(defaults: defaults).first { $0.slot == slot && !$0.pageId.isEmpty }
    }
}

extension Notification.Name {
    static let favoritesDidChange = Notification.Name("FavoritesDidChange")
}
