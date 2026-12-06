import Foundation
import XCTest

@testable import NetKittyLogic

/// The real font files live in the app bundle; these tests read nothing from the checkout,
/// which sits in a protected folder, so they work on stand-in files.
final class BundledFontsTests: XCTestCase {
    func testFourFacesOfSourceCodePro() {
        let font = BundledFonts.all.first { $0.family == "Source Code Pro" }
        XCTAssertEqual(font?.files.count, 4)
        XCTAssertEqual(font?.regular, "SourceCodePro-Regular")
        XCTAssertTrue(BundledFonts.isBundled("Source Code Pro"))
        XCTAssertFalse(BundledFonts.isBundled("Menlo"))
    }

    func testFindsOnlyTheFacesThatArePresent() throws {
        let folder = testFolder("netkitty-fonts-")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["SourceCodePro-Regular.otf", "SourceCodePro-Bold.ttf", "Other.otf"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let names = BundledFonts.fileURLs(in: folder).map(\.lastPathComponent)
        XCTAssertEqual(names, ["SourceCodePro-Regular.otf", "SourceCodePro-Bold.ttf"])
    }

    func testRegisteringFromAnEmptyFolderAddsNothingAndDoesNotFail() throws {
        let folder = testFolder("netkitty-fonts-")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let families = BundledFonts.register(from: folder)
        // Only a copy installed on this Mac could make it available.
        XCTAssertEqual(families.isEmpty, !BundledFonts.isAvailable(BundledFonts.all[0]))
    }
}
