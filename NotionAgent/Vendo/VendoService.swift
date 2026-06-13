import Foundation
import Vendo

/// Config written by `vendo login` to ~/.vendo/config.json.
struct VendoCLIConfig: Decodable, Equatable {
    let apiKey: String
    let apiBase: String?
    let tenantId: String?
    let appId: String?
}

/// What a Connection's untyped `status` string means for the connect flow.
enum VendoConnectionStatus: Equatable {
    case connected
    case pending
    case failed(String)
}

enum VendoServiceError: LocalizedError {
    case missingKey
    case connectionFailed(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .missingKey: return "No Vendo key saved. Connect Vendo in Settings first."
        case .connectionFailed(let msg): return msg
        case .timedOut: return "Timed out waiting for the Notion connection to complete."
        }
    }
}

/// Thin wrapper around the Vendo SDK. SDK calls stay one-liners; all
/// parsing/decision logic lives in static helpers so it is unit-testable
/// without the SDK (which hard-codes URLSession.shared).
final class VendoService {
    let client: Vendo
    private let apiKey: String

    /// IMPORTANT: the SDK detects Vendo mode ONLY via its env dict. A
    /// Finder-launched app has no shell env, so the stored key is injected
    /// as VENDO_API_KEY here — never rely on the process environment.
    init(apiKey: String, apiBase: String? = nil) throws {
        self.apiKey = apiKey
        client = try Vendo(baseURL: apiBase, env: ["VENDO_API_KEY": apiKey])
    }

    // MARK: - SDK calls (thin)

    /// Lists connections; also serves as live validation of the API key.
    func listConnections() async throws -> [Connection] {
        try await client.connections.list()
    }

    /// Builds the hosted connect page URL. `state` is deliberately nil: a
    /// CSRF state is only meaningful when verified on a return callback, and
    /// this app passes no `returnTo` — completion is detected by polling the
    /// connection status, so trust rests on the app key staying secret. A
    /// random state here would only look like protection without being any.
    func connectURL(slug: String) async throws -> URL {
        try await client.connectURL(slug: slug, returnTo: nil, state: nil)
    }

    func balance() async throws -> Balance {
        try await client.billing.balance()
    }

    /// Polls connections.list() until the slug reports connected, a failure
    /// status appears, the key fails persistently, or the timeout elapses.
    func waitForConnection(
        slug: String,
        timeout: TimeInterval = 180,
        interval: TimeInterval = 2
    ) async throws -> Connection {
        let attempts = Self.pollAttempts(timeout: timeout, interval: interval)
        var consecutiveErrors = 0
        var lastError: Error?
        for attempt in 0..<attempts {
            do {
                if let conn = try await client.connections.get(slug: slug) {
                    switch Self.interpretStatus(conn.status, errorMessage: conn.errorMessage) {
                    case .connected: return conn
                    case .failed(let message): throw VendoServiceError.connectionFailed(message)
                    case .pending: break
                    }
                }
                consecutiveErrors = 0
            } catch let error as VendoServiceError {
                throw error
            } catch {
                // Transient API errors are tolerated, but a key that fails
                // every poll (revoked mid-flow) should fail fast, not burn
                // the whole timeout.
                consecutiveErrors += 1
                lastError = error
                if consecutiveErrors >= 3 {
                    throw VendoServiceError.connectionFailed(error.localizedDescription)
                }
            }
            if attempt < attempts - 1 {
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
        if let lastError { throw VendoServiceError.connectionFailed(lastError.localizedDescription) }
        throw VendoServiceError.timedOut
    }

    /// Resolves fresh integration credentials and writes them into the
    /// Keychain. Failures are tolerated per slug (e.g. Notion not yet
    /// connected) and returned for optional reporting.
    ///
    /// Production contracts (live-verified, they differ from the SDK README):
    /// - Anthropic: the Vendo app key itself is the x-api-key the Anthropic
    ///   proxy accepts — no credential fetch involved.
    /// - Notion: the token rides along in connections.list() under
    ///   metadata.credential (the SDK's top-level `credential` field is not
    ///   populated by the server). The credentials-service `token()` call is
    ///   kept as a fallback.
    @discardableResult
    func refreshTokens() async -> [String: Error] {
        var failures: [String: Error] = [:]
        Keychain.set(apiKey, for: Keychain.Key.vendoAnthropicKey)
        do {
            let notion = try await client.connections.get(slug: "notion")
            if let token = Self.extractCredentialToken(
                connection: notion,
                preferredKeys: ["NOTION_TOKEN", "access_token", "NOTION_API_TOKEN"]
            ) {
                Keychain.set(token, for: Keychain.Key.vendoNotionToken)
            } else {
                Keychain.set(try await client.token("notion"), for: Keychain.Key.vendoNotionToken)
            }
        } catch { failures["notion"] = error }
        return failures
    }

    /// Digs the provider token out of a Connection. The server vends the
    /// decrypted credential dict under metadata.credential; the SDK's
    /// `credential` property is checked first in case a future server
    /// version starts populating it.
    static func extractCredentialToken(
        connection: Connection?,
        preferredKeys: [String]
    ) -> String? {
        guard let connection else { return nil }
        var dict: [String: Any] = connection.credential?.mapValues(\.value) ?? [:]
        if dict.isEmpty, let nested = connection.metadata?["credential"]?.value as? [String: Any] {
            dict = nested
        }
        for key in preferredKeys {
            if let token = dict[key] as? String, !token.isEmpty { return token }
        }
        return dict.keys.sorted()
            .compactMap { dict[$0] as? String }
            .first { !$0.isEmpty }
    }

    /// Evicts the SDK's in-memory token cache so the next refresh re-fetches.
    func invalidateTokens() async {
        await client.invalidate("notion")
        await client.invalidate("anthropic")
    }

    // MARK: - Pure helpers (unit-tested)

    /// Where `vendo login` stores its config.
    static var cliConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".vendo/config.json")
    }

    static func parseCLIConfig(_ data: Data) -> VendoCLIConfig? {
        guard let config = try? JSONDecoder().decode(VendoCLIConfig.self, from: data),
              !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return config
    }

    /// Connection.status is an untyped string: "connected" is success;
    /// anything mentioning error/revoked/needs is a terminal failure;
    /// everything else means keep polling.
    static func interpretStatus(_ status: String, errorMessage: String? = nil) -> VendoConnectionStatus {
        let s = status.lowercased()
        if s == "connected" { return .connected }
        if s.contains("error") || s.contains("revoked") || s.contains("needs") {
            return .failed(errorMessage ?? "Connection status: \(status)")
        }
        return .pending
    }

    static func pollAttempts(timeout: TimeInterval, interval: TimeInterval) -> Int {
        guard timeout > 0, interval > 0 else { return 0 }
        return max(1, Int(timeout / interval))
    }

    /// Removes everything Vendo-related from the Keychain.
    static func clearStoredCredentials() {
        Keychain.set(nil, for: Keychain.Key.vendoAPIKey)
        Keychain.set(nil, for: Keychain.Key.vendoNotionToken)
        Keychain.set(nil, for: Keychain.Key.vendoAnthropicKey)
        Keychain.set(nil, for: Keychain.Key.vendoWorkspaceName)
    }
}
