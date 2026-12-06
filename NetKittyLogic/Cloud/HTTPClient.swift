import Foundation

/// Where cloud requests go. The app sends them through an ephemeral `URLSession`; tests use
/// a session whose only protocol answers from recorded fixtures, so nothing reaches a cloud.
protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionHTTPClient: HTTPClient {
    let session: URLSession

    /// No cookies, no cache on disk, no stored credentials: each request carries its own.
    static func ephemeral() -> URLSessionHTTPClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        return URLSessionHTTPClient(session: URLSession(configuration: configuration))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw CloudError.network(host: request.url?.host ?? "the server", reason: error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw CloudError.network(host: request.url?.host ?? "the server", reason: "no HTTP answer")
        }
        return (data, http)
    }
}

/// What went wrong, in words for the sheet. Never carries a credential: the messages come
/// from the provider's error body or from the network, not from the request.
enum CloudError: LocalizedError, Equatable {
    case network(host: String, reason: String)
    case provider(String)
    case badAnswer(String)
    case missingCredentials
    case invalidField(String)

    var errorDescription: String? {
        switch self {
        case .network(let host, let reason): "Could not reach \(host): \(reason)"
        case .provider(let message): message
        case .badAnswer(let provider): "\(provider) sent an answer NetKitty could not read."
        case .missingCredentials: "This account's credentials are not in the Keychain. Remove it and add it again."
        case .invalidField(let message): message
        }
    }
}

/// Builds form bodies and queries the way the clouds expect: RFC 3986 unreserved
/// characters as they are, everything else percent-encoded.
enum FormEncoding {
    static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")

    static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    static func body(_ pairs: [(String, String)]) -> String {
        pairs.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
}
