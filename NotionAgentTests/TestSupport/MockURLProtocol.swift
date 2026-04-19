import Foundation
import XCTest

/// A URLProtocol you plug into URLSession for unit tests. Instead of hitting
/// the network, it invokes a handler that inspects the URLRequest and returns
/// canned (HTTPURLResponse, Data) — or throws.
///
/// Usage:
///   MockURLProtocol.handler = { req in (200, data) }
///   let cfg = URLSessionConfiguration.ephemeral
///   cfg.protocolClasses = [MockURLProtocol.self]
///   let session = URLSession(configuration: cfg)
///
/// Each test should assign `handler` in setUp and verify `requests` in the test
/// body — requests is the in-order log of URLRequests the client made.
final class MockURLProtocol: URLProtocol {

    /// Pure-function stub. Called on the background URLProtocol queue. Return
    /// (statusCode, body) or throw to simulate transport error.
    static var handler: ((URLRequest) throws -> (status: Int, body: Data))?

    /// Every request the SUT made, appended in order, for post-hoc assertions.
    static private(set) var requests: [URLRequest] = []
    private static let lock = NSLock()

    static func reset() {
        lock.lock(); defer { lock.unlock() }
        handler = nil
        requests.removeAll()
    }

    static func record(_ req: URLRequest) {
        lock.lock(); defer { lock.unlock() }
        requests.append(req)
    }

    /// Build a URLSession that routes through MockURLProtocol.
    static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    // MARK: URLProtocol

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // Rebuild the full request (incl. body), since URLProtocol strips httpBody
        // on multipass init. Capture both the original task request (which retains
        // body) and the canonical one we were handed.
        let original = (task?.originalRequest) ?? request
        Self.record(original)

        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "MockURLProtocol", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "no handler installed"]))
            return
        }
        do {
            let (status, body) = try handler(original)
            let http = HTTPURLResponse(
                url: original.url!,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() { }
}

enum JSONFixture {
    static func data(_ obj: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: obj, options: [])
    }

    /// Parse a Data payload back into a `[String: Any]` for assertions.
    static func object(from data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// URLSession sometimes reads the httpBody through a BoundStreams pipe; the
    /// recorded URLRequest then has nil httpBody. This helper handles both.
    static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var data = Data()
        let bufSize = 4096
        let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: bufSize)
        defer { buf.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buf, maxLength: bufSize)
            if read <= 0 { break }
            data.append(buf, count: read)
        }
        return data
    }

    static func bodyJSON(of request: URLRequest) -> [String: Any]? {
        object(from: body(of: request))
    }
}
