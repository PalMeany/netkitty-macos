import Foundation

/// Text that came from a server. It is shown as plain text only, and these strip what could
/// make it pretend to be something else: control characters, escape sequences and
/// bidirectional overrides that reorder what the user reads.
enum UntrustedText {
    private static let bidiControls = CharacterSet(
        charactersIn: "\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}"
    )

    static func cleaned(_ text: String, limit: Int = 4000) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(limit) {
            if scalar == "\n" || scalar == "\t" {
                scalars.append(scalar)
            } else if !CharacterSet.controlCharacters.contains(scalar),
                !bidiControls.contains(scalar)
            {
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
