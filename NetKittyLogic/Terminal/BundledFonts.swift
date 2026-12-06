import CoreText
import Foundation

/// Terminal fonts that ship inside the app, under the SIL Open Font License 1.1. Their
/// license sits beside them in the bundle. They are registered for this process only, at
/// launch, so nothing is installed on the Mac.
enum BundledFonts {
    struct Font: Equatable, Sendable {
        /// The family name the font menus show.
        let family: String
        /// The PostScript name of its regular face, to check it registered.
        let regular: String
        /// The face files, without the extension.
        let files: [String]
        /// The license file next to them.
        let license: String
    }

    static let all: [Font] = [
        Font(
            family: "Source Code Pro", regular: "SourceCodePro-Regular",
            files: ["SourceCodePro-Regular", "SourceCodePro-It", "SourceCodePro-Bold", "SourceCodePro-BoldIt"],
            license: "SourceCodePro-LICENSE.md")
    ]

    static var families: [String] { all.map(\.family) }

    static func isBundled(_ family: String) -> Bool { families.contains(family) }

    /// The face files found in `directory`, or in the bundle's resources.
    static func fileURLs(in directory: URL) -> [URL] {
        all.flatMap(\.files).compactMap { name in
            ["otf", "ttf"].lazy
                .map { directory.appendingPathComponent(name).appendingPathExtension($0) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    /// Registers every face found in `directory` for this process. Returns the families now
    /// usable. A face that is already registered counts, so calling this twice is harmless.
    @discardableResult
    static func register(from directory: URL) -> [String] {
        for url in fileURLs(in: directory) {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                // Already registered by an earlier call: not a failure.
                error?.release()
            }
        }
        return all.filter { isAvailable($0) }.map(\.family)
    }

    /// Whether the font's regular face can be made by name.
    static func isAvailable(_ font: Font) -> Bool {
        let made = CTFontCreateWithName(font.regular as CFString, 12, nil)
        return CTFontCopyPostScriptName(made) as String == font.regular
    }
}
