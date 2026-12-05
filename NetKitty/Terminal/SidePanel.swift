import AppKit
import SwiftTerm
import SwiftUI

enum TerminalPanelPage: String, CaseIterable, Identifiable {
    case search, snippets, history, appearance

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .snippets: "curlybraces"
        case .history: "clock.fill"
        case .appearance: "paintpalette.fill"
        }
    }

    var title: String {
        switch self {
        case .search: "Search"
        case .snippets: "Snippets"
        case .history: "History"
        case .appearance: "Appearance"
        }
    }
}

/// The panel at the right of a terminal tab (⌘.): find in the scrollback, snippets, what
/// the panel sent, and the theme and font. It takes the terminal theme's colors.
struct TerminalSidePanel: View {
    let tab: SessionTab
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(TerminalPanelPage.allCases) { page in
                    let selected = sessions.sidePanel == page
                    Button {
                        sessions.sidePanel = page
                    } label: {
                        Image(systemName: page.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(selected ? chrome.text : chrome.secondaryText)
                            .frame(width: 32, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: NK.radius.md)
                                    .fill(selected ? chrome.selected : .clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(page.title)
                    .accessibilityLabel(page.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer()
                Button {
                    sessions.sidePanel = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(ChromeIconButtonStyle())
                .help("Hide Side Panel (⌘.)")
            }
            .padding(NK.space.sm)

            Group {
                switch sessions.sidePanel ?? .snippets {
                case .search: PanelSearch(view: tab.terminal.view)
                case .snippets: PanelSnippets()
                case .history: PanelHistory()
                case .appearance: PanelAppearance()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: NK.size.sidePanelWidth)
        .background(RoundedRectangle(cornerRadius: NK.radius.xl).fill(chrome.background))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.xl).strokeBorder(chrome.surface))
        .accessibilityIdentifier("terminalSidePanel")
    }
}

// MARK: Shared pieces

/// A plain text field on the chrome.
private struct PanelField: View {
    let prompt: String
    @Binding var text: String
    var symbol: String?
    var onSubmit: () -> Void = {}
    @Environment(\.chrome) private var chrome

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol).foregroundStyle(chrome.secondaryText)
            }
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .foregroundStyle(chrome.text)
                .onSubmit(onSubmit)
        }
        .font(NK.Fonts.body)
        .padding(.horizontal, 10)
        .frame(height: NK.size.field)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
    }
}

private struct PanelSectionTitle: View {
    let title: String
    @Environment(\.chrome) private var chrome

    var body: some View {
        Text(verbatim: title)
            .font(NK.Fonts.bodyMedium)
            .foregroundStyle(chrome.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PanelEmpty: View {
    let symbol: String
    let title: String
    let message: String
    @Environment(\.chrome) private var chrome

    var body: some View {
        VStack(spacing: NK.space.sm) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(chrome.secondaryText)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(chrome.surface))
            Text(verbatim: title)
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(chrome.text)
            Text(verbatim: message)
                .font(NK.Fonts.caption)
                .foregroundStyle(chrome.secondaryText)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, NK.space.lg)
        .padding(.top, 120)
    }
}

// MARK: Search

/// Finds text in the scrollback, with SwiftTerm's own search.
private struct PanelSearch: View {
    let view: NetKittyTerminalView
    @State private var query = ""
    @State private var caseSensitive = false
    @State private var regex = false
    @State private var summary: (index: Int, total: Int) = (0, 0)
    @Environment(\.chrome) private var chrome

    private var options: SearchOptions {
        SearchOptions(caseSensitive: caseSensitive, regex: regex, wholeWord: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.md) {
            PanelField(prompt: "Find in terminal", text: $query, symbol: "magnifyingglass") { next() }
            HStack(spacing: 6) {
                Text(verbatim: query.isEmpty ? "" : (summary.total == 0 ? "No matches" : "\(summary.index) of \(summary.total)"))
                    .font(NK.Fonts.caption)
                    .foregroundStyle(chrome.secondaryText)
                Spacer()
                Button { previous() } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help("Find Previous (⇧⌘G)")
                Button { next() } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help("Find Next (⌘G)")
            }
            .disabled(query.isEmpty)
            toggle("Match case", isOn: $caseSensitive)
            toggle("Regular expression", isOn: $regex)
        }
        .padding(.horizontal, NK.space.md)
        .onChange(of: query) { _, _ in refresh(jump: true) }
        .onChange(of: caseSensitive) { _, _ in refresh(jump: true) }
        .onChange(of: regex) { _, _ in refresh(jump: true) }
        .onDisappear { view.clearSearch() }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: NK.space.sm) {
                Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isOn.wrappedValue ? chrome.accent : chrome.secondaryText)
                Text(verbatim: title).foregroundStyle(chrome.text)
            }
            .font(NK.Fonts.body)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func refresh(jump: Bool) {
        guard !query.isEmpty else {
            view.clearSearch()
            summary = (0, 0)
            return
        }
        if jump { _ = view.findNext(query, options: options) }
        summary = view.searchMatchSummary(query, options: options)
    }

    private func next() {
        guard !query.isEmpty else { return }
        _ = view.findNext(query, options: options)
        summary = view.searchMatchSummary(query, options: options)
    }

    private func previous() {
        guard !query.isEmpty else { return }
        _ = view.findPrevious(query, options: options)
        summary = view.searchMatchSummary(query, options: options)
    }
}

// MARK: Snippets

private struct PanelSnippets: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @State private var query = ""
    @State private var searching = false
    @State private var editing: SnippetRecord?
    @State private var error: String?

    private var snippets: [SnippetRecord] { SnippetText.filter(app.vault.snippets, query: query) }

    var body: some View {
        if let editing {
            SnippetEditor(record: editing) { saved in
                if let saved {
                    do {
                        try app.vault.save(saved)
                    } catch {
                        self.error = error.displayMessage
                        return
                    }
                }
                self.editing = nil
            }
        } else {
            list
        }
    }

    private var list: some View {
        VStack(spacing: NK.space.sm) {
            HStack(spacing: 4) {
                Button {
                    editing = .draft()
                } label: {
                    Label("New Snippet", systemImage: "curlybraces")
                        .font(NK.Fonts.body)
                        .foregroundStyle(chrome.text)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("newSnippet")
                Spacer()
                Button { searching.toggle() } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help("Search snippets")
            }
            if searching {
                PanelField(prompt: "Search snippets", text: $query, symbol: "magnifyingglass")
            }
            if let error {
                Text(verbatim: error).font(NK.Fonts.caption).foregroundStyle(NK.Palette.danger)
            }
            Rectangle().fill(chrome.surface).frame(height: 1)
            if app.vault.snippets.isEmpty {
                PanelEmpty(
                    symbol: "curlybraces", title: "Create snippets from your commands",
                    message: "Keep the commands you use most and run them in one click.")
            } else if snippets.isEmpty {
                PanelEmpty(symbol: "magnifyingglass", title: "No snippets match", message: "")
            } else {
                NKScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(snippets, id: \.itemId) { snippet in
                            SnippetRow(snippet: snippet, canSend: sessions.activeTab?.isLive == true) { run in
                                sessions.send(snippet.script, run: run)
                            }
                            .contextMenu {
                                Button("Paste") { sessions.send(snippet.script, run: false) }
                                Button("Run") { sessions.send(snippet.script, run: true) }
                                Divider()
                                Button("Edit…") { editing = snippet }
                                    .disabled(snippet.readOnly)
                                Button("Delete", role: .destructive) { delete(snippet) }
                                    .disabled(snippet.readOnly)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, NK.space.md)
    }

    private func delete(_ snippet: SnippetRecord) {
        do {
            try app.vault.delete(snippet.itemId)
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// A snippet: its name and first line. Hovering offers Paste and Run.
private struct SnippetRow: View {
    let snippet: SnippetRecord
    let canSend: Bool
    let onSend: (_ run: Bool) -> Void
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        HStack(spacing: NK.space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: snippet.label.isEmpty ? "Untitled" : snippet.label)
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(chrome.text)
                    .lineLimit(1)
                Text(verbatim: SnippetText.preview(snippet.script))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(chrome.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if hovering, canSend {
                Button { onSend(false) } label: { Image(systemName: "doc.on.clipboard") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help("Paste into the terminal")
                Button { onSend(true) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help("Run in the terminal")
            }
        }
        .padding(.horizontal, NK.space.sm)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(hovering ? chrome.surface : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { if canSend { onSend(true) } }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Run") { onSend(true) }
        .accessibilityAction(named: "Paste") { onSend(false) }
    }
}

/// Adding or changing a snippet, inside the panel.
private struct SnippetEditor: View {
    @State var record: SnippetRecord
    let onDone: (SnippetRecord?) -> Void
    @State private var tags = ""
    @Environment(\.chrome) private var chrome

    init(record: SnippetRecord, onDone: @escaping (SnippetRecord?) -> Void) {
        _record = State(initialValue: record)
        _tags = State(initialValue: record.tags.joined(separator: ", "))
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.md) {
            PanelSectionTitle(title: record.id == nil ? "New Snippet" : "Edit Snippet")
            PanelField(prompt: "Name", text: $record.label)
            TextEditor(text: $record.script)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .foregroundStyle(chrome.text)
                .padding(6)
                .frame(height: 140)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
                .accessibilityLabel("Script")
            PanelField(prompt: "Tags, separated by commas", text: $tags)
            HStack {
                Button("Cancel") { onDone(nil) }
                    .buttonStyle(.plain)
                    .foregroundStyle(chrome.secondaryText)
                Spacer()
                Button("Save") {
                    record.tags = tags.split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    onDone(record)
                }
                .buttonStyle(NKPrimaryButtonStyle())
                .disabled(record.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, NK.space.md)
    }
}

// MARK: History

private struct PanelHistory: View {
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @State private var query = ""

    var body: some View {
        VStack(spacing: NK.space.sm) {
            PanelField(prompt: "Search history", text: $query, symbol: "magnifyingglass")
            let entries = sessions.history.matching(query)
            if sessions.history.entries.isEmpty {
                PanelEmpty(
                    symbol: "clock", title: "Nothing here yet",
                    message: "Snippets you paste or run show up here. What you type is not recorded.")
            } else {
                NKScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(entries) { entry in
                            HistoryRow(entry: entry, canSend: sessions.activeTab?.isLive == true) { run in
                                sessions.send(entry.command, run: run)
                            }
                        }
                    }
                }
                Button("Clear History") { sessions.history.clear() }
                    .buttonStyle(.plain)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(chrome.secondaryText)
                    .padding(.bottom, NK.space.sm)
            }
        }
        .padding(.horizontal, NK.space.md)
    }
}

private struct HistoryRow: View {
    let entry: CommandHistory.Entry
    let canSend: Bool
    let onSend: (_ run: Bool) -> Void
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        HStack(spacing: NK.space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: SnippetText.preview(entry.command))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(chrome.text)
                    .lineLimit(1)
                Text(verbatim: "\(entry.hostLabel) · \(entry.date.formatted(date: .omitted, time: .shortened))")
                    .font(NK.Fonts.micro)
                    .foregroundStyle(chrome.secondaryText)
            }
            Spacer(minLength: 0)
            if hovering, canSend {
                Button { onSend(true) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help("Run again")
            }
        }
        .padding(.horizontal, NK.space.sm)
        .frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(hovering ? chrome.surface : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if canSend { onSend(false) } }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Appearance

/// The font, its size and the theme, applied live.
private struct PanelAppearance: View {
    @Environment(AppModel.self) private var app
    @Environment(\.chrome) private var chrome
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var settings = app.terminalSettings
        NKScrollView {
            VStack(alignment: .leading, spacing: NK.space.md) {
                PanelSectionTitle(title: "Font")
                Menu {
                    Button("System Monospaced") { settings.fontName = "" }
                    Divider()
                    ForEach(TerminalSettings.monospacedFamilies, id: \.self) { family in
                        Button(family) { settings.fontName = family }
                    }
                } label: {
                    HStack {
                        Text(verbatim: settings.fontName.isEmpty ? "System Monospaced" : settings.fontName)
                            .foregroundStyle(chrome.text)
                        Spacer()
                        Image(systemName: "chevron.down").foregroundStyle(chrome.secondaryText)
                    }
                    .font(NK.Fonts.body)
                    .padding(.horizontal, 10)
                    .frame(height: NK.size.field)
                    .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                HStack(spacing: 6) {
                    Text("Text Size").font(NK.Fonts.body).foregroundStyle(chrome.secondaryText)
                    Spacer()
                    stepButton("minus") { settings.decreaseFont() }
                    Text(verbatim: "\(Int(settings.fontSize))")
                        .font(NK.Fonts.body.monospacedDigit())
                        .foregroundStyle(chrome.text)
                        .frame(width: 42, height: 30)
                        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
                    stepButton("plus") { settings.increaseFont() }
                }
                Rectangle().fill(chrome.surface).frame(height: 1)
                PanelSectionTitle(title: "Themes")
                ThemeRow(
                    theme: .system(dark: scheme == .dark), name: "Match System",
                    isSelected: settings.themeId == TerminalTheme.systemId
                ) { settings.themeId = TerminalTheme.systemId }
                ForEach(TerminalTheme.catalog) { theme in
                    ThemeRow(theme: theme, name: theme.name, isSelected: settings.themeId == theme.id) {
                        settings.themeId = theme.id
                    }
                }
            }
            .padding(.horizontal, NK.space.md)
            .padding(.bottom, NK.space.md)
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(chrome.text)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A theme: a small picture of a terminal in its colors, and its name.
private struct ThemeRow: View {
    let theme: TerminalTheme
    let name: String
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.md) {
                ThemeSwatch(theme: theme)
                Text(verbatim: name)
                    .font(NK.Fonts.body)
                    .foregroundStyle(chrome.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(chrome.accent)
                }
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.md)
                    .fill(isSelected || hovering ? chrome.surface : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ThemeSwatch: View {
    let theme: TerminalTheme

    var body: some View {
        let ansi = theme.ansi
        let green = SwiftUI.Color(rgb: ansi.count > 2 ? ansi[2] : theme.foreground)
        let blue = SwiftUI.Color(rgb: ansi.count > 4 ? ansi[4] : theme.foreground)
        let fg = SwiftUI.Color(rgb: theme.foreground)
        VStack(alignment: .leading, spacing: 3) {
            bar(fg, 48)
            bar(fg.opacity(0.6), 48)
            HStack(spacing: 3) {
                bar(green, 12)
                bar(blue, 16)
                bar(fg, 8)
                Rectangle().fill(SwiftUI.Color(rgb: theme.cursor)).frame(width: 3, height: 5)
            }
        }
        .padding(7)
        .frame(width: 62, height: 40, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 6).fill(SwiftUI.Color(rgb: theme.background)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.12)))
        .accessibilityHidden(true)
    }

    private func bar(_ color: SwiftUI.Color, _ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: width, height: 4)
    }
}
