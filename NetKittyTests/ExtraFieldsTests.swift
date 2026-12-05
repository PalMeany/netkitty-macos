import XCTest

@testable import NetKittyLogic

@MainActor
final class ExtraFieldsTests: XCTestCase {
    func testKeepsOtherKeysAndDropsBlankValues() {
        var json = ExtraFields.setting("a", to: " x ", in: #"{"other":1}"#)
        XCTAssertEqual(ExtraFields.string("a", in: json), "x")
        XCTAssertTrue(json.contains("other"))
        json = ExtraFields.setting("a", to: "  ", in: json)
        XCTAssertNil(ExtraFields.string("a", in: json))
        XCTAssertEqual(json, #"{"other":1}"#)
        XCTAssertEqual(ExtraFields.setting("a", to: nil, in: ""), "")
    }

    func testBrokenJsonIsReadAsEmpty() {
        XCTAssertNil(ExtraFields.string("a", in: "not json"))
        XCTAssertEqual(ExtraFields.string("a", in: ExtraFields.setting("a", to: "y", in: "not json")), "y")
    }

    func testHostThemeOverridesTheDefaultOnlyWhenItExists() {
        var host = HostRecord.draft()
        XCTAssertNil(host.terminalThemeId)
        let other = TerminalTheme.catalog.first { $0.id != "netkitty-dark" }!
        host.terminalThemeId = other.id
        XCTAssertEqual(host.terminalThemeId, other.id)
        let settings = TerminalSettings(defaults: MemoryPreferences())
        settings.themeId = "netkitty-dark"
        XCTAssertEqual(settings.theme(darkAppearance: true, hostThemeId: host.terminalThemeId).id, other.id)
        XCTAssertEqual(settings.theme(darkAppearance: true, hostThemeId: "gone").id, "netkitty-dark")
        XCTAssertEqual(settings.theme(darkAppearance: true, hostThemeId: nil).id, "netkitty-dark")
    }
}
