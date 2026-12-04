import Foundation

/// The system a host runs, for the colored badge on its card. Guessed from its name and
/// tags until the core reports what the server says after connecting.
enum HostOS: String, CaseIterable, Sendable {
    case ubuntu, debian, arch, centos, fedora, alpine, redhat, freebsd, macos, windows, generic

    /// The badge color, from the design tokens.
    var color: DesignTokens.ColorPair {
        switch self {
        case .ubuntu: DesignTokens.Color.osUbuntu
        case .debian: DesignTokens.Color.osDebian
        case .arch: DesignTokens.Color.osArch
        case .centos: DesignTokens.Color.osCentos
        case .fedora: DesignTokens.Color.osFedora
        case .alpine: DesignTokens.Color.osAlpine
        case .redhat: DesignTokens.Color.osRedhat
        case .freebsd: DesignTokens.Color.osFreebsd
        case .macos: DesignTokens.Color.osMacos
        case .windows: DesignTokens.Color.osWindows
        case .generic: DesignTokens.Color.osGeneric
        }
    }

    /// One or two letters drawn on the badge. Distribution logos are trademarks, so the
    /// badge carries a letter instead.
    var glyph: String {
        switch self {
        case .ubuntu: "U"
        case .debian: "D"
        case .arch: "A"
        case .centos: "C"
        case .fedora: "F"
        case .alpine: "Al"
        case .redhat: "RH"
        case .freebsd: "BSD"
        case .macos: ""
        case .windows: "W"
        case .generic: ""
        }
    }

    private static let words: [(String, HostOS)] = [
        ("ubuntu", .ubuntu), ("debian", .debian), ("arch", .arch), ("centos", .centos),
        ("rocky", .centos), ("alma", .centos), ("fedora", .fedora), ("alpine", .alpine),
        ("rhel", .redhat), ("redhat", .redhat), ("freebsd", .freebsd), ("macos", .macos),
        ("mac", .macos), ("windows", .windows), ("win", .windows),
    ]

    static func guess(label: String, tags: [String] = []) -> HostOS {
        let tokens = ([label] + tags)
            .joined(separator: " ")
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
        for token in tokens {
            if let match = words.first(where: { token == $0.0 || token.hasPrefix($0.0) && $0.0.count > 4 }) {
                return match.1
            }
        }
        return .generic
    }
}
