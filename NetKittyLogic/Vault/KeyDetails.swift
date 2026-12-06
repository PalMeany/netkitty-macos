import Foundation

/// The kinds of key NetKitty can make, as the New Key panel offers them: a family, then a
/// size or curve where the family has more than one.
enum KeyFamily: String, CaseIterable, Identifiable {
    case ed25519, rsa, ecdsa

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ed25519: "Ed25519"
        case .rsa: "RSA"
        case .ecdsa: "ECDSA"
        }
    }

    /// The types in this family, the default first.
    var types: [SshKeyType] {
        switch self {
        case .ed25519: [.ed25519]
        case .rsa: [.rsa4096, .rsa3072, .rsa2048]
        case .ecdsa: [.ecdsaP256, .ecdsaP384, .ecdsaP521]
        }
    }

    var note: String {
        switch self {
        case .ed25519: "Small and fast. Every current SSH server accepts it."
        case .rsa: "For older servers that only take RSA. Larger keys take a few seconds to make."
        case .ecdsa: "NIST curves, for servers that require them."
        }
    }
}

extension SshKeyType {
    static let `default`: SshKeyType = .ed25519

    var family: KeyFamily {
        switch self {
        case .ed25519: .ed25519
        case .rsa2048, .rsa3072, .rsa4096: .rsa
        case .ecdsaP256, .ecdsaP384, .ecdsaP521: .ecdsa
        }
    }

    /// The size or curve alone, for a choice within the family: "4096", "P-384".
    var sizeTitle: String {
        switch self {
        case .ed25519: "256"
        case .rsa2048: "2048"
        case .rsa3072: "3072"
        case .rsa4096: "4096"
        case .ecdsaP256: "P-256"
        case .ecdsaP384: "P-384"
        case .ecdsaP521: "P-521"
        }
    }

    /// "Ed25519", "RSA 4096", "ECDSA P-256".
    var title: String {
        family == .ed25519 ? family.title : "\(family.title) \(sizeTitle)"
    }
}

/// A key's type in words, from its algorithm and public key.
enum KeyDescription {
    /// "ED25519", "RSA 4096", "ECDSA P-256", as the cards say it after "Type".
    /// The core names a saved key's algorithm `ed25519`, `rsa` or `ecdsa`; the public key
    /// line's own name says the curve.
    static func typeName(algorithm: String, publicOpenssh: String) -> String {
        var algorithm = algorithm.trimmingCharacters(in: .whitespaces)
        if let wire = publicOpenssh.split(whereSeparator: \.isWhitespace).first, !wire.isEmpty {
            algorithm = String(wire)
        }
        switch algorithm {
        case "": return ""
        case "ssh-ed25519", "ed25519": return "ED25519"
        case "ecdsa": return "ECDSA"
        case "ssh-rsa", "rsa", "rsa-sha2-256", "rsa-sha2-512":
            return rsaBits(publicOpenssh).map { "RSA \($0)" } ?? "RSA"
        case "ecdsa-sha2-nistp256": return "ECDSA P-256"
        case "ecdsa-sha2-nistp384": return "ECDSA P-384"
        case "ecdsa-sha2-nistp521": return "ECDSA P-521"
        case "sk-ssh-ed25519@openssh.com": return "ED25519-SK"
        case "sk-ecdsa-sha2-nistp256@openssh.com": return "ECDSA-SK"
        default:
            return algorithm.replacingOccurrences(of: "ssh-", with: "").uppercased()
        }
    }

    /// The modulus size of an `ssh-rsa` public key line, read from its blob.
    static func rsaBits(_ publicOpenssh: String) -> Int? {
        let fields = publicOpenssh.split(whereSeparator: \.isWhitespace)
        guard fields.count >= 2, let blob = Data(base64Encoded: String(fields[1])) else { return nil }
        var reader = SshWireReader(Array(blob))
        guard let name = reader.string(), String(decoding: name, as: UTF8.self) == "ssh-rsa",
            reader.string() != nil, let modulus = reader.string()
        else { return nil }
        guard let first = modulus.firstIndex(where: { $0 != 0 }) else { return nil }
        let significant = modulus.count - first
        return significant * 8 - modulus[first].leadingZeroBitCount
    }
}

/// Reads the length-prefixed strings of the SSH wire format.
struct SshWireReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func string() -> [UInt8]? {
        guard offset + 4 <= bytes.count else { return nil }
        let length = bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
        offset += 4
        guard length >= 0, offset + length <= bytes.count else { return nil }
        defer { offset += length }
        return Array(bytes[offset..<offset + length])
    }
}

/// What a pasted or chosen private key looks like, before the core reads it. Only OpenSSH
/// keys are stored as they are; the others are converted, and lose their passphrase.
enum PrivateKeyFormat: Equatable {
    case openssh
    case pkcs1
    case pkcs8
    case sec1
    case putty
    case unknown

    static func detect(_ text: String) -> PrivateKeyFormat {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("PuTTY-User-Key-File-") { return .putty }
        guard let header = text.split(whereSeparator: \.isNewline).first.map(String.init) else {
            return .unknown
        }
        switch header.trimmingCharacters(in: .whitespaces) {
        case "-----BEGIN OPENSSH PRIVATE KEY-----": return .openssh
        case "-----BEGIN RSA PRIVATE KEY-----": return .pkcs1
        case "-----BEGIN PRIVATE KEY-----", "-----BEGIN ENCRYPTED PRIVATE KEY-----": return .pkcs8
        case "-----BEGIN EC PRIVATE KEY-----": return .sec1
        default: return .unknown
        }
    }

    var title: String {
        switch self {
        case .openssh: "OpenSSH"
        case .pkcs1: "PEM (PKCS#1)"
        case .pkcs8: "PEM (PKCS#8)"
        case .sec1: "PEM (EC)"
        case .putty: "PuTTY"
        case .unknown: "Unknown"
        }
    }

    /// Said under a key that the vault keeps in another form than it came in.
    var conversionNote: String? {
        switch self {
        case .openssh, .unknown: nil
        default:
            "This \(title) key is stored converted to OpenSSH format, without its passphrase. "
                + "Your vault encrypts it."
        }
    }

    static let readableFormats = "NetKitty reads OpenSSH, PEM (PKCS#1, PKCS#8, EC) and PuTTY keys."
}

/// An OpenSSH certificate's facts, in the words the key's panel shows them.
struct CertificateSummary: Equatable {
    enum State: Equatable {
        case valid
        case expired
        case notYetValid
    }

    let facts: SshCertificateFacts
    let state: State

    init(_ facts: SshCertificateFacts, now: Date = Date()) {
        self.facts = facts
        let seconds = UInt64(max(0, now.timeIntervalSince1970))
        if seconds >= facts.validBeforeSecs {
            state = .expired
        } else if seconds < facts.validAfterSecs {
            state = .notYetValid
        } else {
            state = .valid
        }
    }

    var neverExpires: Bool { facts.validBeforeSecs == UInt64.max }

    /// "deploy, root", or "Any user" for a certificate with no principals.
    var principals: String {
        facts.principals.isEmpty ? "Any user" : facts.principals.joined(separator: ", ")
    }

    /// "Until 1 Feb 2027", "From … until …", "Never expires".
    func validity(format: (Date) -> String = CertificateSummary.dateText) -> String {
        let after = Date(timeIntervalSince1970: TimeInterval(facts.validAfterSecs))
        let before = Date(timeIntervalSince1970: TimeInterval(facts.validBeforeSecs))
        switch (facts.validAfterSecs == 0, neverExpires) {
        case (true, true): return "Always"
        case (true, false): return "Until \(format(before))"
        case (false, true): return "From \(format(after)), never expires"
        case (false, false): return "From \(format(after)) until \(format(before))"
        }
    }

    /// Something to fix, or nothing.
    func warning(format: (Date) -> String = CertificateSummary.dateText) -> String? {
        if !facts.isUserCertificate {
            return "This is a host certificate. Only user certificates sign in."
        }
        switch state {
        case .valid: return nil
        case .expired:
            let before = Date(timeIntervalSince1970: TimeInterval(facts.validBeforeSecs))
            return "Expired on \(format(before)). Servers refuse it, so NetKitty signs in with the "
                + "key alone. Attach a new certificate."
        case .notYetValid:
            let after = Date(timeIntervalSince1970: TimeInterval(facts.validAfterSecs))
            return "Not valid until \(format(after))."
        }
    }

    /// "ssh-ed25519-cert-v01@openssh.com" → "ED25519 certificate".
    var typeName: String {
        let base = facts.algorithm.replacingOccurrences(of: "-cert-v01@openssh.com", with: "")
        let name = KeyDescription.typeName(algorithm: base, publicOpenssh: "")
        return facts.isUserCertificate ? "\(name) user certificate" : "\(name) host certificate"
    }

    static func dateText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
