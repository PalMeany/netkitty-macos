import AppKit
import SwiftTerm
import SwiftUI

enum TerminalPanelPage: String, CaseIterable, Identifiable {
    case search, snippets, history, ai, appearance

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .search: "magnifyingglass"
        case .snippets: "curlybraces"
        case .history: "clock.fill"
        case .ai: "sparkles"
        case .appearance: "paintpalette.fill"
        }
    }

    var title: String {
        switch self {
        case .search: "Search"
        case .snippets: "Snippets"
        case .history: "History"
        case .ai: "Ask AI"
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
                    PanelPageButton(page: page, selected: sessions.sidePanel == page) {
                        sessions.sidePanel = page
                    }
                }
                // No close button here: the toolbar's sidebar button and ⌘. hide the panel,
                // as in Termius.
                Spacer()
                RecordOutputButton()
            }
            .padding(NK.space.sm)

            Group {
                switch sessions.sidePanel ?? .snippets {
                case .search: PanelSearch()
                case .snippets: PanelSnippets()
                case .history: PanelHistory()
                case .ai: PanelAskAI()
                case .appearance: PanelAppearance()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: NK.size.sidePanelWidth)
        .background(RoundedRectangle(cornerRadius: NK.radius.xl).fill(chrome.background))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.xl).strokeBorder(chrome.surface))
        .accessibilityElement(children: .contain)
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
/// What the Search page looks for. It lives on the session manager, so that ⌘F, ⌘G and
/// ⇧⌘G reach it from the menu bar.
struct TerminalSearchState: Equatable {
    var query = ""
    var caseSensitive = false
    var regex = false
    var index = 0
    var total = 0
    /// Bumped by ⌘F to put the cursor in the field.
    var focusRequest = 0
}

extension SessionManager {
    private var searchOptions: SearchOptions {
        SearchOptions(caseSensitive: search.caseSensitive, regex: search.regex, wholeWord: false)
    }

    /// ⌘F in a terminal tab: the side panel's Search page, with the cursor in its field.
    func openSearch() {
        sidePanel = .search
        search.focusRequest += 1
    }

    func findNext() { step(forward: true) }
    func findPrevious() { step(forward: false) }

    /// Runs the search again after the query or an option changed, from the first match.
    func refreshSearch() {
        guard let view = activeTab?.terminal.view else { return }
        guard !search.query.isEmpty else {
            view.clearSearch()
            (search.index, search.total) = (0, 0)
            return
        }
        _ = view.findNext(search.query, options: searchOptions)
        (search.index, search.total) = view.searchMatchSummary(search.query, options: searchOptions)
    }

    func clearSearch() {
        activeTab?.terminal.view.clearSearch()
    }

    private func step(forward: Bool) {
        guard let view = activeTab?.terminal.view, !search.query.isEmpty else { return }
        if forward {
            _ = view.findNext(search.query, options: searchOptions)
        } else {
            _ = view.findPrevious(search.query, options: searchOptions)
        }
        (search.index, search.total) = view.searchMatchSummary(search.query, options: searchOptions)
    }
}

/// Finds text in the scrollback, with SwiftTerm's own search. The arrows sit in the field,
/// as Termius has them.
private struct PanelSearch: View {
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var sessions = sessions
        VStack(alignment: .leading, spacing: NK.space.md) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass").foregroundStyle(chrome.secondaryText)
                TextField("Search terminal · ⌘F", text: $sessions.search.query)
                    .textFieldStyle(.plain)
                    .foregroundStyle(chrome.text)
                    .focused($focused)
                    .onSubmit { sessions.findNext() }
                    .accessibilityIdentifier("terminalSearchField")
                if !sessions.search.query.isEmpty {
                    Button {
                        sessions.search.query = ""
                        sessions.clearSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(chrome.secondaryText)
                    .help("Clear")
                    .accessibilityLabel("Clear search")
                }
                Button { sessions.findPrevious() } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.plain)
                    .foregroundStyle(chrome.secondaryText)
                    .frame(width: 22, height: 22)
                    .help(Shortcuts.help("Find Previous", .findPrevious))
                    .disabled(sessions.search.query.isEmpty)
                Button { sessions.findNext() } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain)
                    .foregroundStyle(chrome.secondaryText)
                    .frame(width: 22, height: 22)
                    .help(Shortcuts.help("Find Next", .findNext))
                    .disabled(sessions.search.query.isEmpty)
            }
            .font(NK.Fonts.body)
            .padding(.leading, 10)
            .padding(.trailing, 4)
            .frame(height: NK.size.field)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
            if !sessions.search.query.isEmpty {
                Text(verbatim: sessions.search.total == 0 ? "No matches" : "\(sessions.search.index) of \(sessions.search.total)")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(chrome.secondaryText)
            }
            toggle("Match case", isOn: $sessions.search.caseSensitive)
            toggle("Regular expression", isOn: $sessions.search.regex)
        }
        .padding(.horizontal, NK.space.md)
        .onChange(of: sessions.search.query) { _, _ in sessions.refreshSearch() }
        .onChange(of: sessions.search.caseSensitive) { _, _ in sessions.refreshSearch() }
        .onChange(of: sessions.search.regex) { _, _ in sessions.refreshSearch() }
        .onChange(of: sessions.search.focusRequest) { _, _ in focused = true }
        .onAppear { focused = true }
        .onDisappear { sessions.clearSearch() }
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
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(SnippetText.grouped(snippets), id: \.package) { group in
                            if let package = group.package {
                                PackageHeader(name: package, count: group.snippets.count)
                            }
                            ForEach(group.snippets, id: \.itemId) { snippet in
                                row(snippet)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, NK.space.md)
    }

    private func row(_ snippet: SnippetRecord) -> some View {
        SnippetRow(snippet: snippet, canSend: sessions.activeTab?.canSend == true) { run in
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
            Image(systemName: "curlybraces")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(chrome.secondaryText)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: NK.radius.sm).fill(chrome.surface))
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
                Button("Paste") { onSend(false) }
                    .buttonStyle(ChromeChipButtonStyle())
                    .help("Paste into the terminal")
                Button("Run") { onSend(true) }
                    .buttonStyle(ChromeChipButtonStyle(prominent: true))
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

/// A package's name and how many snippets are in it, above them.
private struct PackageHeader: View {
    let name: String
    let count: Int
    @Environment(\.chrome) private var chrome

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: "shippingbox").foregroundStyle(chrome.secondaryText)
            Text(verbatim: name).font(NK.Fonts.bodyMedium).foregroundStyle(chrome.text)
            Text(verbatim: count == 1 ? "1 snippet" : "\(count) snippets")
                .font(NK.Fonts.caption)
                .foregroundStyle(chrome.secondaryText)
        }
        .padding(.horizontal, NK.space.sm)
        .padding(.top, NK.space.md)
        .padding(.bottom, 2)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A small text button in the chrome's colors: Paste, or Run with the accent.
struct ChromeChipButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.chrome) private var chrome

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(NK.Fonts.caption.weight(.medium))
            .foregroundStyle(prominent ? chrome.onAccent : chrome.text)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.sm)
                    .fill(prominent ? chrome.accent : chrome.selected)
                    .opacity(configuration.isPressed ? 0.8 : 1))
            .contentShape(Rectangle())
    }
}

/// Adding or changing a snippet, inside the panel.
private struct SnippetEditor: View {
    @State var record: SnippetRecord
    let onDone: (SnippetRecord?) -> Void
    @State private var tags = ""
    @State private var package = ""
    @Environment(\.chrome) private var chrome

    init(record: SnippetRecord, onDone: @escaping (SnippetRecord?) -> Void) {
        _record = State(initialValue: record)
        _tags = State(initialValue: record.tags.joined(separator: ", "))
        _package = State(initialValue: record.package ?? "")
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.md) {
            PanelSectionTitle(title: record.id == nil ? "New Snippet" : "Edit Snippet")
            PanelField(prompt: "Name", text: $record.label)
            GenerateSnippetButton(description: record.label) { record.script = $0 }
                .buttonStyle(ChromeChipButtonStyle())
            PanelField(prompt: "Package", text: $package, symbol: "shippingbox")
            ZStack(alignment: .topLeading) {
                if record.script.isEmpty {
                    Text("Script *")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(chrome.secondaryText)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                TextEditor(text: $record.script)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(chrome.text)
                    .padding(6)
                    .accessibilityLabel("Script")
            }
            .frame(height: 140)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(chrome.surface))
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
                    record.package = package
                    onDone(record)
                }
                .buttonStyle(ChromeChipButtonStyle(prominent: true))
                .disabled(record.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, NK.space.md)
    }
}

// MARK: History

/// What the panel sent, and on request the host's own shell history, read from
/// `~/.bash_history` and `~/.zsh_history` over SFTP. Keystrokes are never recorded.
/// Click pastes a command; Return in the search field, or the play button, runs it.
private struct PanelHistory: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    @State private var query = ""
    @State private var selection: String?

    /// One row: something the panel sent, or a line of the host's history.
    private struct Row: Identifiable {
        let id: String
        let command: String
        let subtitle: String?
        let fromServer: Bool
    }

    /// The focused pane's host, when it is a saved or quick-connect host with a connection.
    private var model: TerminalSessionModel? {
        guard let model = sessions.activeTab?.terminal.model, !model.isLocal else { return nil }
        return model
    }

    private var serverState: HostHistoryCache.State? {
        model.flatMap { app.hostHistory.state(for: $0.hostId) }
    }

    private var sentRows: [Row] {
        sessions.history.matching(query).map { entry in
            Row(
                id: "sent:" + entry.command, command: entry.command,
                subtitle: "\(entry.hostLabel) · \(entry.date.formatted(date: .omitted, time: .shortened))",
                fromServer: false)
        }
    }

    private var serverRows: [Row] {
        guard case .loaded(let loaded)? = serverState else { return [] }
        return ShellHistory.matching(loaded.entries, query: query).map { entry in
            Row(
                id: "server:" + entry.command, command: entry.command,
                subtitle: entry.date.map { $0.formatted(date: .abbreviated, time: .shortened) }, fromServer: true)
        }
    }

    var body: some View {
        let sent = sentRows
        let server = serverRows
        let all = sent + server
        let canSend = sessions.activeTab?.canSend == true
        VStack(spacing: NK.space.sm) {
            PanelField(prompt: "Search history", text: $query, symbol: "magnifyingglass") {
                // Return runs the picked command, or the first match.
                if let row = all.first(where: { $0.id == selection }) ?? all.first, canSend {
                    sessions.send(row.command, run: true)
                }
            }
            .onKeyPress(.downArrow) { move(1, in: all) }
            .onKeyPress(.upArrow) { move(-1, in: all) }
            .onChange(of: query) { _, _ in selection = nil }
            if model != nil {
                serverBar(count: server.count)
            }
            if all.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    NKScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            if !sent.isEmpty {
                                if model != nil, !server.isEmpty { PanelSectionTitle(title: "Sent from NetKitty") }
                                ForEach(sent) { row(for: $0, canSend: canSend) }
                            }
                            if !server.isEmpty {
                                if !sent.isEmpty { PanelSectionTitle(title: "On the server").padding(.top, NK.space.sm) }
                                ForEach(server) { row(for: $0, canSend: canSend) }
                            }
                        }
                    }
                    .onChange(of: selection) { _, id in
                        if let id { proxy.scrollTo(id) }
                    }
                }
                if !sessions.history.entries.isEmpty {
                    Rectangle().fill(chrome.surface).frame(height: 1)
                    Button("Clear Sent Commands") { sessions.history.clear() }
                        .buttonStyle(ChromeChipButtonStyle())
                        .padding(.bottom, NK.space.sm)
                }
            }
        }
        .padding(.horizontal, NK.space.md)
    }

    private func row(for row: Row, canSend: Bool) -> some View {
        HistoryRow(
            command: row.command, subtitle: row.subtitle, isSelected: selection == row.id, canSend: canSend
        ) { run in
            selection = row.id
            sessions.send(row.command, run: run)
        }
        .id(row.id)
    }

    private func move(_ step: Int, in rows: [Row]) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let current = rows.firstIndex { $0.id == selection } ?? (step > 0 ? -1 : rows.count)
        selection = rows[min(max(current + step, 0), rows.count - 1)].id
        return .handled
    }

    /// Load from server, its progress, or what was read.
    @ViewBuilder
    private func serverBar(count: Int) -> some View {
        HStack(spacing: NK.space.sm) {
            switch serverState {
            case nil:
                Button {
                    load()
                } label: {
                    Label("Load history from server", systemImage: "arrow.down.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ChromeChipButtonStyle(prominent: true))
                .disabled(model?.connection?.ssh == nil)
                .help("Reads ~/.bash_history and ~/.zsh_history once, over SFTP. Nothing is saved.")
                .accessibilityIdentifier("loadServerHistory")
            case .loading?:
                ProgressView().controlSize(.small)
                Text("Reading the history files…")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(chrome.secondaryText)
                Spacer(minLength: 0)
            case .loaded(let loaded)?:
                Text(verbatim: summary(loaded, shown: count))
                    .font(NK.Fonts.caption)
                    .foregroundStyle(chrome.secondaryText)
                    .lineLimit(2)
                    .help(loaded.skipped.joined(separator: "\n"))
                Spacer(minLength: 0)
                Button {
                    load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(ChromeIconButtonStyle())
                .disabled(model?.connection?.ssh == nil)
                .help("Read the files again")
            case .failed(let message)?:
                Text(verbatim: message)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.danger)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Try Again", action: load)
                    .buttonStyle(ChromeChipButtonStyle())
                    .disabled(model?.connection?.ssh == nil)
            }
        }
        .frame(minHeight: 28)
    }

    private func summary(_ loaded: ShellHistory.Loaded, shown: Int) -> String {
        if loaded.files.isEmpty {
            return loaded.skipped.first ?? "No history file in the home folder."
        }
        let total = loaded.entries.count
        let commands = total == 1 ? "1 command" : "\(total) commands"
        return query.isEmpty ? "\(commands) from the server" : "\(shown) of \(commands)"
    }

    @ViewBuilder
    private var emptyState: some View {
        if !query.isEmpty {
            PanelEmpty(symbol: "magnifyingglass", title: "Nothing matches", message: "")
        } else if model != nil {
            PanelEmpty(
                symbol: "clock", title: "Nothing here yet",
                message: "Load the host’s own history, or paste and run snippets. What you type is never recorded.")
        } else {
            PanelEmpty(
                symbol: "clock", title: "Nothing here yet",
                message: "Snippets you paste or run show up here. What you type is not recorded.")
        }
    }

    /// Opens an SFTP channel on the tab's connection just to read the two files, then
    /// closes it. The terminal is not touched.
    private func load() {
        guard let model, let ssh = model.connection?.ssh else { return }
        app.hostHistory.load(hostId: model.hostId) {
            try await ssh.openSftp(cancel: CancelHandle())
        }
    }
}

private struct HistoryRow: View {
    let command: String
    let subtitle: String?
    let isSelected: Bool
    let canSend: Bool
    let onSend: (_ run: Bool) -> Void
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        HStack(spacing: NK.space.sm) {
            VStack(alignment: .leading, spacing: 2) {
                // A command of several lines shows its first, marked as going on.
                Text(verbatim: SnippetText.preview(command) + (command.contains("\n") ? " …" : ""))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(chrome.text)
                    .lineLimit(1)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(NK.Fonts.micro)
                        .foregroundStyle(chrome.secondaryText)
                }
            }
            Spacer(minLength: 0)
            if hovering || isSelected, canSend {
                Button { onSend(true) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(ChromeIconButtonStyle())
                    .help("Run")
            }
        }
        .padding(.horizontal, NK.space.sm)
        .frame(minHeight: subtitle == nil ? 32 : 40)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.md)
                .fill(isSelected || hovering ? chrome.surface : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if canSend { onSend(false) } }
        .help(command.contains("\n") ? command : "")
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Paste") { if canSend { onSend(false) } }
        .accessibilityAction(named: "Run") { if canSend { onSend(true) } }
    }
}

// MARK: Appearance

/// The font, its size and the theme, applied live.
private struct PanelAppearance: View {
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    /// Folded by default, as in Termius, so that the themes start near the top.
    @State private var fontExpanded = false
    @Environment(\.chrome) private var chrome
    @Environment(\.colorScheme) private var scheme

    /// The focused pane's host, when it has a theme of its own. Picking a theme then
    /// changes that host's theme, so the terminal on screen always takes the pick.
    private var themedHost: HostRecord? {
        guard let model = sessions.activeTab?.terminal.model, !model.isLocal,
            let host = app.vault.host(model.hostId), host.terminalThemeId != nil
        else { return nil }
        return host
    }

    private var selectedThemeId: String {
        themedHost?.terminalThemeId ?? app.terminalSettings.themeId
    }

    private func pick(_ id: String) {
        if var host = themedHost {
            // Match System on a host means "as in Settings".
            host.terminalThemeId = id == TerminalTheme.systemId ? nil : id
            try? app.vault.save(host)
        } else {
            app.terminalSettings.themeId = id
        }
    }

    private func useDefault() {
        guard var host = themedHost else { return }
        host.terminalThemeId = nil
        try? app.vault.save(host)
    }

    var body: some View {
        @Bindable var settings = app.terminalSettings
        ScrollViewReader { proxy in
        NKScrollView {
            VStack(alignment: .leading, spacing: NK.space.md) {
                Button {
                    fontExpanded.toggle()
                } label: {
                    HStack {
                        Text("Font").font(NK.Fonts.bodyMedium).foregroundStyle(chrome.text)
                        Spacer()
                        if !fontExpanded {
                            Text(verbatim: "\(settings.fontName.isEmpty ? "System" : settings.fontName) · \(Int(settings.fontSize))")
                                .font(NK.Fonts.caption)
                                .foregroundStyle(chrome.secondaryText)
                                .lineLimit(1)
                        }
                        Image(systemName: fontExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(chrome.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(fontExpanded ? "Hide font settings" : "Show font settings")
                if fontExpanded {
                Menu {
                    Button("System Monospaced") { settings.fontName = "" }
                    Divider()
                    ForEach(TerminalSettings.monospacedFamilies, id: \.self) { family in
                        Button(TerminalSettings.fontTitle(family)) { settings.fontName = family }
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
                }
                Rectangle().fill(chrome.surface).frame(height: 1)
                PanelSectionTitle(title: "Themes")
                if let host = themedHost {
                    HStack(spacing: NK.space.sm) {
                        Text(verbatim: "Theme for \(host.label) only")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(chrome.secondaryText)
                            .lineLimit(2)
                        Spacer(minLength: NK.space.sm)
                        Button("Use Default", action: useDefault)
                            .buttonStyle(ChromeChipButtonStyle())
                    }
                    .accessibilityIdentifier("hostThemeNotice")
                }
                ThemeRow(
                    theme: .system(dark: scheme == .dark), name: "Match System",
                    isSelected: selectedThemeId == TerminalTheme.systemId, isSystem: true
                ) { pick(TerminalTheme.systemId) }
                .id(TerminalTheme.systemId)
                ForEach(TerminalTheme.catalog) { theme in
                    ThemeRow(theme: theme, name: theme.name, isSelected: selectedThemeId == theme.id) {
                        pick(theme.id)
                    }
                    .id(theme.id)
                }
            }
            .padding(.horizontal, NK.space.md)
            .padding(.bottom, NK.space.md)
        }
        // The theme in use is in view when the page opens, as in Termius.
        .onAppear { proxy.scrollTo(selectedThemeId, anchor: .center) }
        // Another tab, or a host with its own theme, brings its theme into view too.
        .onChange(of: selectedThemeId) { _, id in
            withAnimation { proxy.scrollTo(id, anchor: .center) }
        }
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
    var isSystem = false
    let action: () -> Void
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: NK.space.md) {
                if isSystem { SystemThemeSwatch() } else { ThemeSwatch(theme: theme) }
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

/// Match System: the dark theme at the left and the light one at the right, so that it does
/// not look like either of them.
struct SystemThemeSwatch: View {
    var body: some View {
        ZStack {
            ThemeSwatch(theme: .system(dark: true))
            ThemeSwatch(theme: .system(dark: false))
                .mask(HStack(spacing: 0) { SwiftUI.Color.clear; SwiftUI.Color.black })
        }
        .accessibilityHidden(true)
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

/// One of the panel's pages in its header: the open one in the theme's accent, as the active
/// tab is, and the others lit under the pointer.
private struct PanelPageButton: View {
    let page: TerminalPanelPage
    let selected: Bool
    let action: () -> Void
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: page.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? chrome.activeTabText : (hovering ? chrome.text : chrome.secondaryText))
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: NK.radius.md)
                        .fill(selected ? chrome.activeTab : (hovering ? chrome.surface : .clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(page.title)
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

