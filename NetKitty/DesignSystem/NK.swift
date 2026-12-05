import AppKit
import SwiftUI

extension NSColor {
    /// A color that follows the view's appearance, from a dark and a light token.
    convenience init(pair: DesignTokens.ColorPair) {
        self.init(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(rgb: pair.value(dark: dark))
        }
    }
}

extension Color {
    init(_ pair: DesignTokens.ColorPair) {
        self.init(nsColor: NSColor(pair: pair))
    }

    init(rgb: UInt32) {
        self.init(nsColor: NSColor(rgb: rgb))
    }
}

/// The design system's colors, fonts and sizes, from `DesignTokens`.
enum NK {
    typealias T = DesignTokens

    enum Palette {
        static let app = Color(T.Color.bgApp)
        static let sidebar = Color(T.Color.bgSidebar)
        static let surface = Color(T.Color.bgSurface)
        static let titlebar = Color(T.Color.bgTitlebar)
        static let selected = Color(T.Color.bgSelected)
        static let hover = Color(T.Color.bgHover)
        static let overlay = Color(T.Color.bgOverlay)
        static let border = Color(T.Color.borderInput)
        static let subtleBorder = Color(T.Color.borderSubtle)
        static let text = Color(T.Color.textPrimary)
        static let secondaryText = Color(T.Color.textSecondary)
        static let tertiaryText = Color(T.Color.textTertiary)
        static let onAccent = Color(T.Color.textOnAccent)
        static let accent = Color(T.Color.accentPrimary)
        static let accentFill = Color(T.Color.accentFill)
        static let accentFillHover = Color(T.Color.accentFillHover)
        static let accentSoft = Color(T.Color.accentSoft)
        static let success = Color(T.Color.accentSuccess)
        static let warning = Color(T.Color.accentWarning)
        static let danger = Color(T.Color.accentDanger)
        /// The dark theme's amber in both themes, for fills that carry dark glyphs (the
        /// broadcast badge): the light theme's warning is a text colour, too dark to fill.
        static let warningFill = Color(red: 0xE5 / 255, green: 0xA9 / 255, blue: 0x3D / 255)
        static let group = Color(T.Color.iconGroup)
    }

    enum Fonts {
        static let title = Font.system(size: T.FontSize.title, weight: .semibold)
        static let body = Font.system(size: T.FontSize.body)
        static let bodyMedium = Font.system(size: T.FontSize.body, weight: .medium)
        static let table = Font.system(size: T.FontSize.table)
        static let caption = Font.system(size: T.FontSize.caption)
        static let micro = Font.system(size: T.FontSize.micro)
    }

    static let space = T.Space.self
    static let radius = T.Radius.self
    static let size = T.Size.self
}

// MARK: Chrome

/// Colors for the tab bar and whatever sits around a terminal. Outside a terminal tab this
/// is the UI theme; inside one it is derived from the terminal theme.
struct Chrome: Equatable {
    var background: Color
    var surface: Color
    var selected: Color
    var text: Color
    var secondaryText: Color
    var accent: Color
    var onAccent: Color
    var activeTab: Color
    var activeTabText: Color
    var terminal: Color
    var colorScheme: ColorScheme?

    static let ui = Chrome(
        // Tab pills: in the light theme the chosen one is raised to white, as tabs are.
        background: NK.Palette.titlebar,
        surface: Color(DesignTokens.ColorPair(dark: 0x33364A, light: 0xD8DCE4)),
        selected: Color(DesignTokens.ColorPair(dark: 0x3F4256, light: 0xFFFFFF)),
        text: NK.Palette.text,
        secondaryText: NK.Palette.secondaryText, accent: NK.Palette.accent,
        onAccent: NK.Palette.onAccent, activeTab: NK.Palette.accentSoft,
        activeTabText: NK.Palette.accent, terminal: NK.Palette.app, colorScheme: nil
    )

    init(
        background: Color, surface: Color, selected: Color, text: Color, secondaryText: Color,
        accent: Color, onAccent: Color, activeTab: Color, activeTabText: Color, terminal: Color,
        colorScheme: ColorScheme?
    ) {
        self.background = background
        self.surface = surface
        self.selected = selected
        self.text = text
        self.secondaryText = secondaryText
        self.accent = accent
        self.onAccent = onAccent
        self.activeTab = activeTab
        self.activeTabText = activeTabText
        self.terminal = terminal
        self.colorScheme = colorScheme
    }

    init(_ palette: ChromePalette) {
        self.init(
            background: Color(rgb: palette.background), surface: Color(rgb: palette.surface),
            selected: Color(rgb: palette.selected), text: Color(rgb: palette.text),
            secondaryText: Color(rgb: palette.secondaryText), accent: Color(rgb: palette.accent),
            onAccent: Color(rgb: palette.onAccent), activeTab: Color(rgb: palette.activeTab),
            activeTabText: Color(rgb: palette.activeTabText), terminal: Color(rgb: palette.terminal),
            colorScheme: palette.isDark ? .dark : .light
        )
    }
}

private struct ChromeKey: EnvironmentKey {
    static let defaultValue = Chrome.ui
}

extension EnvironmentValues {
    var chrome: Chrome {
        get { self[ChromeKey.self] }
        set { self[ChromeKey.self] = newValue }
    }
}

// MARK: Buttons

/// The big filled button at the foot of an inspector, and the primary action elsewhere.
struct NKPrimaryButtonStyle: ButtonStyle {
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NK.Fonts.bodyMedium)
            // Disabled, it turns neutral rather than a washed-out teal, as Termius draws it.
            .foregroundStyle(isEnabled ? NK.Palette.onAccent : NK.Palette.tertiaryText)
            .padding(.horizontal, NK.space.lg)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: fullWidth ? 38 : NK.size.field)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(
                        !isEnabled ? NK.Palette.selected
                            : configuration.isPressed ? NK.Palette.accentFillHover : NK.Palette.accentFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
    }
}

/// Toolbar buttons: label on the surface color, a step lighter on hover.
struct NKToolbarButtonStyle: ButtonStyle {
    var prominent = false
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NK.Fonts.body)
            .foregroundStyle(NK.Palette.text)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    // The toolbar band is the sidebar color, which is also the surface color,
                    // so a prominent button sits on the selected fill to show at all.
                    .fill(
                        prominent
                            ? (configuration.isPressed || hovering ? NK.Palette.selected.opacity(0.75) : NK.Palette.selected)
                            : (configuration.isPressed || hovering ? NK.Palette.selected : .clear))
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
            .onHover { hovering = $0 }
    }
}

/// A full-width footer button that is not the primary action: Stop, Cancel, Forget.
struct NKNeutralWideButtonStyle: ButtonStyle {
    var destructive = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NK.Fonts.bodyMedium)
            .foregroundStyle(destructive ? NK.Palette.danger : NK.Palette.text)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(configuration.isPressed ? NK.Palette.hover : NK.Palette.selected))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
    }
}

/// The section toolbars' first button: `+ New …` with a menu of other new things behind a
/// chevron, as one pill.
struct NKSplitButton<MenuContent: View>: View {
    let title: String
    var symbol = "plus"
    var identifier: String?
    let action: () -> Void
    @ViewBuilder var menu: MenuContent
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                Label(title, systemImage: symbol)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.text)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier ?? title)
            Rectangle().fill(NK.Palette.subtleBorder).frame(width: 1, height: 32)
            Menu {
                menu
            } label: {
                Label("More", systemImage: "chevron.down").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 30, height: 32)
            .accessibilityLabel("More")
        }
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
        .opacity(isEnabled ? 1 : 0.45)
        .fixedSize()
    }
}

/// A small action on a card, such as Start or Stop: accent text on a raised chip.
struct NKChipButtonStyle: ButtonStyle {
    /// The label's colour; the accent unless the chip does something destructive.
    var tint: Color = NK.Palette.accent
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NK.Fonts.bodyMedium)
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(configuration.isPressed || hovering ? NK.Palette.accentSoft : NK.Palette.selected)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.md))
            .onHover { hovering = $0 }
    }
}

/// A square icon button, 28pt.
struct NKIconButtonStyle: ButtonStyle {
    var tint: Color? = nil
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14))
            .foregroundStyle(tint ?? NK.Palette.secondaryText)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(configuration.isPressed || hovering ? NK.Palette.selected : .clear)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

// MARK: Empty state

/// The same empty state everywhere: an icon in a rounded square, a title and a line of text.
struct NKEmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: NK.space.md) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(NK.Palette.secondaryText)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
            Text(verbatim: title)
                .font(NK.Fonts.title)
                .foregroundStyle(NK.Palette.text)
            Text(verbatim: message)
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            actions
        }
        .padding(NK.space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension NKEmptyState where Actions == EmptyView {
    init(symbol: String, title: String, message: String) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}

// MARK: Keycaps

/// A read-only fact in an inspector: the name quiet at the left, the value at the right.
struct NKDetailRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Text(verbatim: title).foregroundStyle(NK.Palette.secondaryText)
            Spacer(minLength: NK.space.sm)
            Text(verbatim: value).foregroundStyle(NK.Palette.text).textSelection(.enabled)
        }
        .font(NK.Fonts.body)
        .accessibilityElement(children: .combine)
    }
}

/// A shortcut shown as a chip, as menus and the palette show it.
struct NKKeycap: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(NK.Fonts.micro)
            .foregroundStyle(NK.Palette.secondaryText)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4).fill(NK.Palette.selected))
    }
}

// MARK: Scrolling

/// A vertical `ScrollView`. Offscreen renders of the screens (DEBUG only) cannot draw an
/// AppKit-backed scroll view, so there it lays the content out flat.
struct NKScrollView<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if DEBUG
            if NKRendering.flat {
                // An overlay does not size its parent, so long content is cut off instead
                // of growing the window.
                SwiftUI.Color.clear
                    .overlay(alignment: .top) {
                        content.fixedSize(horizontal: false, vertical: true)
                    }
                    .clipped()
            } else {
                ScrollView { content }
            }
        #else
            ScrollView { content }
        #endif
    }
}

/// A sideways `ScrollView` without indicators, as path bars use. It starts at its trailing
/// end, so a long path shows the folder you are in. Offscreen renders, which cannot draw a
/// sideways scroll view, draw the row's trailing end the same way.
struct NKHorizontalScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if DEBUG
            if NKRendering.flat {
                SwiftUI.Color.clear
                    .overlay(alignment: .leading) {
                        ViewThatFits(in: .horizontal) {
                            content.fixedSize()
                            SwiftUI.Color.clear.overlay(alignment: .trailing) { content.fixedSize() }
                        }
                    }
                    .clipped()
            } else {
                scroll
            }
        #else
            scroll
        #endif
    }

    private var scroll: some View {
        ScrollView(.horizontal, showsIndicators: false) { content }
            .defaultScrollAnchor(.trailing)
    }
}

#if DEBUG
    /// Set by the offscreen screen renderer, never by the app.
    @MainActor enum NKRendering {
        static var flat = false
    }
#endif

/// A field's name above it once it holds a value, as Termius does, so that a filled field
/// still says what it is.
struct FilledLabel<Field: View>: View {
    let title: String
    let filled: Bool
    @ViewBuilder var field: Field

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if filled {
                Text(verbatim: title)
                    .font(NK.Fonts.micro)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .padding(.leading, 2)
            }
            field
        }
    }
}

/// A choice shown as its value and a chevron, flat, as Termius's settings show them: no
/// bezel, a pill under the pointer.
struct NKInlineMenu<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    @State private var hovering = false

    private var current: String { options.first { $0.0 == selection }?.1 ?? "" }

    var body: some View {
        Menu {
            ForEach(options, id: \.0) { option in
                Button {
                    selection = option.0
                } label: {
                    if option.0 == selection {
                        Label(option.1, systemImage: "checkmark")
                    } else {
                        Text(verbatim: option.1)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: current)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(NK.Fonts.body)
            .foregroundStyle(NK.Palette.text)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(hovering ? NK.Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

