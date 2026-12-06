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

    /// SwiftTerm's cursor for the shape and blink chosen in Settings.
    var cursorStyle: CursorStyle {
        switch (cursorShape, cursorBlink) {
        case (.block, true): .blinkBlock
        case (.block, false): .steadyBlock
        case (.underline, true): .blinkUnderline
        case (.underline, false): .steadyUnderline
        case (.bar, true): .blinkBar
        case (.bar, false): .steadyBar
        }
    }

    /// What a new view starts with. A program's own reset of the cursor (DECSCUSR 0) goes
    /// back to this, so it has to be set when the view is made.
    var terminalOptions: TerminalOptions {
        TerminalOptions(termName: terminalType, cursorStyle: cursorStyle, scrollback: scrollback)
    }

    /// The fonts that ship with NetKitty first, then the Mac's own monospaced families.
    static var monospacedFamilies: [String] {
        let bundled = BundledFonts.families.filter { NSFont(name: $0, size: 12) != nil }
        return bundled + NSFontManager.shared.availableFontFamilies.filter { family in
            guard !bundled.contains(family), let font = NSFont(name: family, size: 12) else { return false }
            return font.isFixedPitch
        }
    }

    /// A font's name in the menus. The fonts that ship with NetKitty say so.
    static func fontTitle(_ family: String) -> String {
        BundledFonts.isBundled(family) ? "\(family) (included)" : family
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
    /// Sees everything this view draws, and every size it takes: a shared session forwards
    /// both to its viewers.
    var onShown: (([UInt8]) -> Void)?
    var onResized: ((Int, Int) -> Void)?
    /// The size SwiftTerm last reported, which it does not otherwise expose.
    var reportedSize: (cols: Int, rows: Int) = (80, 25)

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if hit != nil, let event = NSApp.currentEvent,
            event.type == .leftMouseDown || event.type == .rightMouseDown
        {
            onFocus?()
        }
        return hit
    }

    /// Settings → Select text to copy: the selection goes to the clipboard when the button
    /// comes up, as in Termius. Only a selection made here, so a click alone copies nothing.
    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard settings?.selectToCopy == true, selectionActive,
            let text = getSelection(), !text.isEmpty
        else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// With select-to-copy, a right click pastes, unless a program in the terminal (such as
    /// htop or vim with the mouse on) has asked for the clicks.
    override func rightMouseDown(with event: NSEvent) {
        if settings?.selectToCopy == true, currentMouseMode == .off {
            paste(self)
            return
        }
        super.rightMouseDown(with: event)
    }

    /// Shown in a window and not behind another tab.
    var isOnScreen: Bool { window != nil && !isHiddenOrHasHiddenAncestor }

    /// The visual bell: the terminal flashes once in its own text color.
    func flash() {
        guard let layer else { return }
        let flash = CALayer()
        flash.frame = bounds
        flash.backgroundColor = nativeForegroundColor.cgColor
        flash.opacity = 0
        layer.addSublayer(flash)
        CATransaction.begin()
        CATransaction.setCompletionBlock { flash.removeFromSuperlayer() }
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [0.0, 0.25, 0.0]
        animation.keyTimes = [0, 0.3, 1]
        animation.duration = 0.2
        flash.add(animation, forKey: "bell")
        CATransaction.commit()
    }

    // MARK: Menu commands

    /// Clear Screen: drops the scrollback here and asks the shell to redraw its screen with
    /// Control-L, so that the prompt comes back at the top.
    func clearScreen(send: ([UInt8]) -> Void) {
        clearScrollback()
        send([0x0C])
    }

    func scrollToTop() { scroll(toPosition: 0) }
    func scrollToBottom() { scroll(toPosition: 1) }

    func show(bytes: [UInt8]) {
        feed(byteArray: bytes[...])
        onShown?(bytes)
    }

    func show(text: String) {
        feed(text: text)
        onShown?(Array(text.utf8))
    }

    func apply(_ settings: TerminalSettings) {
        self.settings = settings
        font = settings.font
        optionAsMetaKey = settings.optionAsMeta
        changeScrollback(settings.scrollback)
        setCursorStyle(settings.cursorStyle)
        useBrightColors = settings.boldIsBright
        // Off, bold leaves the color alone but explicit bright colors stay bright.
        collapseBrightColorsToBase = false
        // Every bell reaches the delegate, which plays it as Settings says and marks a tab
        // in the background; SwiftTerm still drops bursts of them.
        bellStyle = .sound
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
    /// Suggestions under the cursor while a command is typed. Off unless Settings says.
    private(set) var autocomplete: AutocompleteController!
    /// Told when the pane closes, for what hangs off it, such as a shared session.
    var onClose: (() -> Void)?

    init(hostId: String, hostLabel: String, pool: ConnectionPool, settings: TerminalSettings) {
        view = Self.makeView(settings)
        model = TerminalSessionModel(
            hostId: hostId, hostLabel: hostLabel, pool: pool, screen: view
        )
        // Mosh hosts run mosh-client here once SSH has started the server.
        model.programRunner = LocalProgramProcess()
        bridge = TerminalViewBridge(model: model, view: view)
        view.terminalDelegate = bridge
        apply(settings)
        attachAutocomplete()
    }

    /// A shell on this Mac.
    init(localWith pool: ConnectionPool, settings: TerminalSettings) {
        view = Self.makeView(settings)
        let name = Host.current().localizedName ?? "This Mac"
        let shell = LocalShellProcess()
        shell.term = settings.terminalType
        model = TerminalSessionModel(local: shell, label: name, pool: pool, screen: view)
        bridge = TerminalViewBridge(model: model, view: view)
        view.terminalDelegate = bridge
        apply(settings)
        attachAutocomplete()
    }

    /// A terminal fed by something other than SSH or a local shell, such as someone else's
    /// shared session.
    init(shell: LocalShell, label: String, pool: ConnectionPool, settings: TerminalSettings) {
        view = Self.makeView(settings)
        model = TerminalSessionModel(local: shell, label: label, pool: pool, screen: view)
        bridge = TerminalViewBridge(model: model, view: view)
        view.terminalDelegate = bridge
        apply(settings)
        attachAutocomplete()
    }

    private static func makeView(_ settings: TerminalSettings) -> NetKittyTerminalView {
        NetKittyTerminalView(
            frame: NSRect(x: 0, y: 0, width: 800, height: 500), font: settings.font,
            options: settings.terminalOptions)
    }

    /// Settings changed: the view redraws with them, and the session takes what it needs
    /// for its next connection.
    func apply(_ settings: TerminalSettings) {
        view.apply(settings)
        model.term = settings.terminalType
        model.autoReconnect = settings.autoReconnect
        // Turned off while counting down: stop.
        if !settings.autoReconnect, model.reconnectSchedule.isActive { model.cancelAutoReconnect() }
    }

    func clearScreen() {
        view.clearScreen { [weak self] bytes in self?.model.send(bytes) }
    }

    /// Where keys typed here go. Unset, they go to this pane's own session.
    var inputRoute: (([UInt8]) -> Void)? {
        get { bridge.route }
        set { bridge.route = newValue }
    }

    private func attachAutocomplete() {
        autocomplete = AutocompleteController(view: view, model: model) { [weak self] bytes in
            guard let self else { return }
            if let route = self.inputRoute { route(bytes) } else { self.model.send(bytes) }
        }
        bridge.autocomplete = autocomplete
    }

    func close() {
        onClose?()
        onClose = nil
        autocomplete.close()
        model.close()
        view.terminalDelegate = nil
    }
}

/// `TerminalViewDelegate`. SwiftTerm calls this on the main thread.
private final class TerminalViewBridge: TerminalViewDelegate {
    private weak var model: TerminalSessionModel?
    private weak var view: NetKittyTerminalView?
    var route: (([UInt8]) -> Void)?
    weak var autocomplete: AutocompleteController?

    @MainActor
    init(model: TerminalSessionModel, view: NetKittyTerminalView) {
        self.model = model
        self.view = view
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated {
            model?.sizeChanged(cols: newCols, rows: newRows)
            view?.reportedSize = (newCols, newRows)
            view?.onResized?(newCols, newRows)
        }
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        MainActor.assumeIsolated { model?.titleChanged(title) }
    }

    /// OSC 7: the shell's folder, for path suggestions.
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        MainActor.assumeIsolated {
            autocomplete?.reportedDirectory = directory.flatMap(PromptLine.directory(fromOSC7:))
        }
    }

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
        MainActor.assumeIsolated {
            guard let model, let view, let mode = view.settings?.bell else { return }
            let shown = view.isOnScreen
            guard model.bellRang(mode, shown: shown) else { return }
            switch mode {
            case .sound: NSSound.beep()
            case .visual: if shown { view.flash() }
            case .none: break
            }
        }
    }

    /// OSC 52 would let any server overwrite the Mac's clipboard, so it does nothing.
    func clipboardCopy(source: TerminalView, content: Data) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}
