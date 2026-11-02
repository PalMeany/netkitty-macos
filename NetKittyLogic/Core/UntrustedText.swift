import Foundation

/// Text that came from a server. It is shown as plain text only, and these strip what could
/// make it pretend to be something else: control characters, escape sequences and
/// bidirectional overrides that reorder what the user reads.
enum UntrustedText {
    private static let bidiControls = CharacterSet(
        charactersIn: "\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"
            + "\u{2028}\u{2029}"
    )
    /// Persian words and emoji sequences need the zero-width joiners, and they can't reorder
    /// a name. `CharacterSet.controlCharacters` has every format character, so these go back
    /// out, which is what the core's `unsafeName` does too.
    private static let joiners = CharacterSet(charactersIn: "\u{200C}\u{200D}")

    /// True for a character that changes how text reads without showing up itself.
    static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        if joiners.contains(scalar) { return false }
        return CharacterSet.controlCharacters.contains(scalar) || bidiControls.contains(scalar)
    }

    /// For a name the user has to judge, such as a remote file name. Stripping would make a
    /// spoofed name look clean, so every hidden character shows as `⟦U+202E⟧`.
    static func visible(_ text: String, limit: Int = 512) -> String {
        var result = ""
        for scalar in text.unicodeScalars.prefix(limit) {
            if isHidden(scalar) {
                result += "⟦U+" + String(format: "%04X", scalar.value) + "⟧"
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    static func cleaned(_ text: String, limit: Int = 4000) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(limit) {
            if scalar == "\n" || scalar == "\t" || !isHidden(scalar) {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    static func singleLine(_ text: String, limit: Int) -> String {
        let cleaned = cleaned(text, limit: limit)
        return cleaned.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }
}
