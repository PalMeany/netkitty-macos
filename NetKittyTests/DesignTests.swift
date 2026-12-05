import XCTest

@testable import NetKittyLogic

final class DesignTests: XCTestCase {
    func testCatalogIsWellFormed() {
        let catalog = TerminalTheme.catalog
        XCTAssertGreaterThanOrEqual(catalog.count, 20)
        XCTAssertEqual(Set(catalog.map(\.id)).count, catalog.count, "theme IDs are unique")
        for theme in catalog {
            XCTAssertEqual(theme.ansi.count, 16, theme.id)
            XCTAssertGreaterThanOrEqual(
                RGB.contrast(theme.foreground, theme.background), 4.0, "\(theme.id) text is readable"
            )
        }
        XCTAssertTrue(catalog.contains { $0.isDark } && catalog.contains { !$0.isDark })
    }

    func testSystemAndLegacyIds() {
        XCTAssertEqual(TerminalTheme.system(dark: true).id, TerminalTheme.defaultDarkId)
        XCTAssertEqual(TerminalTheme.system(dark: false).id, TerminalTheme.defaultLightId)
        XCTAssertEqual(TerminalTheme.named("dark")?.id, TerminalTheme.defaultDarkId)
        XCTAssertEqual(TerminalTheme.named("light")?.id, TerminalTheme.defaultLightId)
        XCTAssertEqual(TerminalTheme.named("nord")?.name, "Nord")
        XCTAssertNil(TerminalTheme.named("no-such-theme"))
    }

    @MainActor
    func testSettingsMoveAnOldThemeIdToTheCatalog() {
        let defaults = MemoryPreferences()
        defaults.set("dark", forKey: DefaultsKey.terminalTheme)
        let settings = TerminalSettings(defaults: defaults)
        XCTAssertEqual(settings.themeId, TerminalTheme.defaultDarkId)
        XCTAssertEqual(settings.theme(darkAppearance: false).id, TerminalTheme.defaultDarkId)
        settings.themeId = TerminalTheme.systemId
        XCTAssertEqual(settings.theme(darkAppearance: false).id, TerminalTheme.defaultLightId)
    }

    func testContrastMatchesWcag() {
        XCTAssertEqual(RGB.contrast(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        XCTAssertEqual(RGB.contrast(0x777777, 0x777777), 1, accuracy: 0.001)
    }

    func testMix() {
        XCTAssertEqual(RGB.mix(0x000000, toward: 0xFFFFFF, by: 0), 0x000000)
        XCTAssertEqual(RGB.mix(0x000000, toward: 0xFFFFFF, by: 1), 0xFFFFFF)
        XCTAssertEqual(RGB.mix(0x000000, toward: 0xFFFFFF, by: 0.5), 0x808080)
    }

    func testChromeFollowsTheThemeAndStaysReadable() {
        for theme in TerminalTheme.catalog {
            let chrome = ChromePalette.derive(from: theme)
            XCTAssertEqual(chrome.isDark, theme.isDark, theme.id)
            XCTAssertEqual(chrome.terminal, theme.background)
            XCTAssertNotEqual(chrome.background, theme.background, "\(theme.id) chrome is a step off")
            XCTAssertGreaterThanOrEqual(
                RGB.contrast(chrome.text, chrome.background), 4.0, "\(theme.id) chrome text"
            )
            XCTAssertGreaterThanOrEqual(
                RGB.contrast(chrome.onAccent, chrome.accent), 3.0, "\(theme.id) text on the accent"
            )
            XCTAssertGreaterThanOrEqual(
                RGB.contrast(chrome.activeTabText, chrome.activeTab), 4.0, "\(theme.id) active tab"
            )
            XCTAssertNotEqual(chrome.activeTab, theme.accent, "\(theme.id) tab is a tint, not a fill")
        }
        let light = ChromePalette.derive(from: TerminalTheme.system(dark: false))
        XCTAssertGreaterThan(RGB.luminance(light.background), 0.5, "a light theme lights the chrome")
    }

    func testUnreadableThemeTextFallsBack() {
        let murky = TerminalTheme(
            id: "murky", name: "Murky", isDark: true, foreground: 0x303030, background: 0x202020,
            cursor: 0x303030, selection: 0x404040, accent: 0x2BC4B4,
            ansi: Array(repeating: 0x303030, count: 16)
        )
        XCTAssertEqual(ChromePalette.derive(from: murky).text, DesignTokens.Color.textPrimary.dark)
    }

    func testAccentIsReadableInBothAppearances() {
        let accent = DesignTokens.Color.accentPrimary
        XCTAssertGreaterThanOrEqual(RGB.contrast(accent.dark, DesignTokens.Color.bgApp.dark), 4.5)
        XCTAssertGreaterThanOrEqual(RGB.contrast(accent.light, DesignTokens.Color.bgSurface.light), 4.5)
        let fill = DesignTokens.Color.accentFill
        XCTAssertGreaterThanOrEqual(RGB.contrast(0xFFFFFF, fill.dark), 4.5, "white text on buttons")
    }
}

final class HostOSTests: XCTestCase {
    func testGuessesFromNameAndTags() {
        XCTAssertEqual(HostOS.guess(label: "Ubuntu web"), .ubuntu)
        XCTAssertEqual(HostOS.guess(label: "db-1", tags: ["prod", "debian12"]), .debian)
        XCTAssertEqual(HostOS.guess(label: "Rocky build box"), .centos)
        XCTAssertEqual(HostOS.guess(label: "search"), .generic, "no word match inside other words")
        XCTAssertEqual(HostOS.guess(label: "archive"), .generic, "arch must be a word of its own")
        XCTAssertEqual(HostOS.guess(label: "my win box"), .windows)
    }
}

@MainActor
final class AppearanceSettingTests: XCTestCase {
    func testDefaultsToAutoAndRemembersAChoice() {
        let defaults = MemoryPreferences()
        let setting = AppearanceSetting(defaults: defaults)
        XCTAssertEqual(setting.mode, .auto)
        XCTAssertNil(setting.forcesDark)
        setting.mode = .light
        XCTAssertEqual(setting.forcesDark, false)
        XCTAssertEqual(AppearanceSetting(defaults: defaults).mode, .light)
        defaults.set("purple", forKey: DefaultsKey.appearance)
        XCTAssertEqual(AppearanceSetting(defaults: defaults).mode, .auto, "an unknown value falls back")
    }
}
