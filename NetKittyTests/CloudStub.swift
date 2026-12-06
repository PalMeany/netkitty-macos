import Foundation
import XCTest

@testable import NetKittyLogic

/// Answers cloud requests from recorded fixtures. It is the only protocol in the session
/// it serves, so a request with no fixture fails here and never reaches a network.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Route {
        let method: String
        let host: String
        let path: String
        /// Text the body or query must hold, to tell apart calls to the same URL.
        let matching: String?
        let status: Int
        let body: String
    }

    struct Recorded {
        let method: String
        let url: URL
        let headers: [String: String]
        let body: String
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [Route] = []
    nonisolated(unsafe) private static var recorded: [Recorded] = []

    static func reset(_ routes: [Route]) {
        lock.withLock {
            self.routes = routes
            recorded = []
        }
    }

    static var requests: [Recorded] { lock.withLock { recorded } }

    /// An HTTP client whose only way out is this protocol.
    static func client() -> URLSessionHTTPClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSessionHTTPClient(session: URLSession(configuration: configuration))
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.body(of: request)
        let url = request.url!
        let method = request.httpMethod ?? "GET"
        let route: Route? = Self.lock.withLock {
            Self.recorded.append(
                Recorded(method: method, url: url, headers: request.allHTTPHeaderFields ?? [:], body: body))
            let haystack = body + "?" + (url.query ?? "")
            return Self.routes.first { route in
                route.method == method && route.host == url.host && route.path == url.path
                    && (route.matching.map { haystack.contains($0) } ?? true)
            }
        }
        guard let route else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: route.status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(route.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func body(of request: URLRequest) -> String {
        if let data = request.httpBody { return String(decoding: data, as: UTF8.self) }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
