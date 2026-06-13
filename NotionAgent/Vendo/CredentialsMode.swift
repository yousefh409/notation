import Foundation

/// Which credential source the app uses: Vendo-managed (preferred) or
/// manual BYOK (the original flow, kept as an advanced fallback).
/// Persisted app-wide in UserDefaults; defaults to manual.
enum CredentialsMode: String {
    case vendo
    case manual

    static let defaultsKey = "credentialsMode"

    /// Direct Anthropic Messages endpoint (manual mode).
    static let manualClaudeEndpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    /// Vendo's Anthropic proxy — usage is billed against the Vendo balance.
    static let vendoClaudeEndpoint = URL(string: "https://anthropic-proxy.vendo.run/v1/messages")!

    static func current(defaults: UserDefaults = .standard) -> CredentialsMode {
        guard let raw = defaults.string(forKey: defaultsKey),
              let mode = CredentialsMode(rawValue: raw) else { return .manual }
        return mode
    }

    static func set(_ mode: CredentialsMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: defaultsKey)
    }

    /// Anthropic API key for this mode. `read` is injectable for tests.
    func anthropicKey(read: (String) -> String? = Keychain.get) -> String? {
        switch self {
        case .vendo: return read(Keychain.Key.vendoAnthropicKey)
        case .manual: return read(Keychain.Key.anthropicAPIKey)
        }
    }

    /// Notion bearer token for this mode. `read` is injectable for tests.
    func notionToken(read: (String) -> String? = Keychain.get) -> String? {
        switch self {
        case .vendo: return read(Keychain.Key.vendoNotionToken)
        case .manual: return read(Keychain.Key.notionAccessToken)
        }
    }

    /// Claude Messages endpoint for this mode.
    var claudeEndpoint: URL {
        switch self {
        case .vendo: return Self.vendoClaudeEndpoint
        case .manual: return Self.manualClaudeEndpoint
        }
    }

    // Convenience accessors that read the active mode first. Callers that
    // need more than one credential-derived value per operation (e.g. key AND
    // endpoint) must snapshot `current()` once and use the instance
    // accessors, so a mode switch mid-operation can't mix the two modes.

    /// Anthropic API key for the active mode. `read` is injectable for tests.
    static func anthropicKey(
        defaults: UserDefaults = .standard,
        read: (String) -> String? = Keychain.get
    ) -> String? {
        current(defaults: defaults).anthropicKey(read: read)
    }

    /// Notion bearer token for the active mode. `read` is injectable for tests.
    static func notionToken(
        defaults: UserDefaults = .standard,
        read: (String) -> String? = Keychain.get
    ) -> String? {
        current(defaults: defaults).notionToken(read: read)
    }

    /// Claude Messages endpoint for the active mode.
    static func claudeEndpoint(defaults: UserDefaults = .standard) -> URL {
        current(defaults: defaults).claudeEndpoint
    }
}
