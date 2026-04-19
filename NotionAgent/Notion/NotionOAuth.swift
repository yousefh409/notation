import AppKit
import Network
import Foundation

/// Runs the Notion OAuth authorization-code flow using a tiny local HTTP server
/// as the redirect URI (Notion rejects custom URL schemes).
final class NotionOAuth {
    static let shared = NotionOAuth()
    private init() {}

    struct Result {
        let accessToken: String
        let workspaceName: String
        let botId: String
    }

    enum OAuthError: LocalizedError {
        case missingCredentials
        case userCancelled
        case serverError(String)
        case tokenExchangeFailed(String)

        var errorDescription: String? {
            switch self {
            case .missingCredentials: return "Set Notion client ID and secret in Settings first."
            case .userCancelled: return "Notion authorization cancelled."
            case .serverError(let m): return "Local callback server error: \(m)"
            case .tokenExchangeFailed(let m): return "Notion token exchange failed: \(m)"
            }
        }
    }

    func run(port: Int) async throws -> Result {
        guard let clientId = Keychain.get(Keychain.Key.notionClientId)?.nonEmpty,
              let clientSecret = Keychain.get(Keychain.Key.notionClientSecret)?.nonEmpty else {
            throw OAuthError.missingCredentials
        }

        let redirectUri = "http://localhost:\(port)/callback"
        let state = UUID().uuidString

        var comps = URLComponents(string: "https://api.notion.com/v1/oauth/authorize")!
        comps.queryItems = [
            .init(name: "owner", value: "user"),
            .init(name: "client_id", value: clientId),
            .init(name: "redirect_uri", value: redirectUri),
            .init(name: "response_type", value: "code"),
            .init(name: "state", value: state),
        ]

        let code = try await withCallbackServer(port: port, expectedState: state) {
            NSWorkspace.shared.open(comps.url!)
        }

        return try await exchange(
            code: code,
            redirectUri: redirectUri,
            clientId: clientId,
            clientSecret: clientSecret
        )
    }

    // MARK: - Local HTTP server

    private func withCallbackServer(
        port: Int,
        expectedState: String,
        onReady: @escaping () -> Void
    ) async throws -> String {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            let listener: NWListener
            do {
                listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: UInt16(port))!)
            } catch {
                cont.resume(throwing: OAuthError.serverError(error.localizedDescription))
                return
            }

            let box = Box()
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    defer { connection.cancel() }
                    guard let data else { return }
                    let requestLine = String(data: data, encoding: .utf8) ?? ""
                    let (code, state) = Self.parseCallback(requestLine)

                    let body: String
                    let ok = code != nil && state == expectedState
                    if ok {
                        body = "<html><body style='font-family:-apple-system;text-align:center;padding-top:4em'><h2>✅ Connected to Notion</h2><p>You can close this tab and return to Notion Agent.</p></body></html>"
                    } else {
                        body = "<html><body style='font-family:-apple-system;text-align:center;padding-top:4em'><h2>Authorization failed</h2><p>State mismatch or missing code.</p></body></html>"
                    }

                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                    connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                        listener.cancel()
                        if box.resolved { return }
                        box.resolved = true
                        if let code, ok {
                            cont.resume(returning: code)
                        } else {
                            cont.resume(throwing: OAuthError.userCancelled)
                        }
                    })
                }
            }

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    onReady()
                case .failed(let err):
                    if box.resolved { return }
                    box.resolved = true
                    cont.resume(throwing: OAuthError.serverError(err.localizedDescription))
                default: break
                }
            }
            listener.start(queue: .main)

            // Safety timeout (2 min).
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) {
                if box.resolved { return }
                box.resolved = true
                listener.cancel()
                cont.resume(throwing: OAuthError.userCancelled)
            }
        }
    }

    private static func parseCallback(_ raw: String) -> (String?, String?) {
        // First line looks like: GET /callback?code=...&state=... HTTP/1.1
        let firstLine = raw.split(separator: "\r\n").first.map(String.init) ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return (nil, nil) }
        let path = String(parts[1])
        guard let comps = URLComponents(string: "http://x" + path) else { return (nil, nil) }
        let code = comps.queryItems?.first(where: { $0.name == "code" })?.value
        let state = comps.queryItems?.first(where: { $0.name == "state" })?.value
        return (code, state)
    }

    // MARK: - Token exchange

    private func exchange(
        code: String,
        redirectUri: String,
        clientId: String,
        clientSecret: String
    ) async throws -> Result {
        var req = URLRequest(url: URL(string: "https://api.notion.com/v1/oauth/token")!)
        req.httpMethod = "POST"
        let basic = "\(clientId):\(clientSecret)".data(using: .utf8)!.base64EncodedString()
        req.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2022-06-28", forHTTPHeaderField: "Notion-Version")
        let body: [String: Any] = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectUri,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? "unknown"
            throw OAuthError.tokenExchangeFailed(msg)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = json["access_token"] as? String else {
            throw OAuthError.tokenExchangeFailed("missing access_token")
        }
        let ws = (json["workspace_name"] as? String)
            ?? (json["workspace"] as? [String: Any])?["name"] as? String
            ?? "Notion"
        let bot = json["bot_id"] as? String ?? ""
        return Result(accessToken: token, workspaceName: ws, botId: bot)
    }

    private final class Box { var resolved = false }
}

private extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
