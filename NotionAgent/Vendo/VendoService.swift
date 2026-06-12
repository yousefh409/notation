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

    /// IMPORTANT: the SDK detects Vendo mode ONLY via its env dict. A
    /// Finder-launched app has no shell env, so the stored key is injected
    /// as VENDO_API_KEY here — never rely on the process environment.
    init(apiKey: String, apiBase: String? = nil) throws {
        client = try Vendo(baseURL: apiBase, env: ["VENDO_API_KEY": apiKey])
    }

    // MARK: - SDK calls (thin)

    /// Lists connections; also serves as live validation of the API key.
    func listConnections() async throws -> [Connection] {
        try await client.connections.list()
    }

    func connectURL(slug: String) async throws -> URL {
        try await client.connectURL(slug: slug, returnTo: nil, state: UUID().uuidString)
    }

    func balance() async throws -> Balance {
        try await client.billing.balance()
    }

    /// Polls connections.list() until the slug reports connected, a failure
    /// status appears, or the timeout elapses.
    func waitForConnection(
        slug: String,
        timeout: TimeInterval = 180,
        interval: TimeInterval = 2
    ) async throws -> Connection {
        let attempts = Self.pollAttempts(timeout: timeout, interval: interval)
        for attempt in 0..<attempts {
            if let conn = try? await client.connections.get(slug: slug) {
                switch Self.interpretStatus(conn.status, errorMessage: conn.errorMessage) {
                case .connected: return conn
                case .failed(let message): throw VendoServiceError.connectionFailed(message)
                case .pending: break
                }
            }
            if attempt < attempts - 1 {
                try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
        throw VendoServiceError.timedOut
    }

    /// Fetches fresh integration tokens and writes them into the Keychain.
    /// Failures are tolerated per slug (e.g. Notion not yet connected) and
    /// returned for optional reporting.
    @discardableResult
    func refreshTokens() async -> [String: Error] {
        var failures: [String: Error] = [:]
        do { Keychain.set(try await client.token("notion"), for: Keychain.Key.vendoNotionToken) }
        catch { failures["notion"] = error }
        do { Keychain.set(try await client.token("anthropic"), for: Keychain.Key.vendoAnthropicKey) }
        catch { failures["anthropic"] = error }
        return failures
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
