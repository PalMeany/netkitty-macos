import CryptoKit
import Foundation

/// AWS Signature Version 4, for the EC2 Query API.
/// https://docs.aws.amazon.com/IAM/latest/UserGuide/reference_sigv-create-signed-request.html
enum SigV4 {
    struct Credentials: Sendable {
        let accessKeyId: String
        let secretAccessKey: String
        var sessionToken: String?
    }

    /// Every step, so each can be checked against AWS's published examples.
    struct Signed: Equatable {
        let canonicalRequest: String
        let stringToSign: String
        let signature: String
        let authorization: String
    }

    /// `20150830T123600Z`, the form of `X-Amz-Date`.
    static func amzDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    /// Signs a request whose headers already hold everything to sign, including `host`
    /// and `x-amz-date`.
    static func sign(
        method: String, url: URL, headers: [String: String], body: Data,
        credentials: Credentials, region: String, service: String, amzDate: String
    ) -> Signed {
        let canonicalHeaders = headers
            .map { (name: $0.key.lowercased(), value: normalize($0.value)) }
            .sorted { $0.name < $1.name }
        let signedHeaders = canonicalHeaders.map(\.name).joined(separator: ";")
        let canonicalRequest = [
            method.uppercased(),
            canonicalPath(url),
            canonicalQuery(url),
            canonicalHeaders.map { "\($0.name):\($0.value)\n" }.joined(),
            signedHeaders,
            hex(SHA256.hash(data: body)),
        ].joined(separator: "\n")

        let dateStamp = String(amzDate.prefix(8))
        let scope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256", amzDate, scope, hex(SHA256.hash(data: Data(canonicalRequest.utf8))),
        ].joined(separator: "\n")
        let key = signingKey(
            secret: credentials.secretAccessKey, dateStamp: dateStamp, region: region, service: service)
        let signature = hex(HMAC<SHA256>.authenticationCode(for: Data(stringToSign.utf8), using: key))
        let authorization =
            "AWS4-HMAC-SHA256 Credential=\(credentials.accessKeyId)/\(scope), "
            + "SignedHeaders=\(signedHeaders), Signature=\(signature)"
        return Signed(
            canonicalRequest: canonicalRequest, stringToSign: stringToSign, signature: signature,
            authorization: authorization)
    }

    static func signingKey(secret: String, dateStamp: String, region: String, service: String) -> SymmetricKey {
        var key = SymmetricKey(data: Data("AWS4\(secret)".utf8))
        for part in [dateStamp, region, service, "aws4_request"] {
            key = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(part.utf8), using: key)))
        }
        return key
    }

    /// A signed POST of an AWS Query API form, ready to send.
    static func queryRequest(
        endpoint: URL, form: [(String, String)], credentials: Credentials, region: String,
        service: String, date: Date
    ) -> URLRequest {
        let body = Data(FormEncoding.body(form).utf8)
        let stamp = amzDate(date)
        var headers = [
            "host": endpoint.host ?? "",
            "content-type": "application/x-www-form-urlencoded; charset=utf-8",
            "x-amz-date": stamp,
        ]
        if let token = credentials.sessionToken { headers["x-amz-security-token"] = token }
        let signed = sign(
            method: "POST", url: endpoint, headers: headers, body: body, credentials: credentials,
            region: region, service: service, amzDate: stamp)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        // As signed; URLSession adds Host itself, from the same URL.
        request.setValue(headers["content-type"], forHTTPHeaderField: "Content-Type")
        request.setValue(stamp, forHTTPHeaderField: "X-Amz-Date")
        if let token = credentials.sessionToken { request.setValue(token, forHTTPHeaderField: "X-Amz-Security-Token") }
        request.setValue(signed.authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: Canonical form

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespaces)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
    }

    private static func canonicalPath(_ url: URL) -> String {
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        guard !path.isEmpty else { return "/" }
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .map { FormEncoding.encode(String($0).removingPercentEncoding ?? String($0)) }
            .joined(separator: "/")
    }

    private static func canonicalQuery(_ url: URL) -> String {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery,
            !query.isEmpty
        else { return "" }
        var pairs: [(name: String, value: String)] = []
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let rawName = String(parts[0])
            let rawValue = parts.count > 1 ? String(parts[1]) : ""
            let name = FormEncoding.encode(rawName.removingPercentEncoding ?? rawName)
            let value = FormEncoding.encode(rawValue.removingPercentEncoding ?? rawValue)
            pairs.append((name, value))
        }
        pairs.sort { a, b in a.name == b.name ? a.value < b.value : a.name < b.name }
        return pairs.map { "\($0.name)=\($0.value)" }.joined(separator: "&")
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

extension SigV4.Credentials: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never the secret, wherever a value ends up printed.
    var description: String { "AWS credentials \(accessKeyId.prefix(4))…" }
    var debugDescription: String { description }
}
