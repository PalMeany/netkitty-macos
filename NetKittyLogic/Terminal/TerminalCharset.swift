import CoreFoundation
import Foundation

/// The character sets a host's terminal can use. The core only stores the name; the
/// terminal decodes what the server sends and encodes what is typed. SwiftTerm reads UTF-8,
/// so a host on another charset has its output turned into UTF-8 before it is drawn, and
/// typed UTF-8 turned back into the host's charset before it is sent.
///
/// Only charsets with one byte per character are offered: they decode a byte at a time, so
/// output split anywhere decodes the same, and every one of them leaves ASCII alone, so
/// escape sequences pass through untouched.
enum TerminalCharset {
    struct Option: Equatable, Sendable {
        /// What is stored in `HostRecord.charset`.
        let id: String
        let title: String
        /// The IANA name Foundation knows it by.
        let iana: String
    }

    static let utf8 = "UTF-8"

    static let options: [Option] = [
        Option(id: "UTF-8", title: "UTF-8", iana: "UTF-8"),
        Option(id: "ISO-8859-1", title: "Western (ISO-8859-1)", iana: "ISO-8859-1"),
        Option(id: "ISO-8859-15", title: "Western (ISO-8859-15)", iana: "ISO-8859-15"),
        Option(id: "Windows-1252", title: "Western (Windows-1252)", iana: "windows-1252"),
        Option(id: "ISO-8859-2", title: "Central European (ISO-8859-2)", iana: "ISO-8859-2"),
        Option(id: "Windows-1250", title: "Central European (Windows-1250)", iana: "windows-1250"),
        Option(id: "KOI8-R", title: "Cyrillic (KOI8-R)", iana: "KOI8-R"),
        Option(id: "KOI8-U", title: "Ukrainian (KOI8-U)", iana: "KOI8-U"),
        Option(id: "Windows-1251", title: "Cyrillic (Windows-1251)", iana: "windows-1251"),
        Option(id: "ISO-8859-5", title: "Cyrillic (ISO-8859-5)", iana: "ISO-8859-5"),
        Option(id: "CP866", title: "Cyrillic DOS (CP866)", iana: "IBM866"),
        Option(id: "ISO-8859-7", title: "Greek (ISO-8859-7)", iana: "ISO-8859-7"),
        Option(id: "ISO-8859-9", title: "Turkish (ISO-8859-9)", iana: "ISO-8859-9"),
        Option(id: "Mac-Roman", title: "Mac Roman", iana: "macintosh"),
    ]

    /// The option a stored name means, matched loosely: `koi8r`, `cp1251` and `latin1` are
    /// what people and other apps write. Nil for a name not offered here.
    static func option(named stored: String?) -> Option? {
        guard let stored else { return options[0] }
        let key = normalized(stored)
        if let alias = aliases[key] { return options.first { $0.id == alias } }
        return options.first { normalized($0.id) == key || normalized($0.iana) == key }
    }

    /// What to store for a choice: nothing for UTF-8, the default.
    static func stored(_ id: String) -> String? { id == utf8 ? nil : id }

    /// The title for a stored value, including one this version does not know.
    static func title(for stored: String?) -> String {
        if let option = option(named: stored) { return option.title }
        return "\(stored ?? utf8) (not known here, UTF-8 is used)"
    }

    private static let aliases: [String: String] = [
        "utf8": "UTF-8", "latin1": "ISO-8859-1", "latin9": "ISO-8859-15", "cp1251": "Windows-1251",
        "win1251": "Windows-1251", "cp1252": "Windows-1252", "cp1250": "Windows-1250",
        "ibm866": "CP866", "866": "CP866", "macroman": "Mac-Roman", "macintosh": "Mac-Roman",
    ]

    private static func normalized(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func encoding(_ option: Option) -> String.Encoding? {
        let cf = CFStringConvertIANACharSetNameToEncoding(option.iana as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }
}

/// Turns a host's output into UTF-8 for the terminal, and typed UTF-8 into the host's
/// charset. Nil from `init` means there is nothing to do: UTF-8, or a name not known here.
struct TerminalTextCodec: Sendable {
    let charsetId: String
    /// Each byte's character, as UTF-8.
    private let decodeTable: [[UInt8]]
    private let encodeTable: [UInt32: UInt8]
    /// The start of a UTF-8 character that the last `encode` call ended in the middle of.
    private var pending: [UInt8] = []

    /// Sent for a typed character the charset has no byte for.
    static let replacement: UInt8 = 0x3F

    init?(charset stored: String?) {
        guard let option = TerminalCharset.option(named: stored), option.id != TerminalCharset.utf8,
            let encoding = TerminalCharset.encoding(option)
        else { return nil }
        var decode: [[UInt8]] = []
        var encode: [UInt32: UInt8] = [:]
        for byte in 0...255 {
            let value = UInt8(byte)
            guard let text = String(data: Data([value]), encoding: encoding),
                text.unicodeScalars.count == 1, let scalar = text.unicodeScalars.first
            else {
                // A byte with no character in this charset.
                decode.append(Array("\u{FFFD}".utf8))
                continue
            }
            // Every charset offered leaves ASCII as it is; one that did not would break
            // escape sequences, so it is refused rather than half used.
            if value < 0x80, scalar.value != UInt32(value) { return nil }
            decode.append(Array(text.utf8))
            if encode[scalar.value] == nil { encode[scalar.value] = value }
        }
        charsetId = option.id
        decodeTable = decode
        encodeTable = encode
    }

    /// The host's bytes as UTF-8. Each byte is a character, so a chunk may end anywhere.
    func decode(_ bytes: [UInt8]) -> [UInt8] {
        if bytes.allSatisfy({ $0 < 0x80 }) { return bytes }
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            if byte < 0x80 {
                output.append(byte)
            } else {
                output.append(contentsOf: decodeTable[Int(byte)])
            }
        }
        return output
    }

    /// Typed UTF-8 in the host's charset. A character split across two calls is finished
    /// in the second; one the charset can't write is sent as `?`.
    mutating func encode(_ bytes: [UInt8]) -> [UInt8] {
        if pending.isEmpty, bytes.allSatisfy({ $0 < 0x80 }) { return bytes }
        let input = pending + bytes
        pending = []
        var output: [UInt8] = []
        output.reserveCapacity(input.count)
        var index = 0
        while index < input.count {
            let lead = input[index]
            if lead < 0x80 {
                output.append(lead)
                index += 1
                continue
            }
            let length: Int
            switch lead {
            case 0xC2...0xDF: length = 2
            case 0xE0...0xEF: length = 3
            case 0xF0...0xF4: length = 4
            default:
                // A stray continuation byte or an invalid lead.
                output.append(Self.replacement)
                index += 1
                continue
            }
            let available = input.count - index
            let continuation = input[(index + 1)..<min(input.count, index + length)]
            guard continuation.allSatisfy({ $0 & 0xC0 == 0x80 }) else {
                output.append(Self.replacement)
                index += 1
                continue
            }
            if available < length {
                pending = Array(input[index...])
                break
            }
            var scalar = UInt32(lead) & (0xFF >> (length + 1))
            for byte in continuation { scalar = scalar << 6 | UInt32(byte & 0x3F) }
            output.append(encodeTable[scalar] ?? Self.replacement)
            index += length
        }
        return output
    }
}
