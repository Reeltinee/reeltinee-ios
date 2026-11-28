import Foundation
import XCTest
#if os(tvOS)
@testable import ReeltineeTV
#else
@testable import Reeltinee
#endif

/// Answers a test client's requests in place of a Reeltinee server, and keeps
/// what was asked. One test at a time (XCTest runs a class's tests in turn).
final class StubServer: URLProtocol {
    struct Reply {
        var status = 200
        var body = "{}"
        var headers: [String: String] = [:]

        static func json(_ body: String, status: Int = 200) -> Reply { Reply(status: status, body: body) }
        static func error(_ status: Int, code: String, message: String) -> Reply {
            Reply(status: status, body: #"{"error":{"code":"\#(code)","message":"\#(message)"}}"#)
        }
    }

    /// A request as the server saw it.
    struct Seen {
        let method: String
        let url: URL
        let headers: [String: String]
        let body: Data?

        var path: String { url.path }
        var auth: String? { headers["Authorization"] }

        func query(_ name: String) -> String? {
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
        }

        /// The JSON body as a dictionary.
        var json: [String: Any] {
            guard let body, let any = try? JSONSerialization.jsonObject(with: body) else { return [:] }
            return any as? [String: Any] ?? [:]
        }
    }

    private static let lock = NSLock()
    private static var handler: (Seen) -> Reply = { _ in Reply(status: 404) }
    private static var seen: [Seen] = []

    /// Starts a test: `answer` replies to each request.
    static func reset(_ answer: @escaping (Seen) -> Reply) {
        lock.withLock {
            handler = answer
            seen = []
        }
    }

    static var requests: [Seen] { lock.withLock { seen } }

    /// A client of the stub, its refresh token kept in memory.
    static func client(refresh: String? = "R0") -> (ReeltineeClient, TokenStore) {
        let tokens = TokenStore.memory(refresh)
        return (ReeltineeClient(base: URL(string: "https://stub.test")!, tokens: tokens, protocolClasses: [StubServer.self]),
                tokens)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let seen = Seen(method: request.httpMethod ?? "GET", url: request.url!,
                        headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request))
        let reply = Self.lock.withLock { () -> Reply in
            Self.seen.append(seen)
            return Self.handler(seen)
        }
        var headers = reply.headers
        headers["Content-Type"] = headers["Content-Type"] ?? "application/json"
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands a protocol the body as a stream.
    private static func body(of request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }
}

/// The tokens a refresh answers with.
let refreshed = #"{"access_token":"A1","refresh_token":"R1","expires_in":900}"#

/// Answers a refresh, then `rest` for everything else.
func withRefresh(_ rest: @escaping (StubServer.Seen) -> StubServer.Reply) -> (StubServer.Seen) -> StubServer.Reply {
    { seen in seen.path == "/api/v1/auth/refresh" ? .json(refreshed) : rest(seen) }
}

/// Builds a date in UTC.
func utc(_ text: String) -> Date {
    guard let date = ReeltineeClient.parseDate(text) else { fatalError("bad test date \(text)") }
    return date
}
