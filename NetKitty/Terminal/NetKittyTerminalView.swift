import AppKit
import SwiftTerm

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: 1
        )
    }
}

extension TerminalSettings {
    var font: NSFont {
        let size = CGFloat(fontSize)
        if !fontName.isEmpty, let font = NSFont(name: fontName, size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    static var monospacedFamilies: [String] {
        NSFontManager.shared.availableFontFamilies.filter { family in
            guard let font = NSFont(name: family, size: 12) else { return false }
            return font.isFixedPitch
        }
    }
}

/// SwiftTerm's view, with our theme and a hook for appearance changes.
final class NetKittyTerminalView: TerminalView, TerminalScreen {
    var settings: TerminalSettings?
    /// The host's own theme, when it has one; it wins over the one in Settings.
    var hostThemeId: String? {
        didSet { if hostThemeId != oldValue { applyTheme() } }
    }
    /// Told when a click lands in this view, so that a split tab knows which pane is
    /// focused. SwiftTerm doesn't let `becomeFirstResponder` or `mouseDown` be overridden;
    /// `hitTest` it does, and a click always asks it.
    var onFocus: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit != nil, let event = NSApp.currentEvent,
            event.type == .leftMouseDown || event.type == .rightMouseDown
        {
            onFocus?()
        }
        return hit
    }

    func show(bytes: [UInt8]) {
        feed(byteArray: bytes[...])
    }

    func show(text: String) {
        feed(text: text)
    }

    func apply(_ settings: TerminalSettings) {
        self.settings = settings
        font = settings.font
        optionAsMetaKey = settings.optionAsMeta
        changeScrollback(settings.scrollback)
        applyTheme()
    }

    private func applyTheme() {
        guard let settings else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let theme = settings.theme(darkAppearance: dark, hostThemeId: hostThemeId)
        nativeForegroundColor = NSColor(rgb: theme.foreground)
        nativeBackgroundColor = NSColor(rgb: theme.background)
        caretColor = NSColor(rgb: theme.cursor)
        installColors(
            theme.ansi.map {
                SwiftTerm.Color(
                    red8: UInt16(($0 >> 16) & 0xFF), green8: UInt16(($0 >> 8) & 0xFF),
                    blue8: UInt16($0 & 0xFF)
                )
            })
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }
}

/// One terminal tab on screen: the session, and the view that draws it.
@MainActor
final class TerminalTab {
    let model: TerminalSessionModel
    let view: NetKittyTerminalView
    private let bridge: TerminalViewBridge

    init(hostId: String, hostLabel: String, pool: ConnectionPool, settings: TerminalSettings) {
        view = NetKittyTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.apply(settings)
        model = TerminalSessionModel(
            hostId: hostId, hostLabel: hostLabel, pool: pool, screen: view
        )
        bridge = TerminalViewBridge(model: model)
        view.terminalDelegate = bridge
    }

    /// A shell on this Mac.
    init(localWith pool: ConnectionPool, settings: TerminalSettings) {
        view = NetKittyTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.apply(settings)
        let name = Host.current().localizedName ?? "This Mac"
        model = TerminalSessionModel(local: LocalShellProcess(), label: name, pool: pool, screen: view)
        bridge = TerminalViewBridge(model: model)
        view.terminalDelegate = bridge
    }

    /// Where keys typed here go. Unset, they go to this pane's own session.
    var inputRoute: (([UInt8]) -> Void)? {
        get { bridge.route }
        set { bridge.route = newValue }
    }

    func close() {
        model.close()
        view.terminalDelegate = nil
    }
}

/// `TerminalViewDelegate`. SwiftTerm calls this on the main thread.
private final class TerminalViewBridge: TerminalViewDelegate {
    private weak var model: TerminalSessionModel?
    var route: (([UInt8]) -> Void)?

    @MainActor
    init(model: TerminalSessionModel) {
        self.model = model
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated { model?.sizeChanged(cols: newCols, rows: newRows) }
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        MainActor.assumeIsolated { model?.titleChanged(title) }
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Array(data)
        MainActor.assumeIsolated {
            if let route { route(bytes) } else { model?.send(bytes) }
        }
    }

    func scrolled(source: TerminalView, position: Double) {}

    /// Remote output can name any link, so only plain web links open.
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else { return }
        MainActor.assumeIsolated { _ = NSWorkspace.shared.open(url) }
    }

    func bell(source: TerminalView) {
        MainActor.assumeIsolated { NSSound.beep() }
    }

    /// OSC 52 would let any server overwrite the Mac's clipboard, so it does nothing.
    func clipboardCopy(source: TerminalView, content: Data) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
