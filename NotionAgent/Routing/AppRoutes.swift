import Foundation

/// A routing rule: when the frontmost app matches `pattern`, new pages land
/// under `pageId`. `pattern` is a case-insensitive substring match against
/// either the bundle ID ("com.slack.Slack") or the localized app name.
struct AppRouteRule: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var pattern: String     // e.g. "Slack" or "com.tinyspeck"
    var title: String       // human-readable target label
    var pageId: String
    var pageUrl: String?
}

enum AppRoutesStore {
    static let key = "appRoutes_v1"

    static func load(defaults: UserDefaults = .standard) -> [AppRouteRule] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([AppRouteRule].self, from: data) else {
            return []
        }
        return list
    }

    static func save(_ rules: [AppRouteRule], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        defaults.set(data, forKey: key)
        NotificationCenter.default.post(name: .appRoutesDidChange, object: nil)
    }

    /// First rule whose pattern appears in the bundle ID or app name (case-insensitive).
    static func match(bundleId: String?, appName: String?, defaults: UserDefaults = .standard) -> AppRouteRule? {
        let rules = load(defaults: defaults)
        let targets = [bundleId, appName].compactMap { $0?.lowercased() }
        return rules.first { rule in
            let p = rule.pattern.trimmingCharacters(in: .whitespaces).lowercased()
            guard !p.isEmpty, !rule.pageId.isEmpty else { return false }
            return targets.contains { $0.contains(p) }
        }
    }
}

extension Notification.Name {
    static let appRoutesDidChange = Notification.Name("AppRoutesDidChange")
}
