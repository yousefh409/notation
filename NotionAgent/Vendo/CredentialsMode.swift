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

    /// Anthropic API key for the active mode. `read` is injectable for tests.
    static func anthropicKey(
        defaults: UserDefaults = .standard,
        read: (String) -> String? = Keychain.get
    ) -> String? {
        switch current(defaults: defaults) {
        case .vendo: return read(Keychain.Key.vendoAnthropicKey)
        case .manual: return read(Keychain.Key.anthropicAPIKey)
        }
    }

    /// Notion bearer token for the active mode. `read` is injectable for tests.
    static func notionToken(
        defaults: UserDefaults = .standard,
        read: (String) -> String? = Keychain.get
    ) -> String? {
        switch current(defaults: defaults) {
        case .vendo: return read(Keychain.Key.vendoNotionToken)
        case .manual: return read(Keychain.Key.notionAccessToken)
        }
    }

    /// Claude Messages endpoint for the active mode.
    static func claudeEndpoint(defaults: UserDefaults = .standard) -> URL {
        switch current(defaults: defaults) {
        case .vendo: return vendoClaudeEndpoint
        case .manual: return manualClaudeEndpoint
        }
    }
}
