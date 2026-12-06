import AppKit
import Observation
import SwiftTerm
import SwiftUI

/// Command autocomplete for one terminal pane: reads the command typed at the prompt off the
/// screen, asks `Autocomplete` for ways to go on, and shows them under the cursor.
///
/// Keys reach the shell as they always do. Only Tab, → and Esc are held back, and only while
/// suggestions are on screen; nothing is typed until one is accepted, and accepting types
/// only what comes after the cursor.
@MainActor
@Observable
final class AutocompleteController {
    private(set) var suggestions: [Autocomplete.Suggestion] = []
    var selected = 0
    /// The caret's bottom-left, in the terminal view's top-left coordinates.
    private(set) var anchor: CGPoint = .zero
    private(set) var lineHeight: CGFloat = 16
    /// What the AI is thinking about, while it does.
    private(set) var aiPending = false

    var isVisible: Bool { !suggestions.isEmpty }

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private weak var view: NetKittyTerminalView?
    @ObservationIgnored private weak var model: TerminalSessionModel?
    @ObservationIgnored private let send: ([UInt8]) -> Void
    @ObservationIgnored private var commands = SessionCommands()
    @ObservationIgnored private let listings = PathListingCache()
    @ObservationIgnored private var sftp: SftpSessionProtocol?
    @ObservationIgnored private var openingSftp: Task<SftpSessionProtocol?, Never>?
    @ObservationIgnored private var refreshTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var aiTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var dismissedInput: String?
    @ObservationIgnored private var lastInput: String?
    @ObservationIgnored private var askedForHistory = false
    /// The folder the shell last reported with OSC 7.
    @ObservationIgnored var reportedDirectory: String?

    init(view: NetKittyTerminalView, model: TerminalSessionModel, send: @escaping ([UInt8]) -> Void) {
        self.view = view
        self.model = model
        self.send = send
        Self.register(self, for: view)
    }

    private var settings: AutocompleteSettings? { app?.autocomplete }
    private var isOn: Bool { settings?.enabled == true }

    // MARK: Keys

    /// A key on its way to this pane. Returns true when it was used here and must not reach
    /// the shell.
    func handle(_ event: NSEvent) -> Bool {
        guard isOn, let view, view.hasMarkedText() == false else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if isVisible, modifiers.isEmpty {
            switch event.keyCode {
            case 48, 124:  // Tab, →
                accept(selected)
                return true
            case 53:  // Esc
                dismiss()
                return true
            default:
                break
            }
        }
        if (event.keyCode == 36 || event.keyCode == 76), modifiers.isEmpty || modifiers == .shift {
            // Return: the command on screen is the one that runs. Read before the key lands.
            if let input = currentReading()?.input { commands.record(input) }
            hide()
            dismissedInput = nil
            return false
        }
        if event.keyCode == 53 || (modifiers == .control && event.charactersIgnoringModifiers == "c") {
            hide()
            return false
        }
        scheduleRefresh()
        return false
    }

    /// Types what the suggestion adds, and nothing else.
    func accept(_ index: Int) {
        guard suggestions.indices.contains(index) else { return }
        let insertion = suggestions[index].insertion
        hide()
        guard !insertion.isEmpty, !insertion.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F })
        else { return }
        send(Array(insertion.utf8))
        if let view { view.window?.makeFirstResponder(view) }
        scheduleRefresh()
    }

    func dismiss() {
        dismissedInput = lastInput
        hide()
    }

    private func hide() {
        generation += 1
        aiTask?.cancel()
        aiPending = false
        if !suggestions.isEmpty { suggestions = [] }
        selected = 0
    }

    // MARK: Reading the screen

    /// After a key, the shell's echo may take a while: look again a few times.
    private func scheduleRefresh() {
        refreshTasks.forEach { $0.cancel() }
        refreshTasks = [40, 160, 450, 1000].map { delay in
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    /// The prompt and the command on the cursor's line, as drawn.
    private func currentReading() -> PromptLine.Reading? {
        guard let view, let snapshot = view.terminalContentSnapshot(region: .viewport),
            !snapshot.inputState.isAlternateBuffer,
            let index = snapshot.rows.firstIndex(where: { $0.absoluteRow == snapshot.cursorRow })
        else { return nil }
        let row = snapshot.rows[index]
        let column = min(max(0, snapshot.cursorColumn), row.cells.count)
        var before = Self.text(row.cells[..<column])
        let after = Self.text(row.cells[column...])
        // A long command wraps onto the next rows: take the rows it started on too.
        var current = index
        var joined = 0
        while snapshot.rows[current].isWrapped, current > 0, joined < 4 {
            current -= 1
            joined += 1
            before = Self.text(snapshot.rows[current].cells[...]) + before
        }
        return PromptLine.read(beforeCursor: before, afterCursor: after)
    }

    private static func text(_ cells: ArraySlice<TerminalCellSnapshot>) -> String {
        cells.map { cell in
            cell.width == 0 ? "" : (cell.text.isEmpty || cell.text == "\u{0}" ? " " : cell.text)
        }.joined()
    }

    private func refresh() {
        guard isOn, let view, let model, model.isLive, view.isOnScreen,
            view.window?.firstResponder === view,
            let reading = currentReading(),
            !reading.input.trimmingCharacters(in: .whitespaces).isEmpty
        else {
            lastInput = nil
            return hide()
        }
        if reading.input == lastInput, isVisible || aiPending { return }
        lastInput = reading.input
        guard reading.input != dismissedInput else { return hide() }
        dismissedInput = nil
        loadHistoryIfWanted()
        generation += 1
        let current = generation
        let caret = view.caretFrame
        Task { [weak self] in
            guard let self else { return }
            let found = await self.suggestions(for: reading)
            guard current == self.generation else { return }
            self.show(found, caret: caret, in: view)
            self.askAI(reading, have: found, generation: current, caret: caret)
        }
    }

    private func show(_ found: [Autocomplete.Suggestion], caret: CGRect, in view: NSView) {
        // SwiftTerm's view is not flipped: the caret's minY is its bottom edge.
        anchor = CGPoint(x: caret.minX, y: view.bounds.height - caret.minY)
        lineHeight = max(caret.height, 10)
        suggestions = found
        selected = min(selected, max(0, found.count - 1))
    }

    private func suggestions(for reading: PromptLine.Reading) async -> [Autocomplete.Suggestion] {
        let history = hostHistory()
        var found = Autocomplete.commandSuggestions(input: reading.input, session: commands.commands, history: history)
        if let request = Autocomplete.pathRequest(input: reading.input) {
            let paths = await pathSuggestions(request, prompt: reading.prompt)
            found = Array((paths + found).prefix(Autocomplete.limit))
        }
        return found
    }

    // MARK: Sources

    private func hostHistory() -> [String] {
        guard let app, let model, !model.isLocal,
            case .loaded(let loaded)? = app.hostHistory.state(for: model.hostId)
        else { return [] }
        return loaded.entries.map(\.command)
    }

    /// The host's history files, read once over SFTP when Settings allows it.
    private func loadHistoryIfWanted() {
        guard !askedForHistory, settings?.useServerHistory == true, let app, let model, !model.isLocal,
            app.hostHistory.state(for: model.hostId) == nil, let ssh = model.connection?.ssh
        else { return }
        askedForHistory = true
        app.hostHistory.load(hostId: model.hostId) { try await ssh.openSftp(cancel: CancelHandle()) }
    }

    private func pathSuggestions(_ request: Autocomplete.PathRequest, prompt: String) async -> [Autocomplete.Suggestion] {
        guard let model, !model.isLocal, let sftp = await openSftp() else { return [] }
        do {
            let home = try await listings.home { try await sftp.canonicalize(path: ".") }
            let cwd = reportedDirectory ?? PromptLine.directory(inPrompt: prompt)
            guard let folder = Autocomplete.resolve(request, cwd: cwd, home: home) else { return [] }
            let entries = try await listings.entries(in: folder) { try await sftp.list(path: $0) }
            return Autocomplete.pathSuggestions(entries, request: request)
        } catch {
            // The channel may have gone with a reconnect: open a new one next time.
            self.sftp = nil
            listings.clear()
            return []
        }
    }

    private func openSftp() async -> SftpSessionProtocol? {
        if let sftp { return sftp }
        if let openingSftp { return await openingSftp.value }
        guard let ssh = model?.connection?.ssh else { return nil }
        let task = Task<SftpSessionProtocol?, Never> { try? await ssh.openSftp(cancel: CancelHandle()) }
        openingSftp = task
        let opened = await task.value
        openingSftp = nil
        sftp = opened
        return opened
    }

    // MARK: AI

    /// After a pause, the AI model may add one suggestion, when Settings → AI asks for it.
    /// It gets the line typed so far and the host's system, nothing else.
    private func askAI(_ reading: PromptLine.Reading, have found: [Autocomplete.Suggestion], generation current: Int, caret: CGRect) {
        aiTask?.cancel()
        guard settings?.useAI == true, let ai = app?.ai, ai.isConfigured, reading.input.count >= 3, let model
        else { return }
        let os = model.isLocal
            ? HostOS.macos.rawValue
            : app?.vault.host(model.hostId).map { HostOS.guess(label: $0.label, tags: $0.tags).rawValue }
        aiTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled, current == self.generation else { return }
            self.aiPending = true
            let completion = await ai.completion(for: reading.input, os: os)
            guard !Task.isCancelled, current == self.generation else { return }
            self.aiPending = false
            guard let completion, let suggestion = AIPrompts.suggestion(for: reading.input, completion: completion),
                !found.contains(where: { $0.text == suggestion.text }), let view = self.view
            else { return }
            self.show(Array((found + [suggestion]).prefix(Autocomplete.limit + 1)), caret: caret, in: view)
        }
    }

    #if DEBUG
        /// For the offscreen screen renderer only.
        func setForRendering(_ found: [Autocomplete.Suggestion], anchor: CGPoint, aiPending: Bool = false) {
            suggestions = found
            self.anchor = anchor
            self.aiPending = aiPending
        }
    #endif

    // MARK: Lifetime

    func close() {
        hide()
        refreshTasks.forEach { $0.cancel() }
        if let view { Self.controllers[ObjectIdentifier(view)] = nil }
        let sftp = self.sftp
        self.sftp = nil
        Task { try? await sftp?.close() }
    }

    // MARK: The key monitor, one for the app

    private final class WeakController {
        weak var value: AutocompleteController?
        init(_ value: AutocompleteController) { self.value = value }
    }

    private static var controllers: [ObjectIdentifier: WeakController] = [:]
    private static var monitor: Any?

    private static func register(_ controller: AutocompleteController, for view: NetKittyTerminalView) {
        controllers = controllers.filter { $0.value.value != nil }
        controllers[ObjectIdentifier(view)] = WeakController(controller)
        guard monitor == nil else { return }
        // Local monitors run on the main thread, before the key reaches the view.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let key = event
            let used = MainActor.assumeIsolated {
                guard let view = key.window?.firstResponder as? NetKittyTerminalView,
                    let controller = controllers[ObjectIdentifier(view)]?.value
                else { return false }
                return controller.handle(key)
            }
            return used ? nil : event
        }
    }
}

/// The suggestions under the cursor, in the terminal theme's colors.
struct AutocompleteOverlay: View {
    let controller: AutocompleteController
    @Environment(\.chrome) private var chrome

    private let width: CGFloat = 380
    private let rowHeight: CGFloat = 26

    var body: some View {
        GeometryReader { geometry in
            if controller.isVisible || controller.aiPending {
                let height = CGFloat(controller.suggestions.count) * rowHeight + 30
                let x = min(max(4, controller.anchor.x - 8), max(4, geometry.size.width - width - 8))
                let below = controller.anchor.y + 4
                let y = below + height < geometry.size.height
                    ? below : max(4, controller.anchor.y - controller.lineHeight - height - 4)
                list
                    .frame(width: width)
                    .offset(x: x, y: y)
            }
        }
        .allowsHitTesting(controller.isVisible)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(controller.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                row(suggestion, index: index)
            }
            HStack(spacing: NK.space.sm) {
                if controller.aiPending {
                    ProgressView().controlSize(.mini)
                    Text("Asking AI…")
                }
                Spacer(minLength: 0)
                Text("Tab to accept · Esc to close")
            }
            .font(NK.Fonts.micro)
            .foregroundStyle(chrome.secondaryText)
            .padding(.horizontal, NK.space.sm)
            .frame(height: 22)
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(chrome.background))
        .overlay(RoundedRectangle(cornerRadius: NK.radius.lg).strokeBorder(chrome.selected))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
        .accessibilityIdentifier("autocomplete")
    }

    private func row(_ suggestion: Autocomplete.Suggestion, index: Int) -> some View {
        let isSelected = index == controller.selected
        let typed = String(suggestion.text.dropLast(min(suggestion.text.count, Autocomplete.unescape(suggestion.insertion).count)))
        return Button {
            controller.accept(index)
        } label: {
            HStack(spacing: NK.space.sm) {
                Image(systemName: Self.symbol(suggestion.source))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(suggestion.source == .ai ? chrome.accent : chrome.secondaryText)
                    .frame(width: 16)
                (Text(verbatim: typed).foregroundColor(chrome.secondaryText)
                    + Text(verbatim: String(suggestion.text.dropFirst(typed.count))).foregroundColor(chrome.text))
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
                if isSelected {
                    Text("Tab").font(NK.Fonts.micro).foregroundStyle(chrome.secondaryText)
                }
            }
            .padding(.horizontal, NK.space.sm)
            .frame(height: rowHeight)
            .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(isSelected ? chrome.surface : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { if $0 { controller.selected = index } }
        .accessibilityLabel(suggestion.text)
    }

    private static func symbol(_ source: Autocomplete.Suggestion.Source) -> String {
        switch source {
        case .session: "arrow.uturn.backward"
        case .history: "clock"
        case .path(let isDirectory): isDirectory ? "folder" : "doc"
        case .ai: "sparkles"
        }
    }
}

/// Settings → Terminal → Autocomplete.
struct AutocompleteSettingsCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.autocomplete
        SettingsCard(
            title: "Autocomplete",
            footer: "Suggestions come from what you ran in this tab, the server’s shell history and the "
                + "files in the folder you are typing. What you type is read back from the screen, so "
                + "a password typed at a silent prompt is never seen."
        ) {
            SettingsRow(
                title: "Suggest commands and paths",
                detail: "Shows suggestions under the cursor at a shell prompt. Tab or → accepts, Esc closes."
            ) {
                Toggle("", isOn: $settings.enabled).toggleStyle(.switch).labelsHidden()
                    .tint(NK.Palette.accentFill).accessibilityIdentifier("autocomplete")
            }
            SettingsRow(
                title: "Use the server’s shell history",
                detail: "Reads ~/.bash_history and ~/.zsh_history from a host once, over SFTP, and keeps them in memory until NetKitty locks."
            ) {
                Toggle("", isOn: $settings.useServerHistory).toggleStyle(.switch).labelsHidden()
                    .tint(NK.Palette.accentFill).accessibilityIdentifier("autocompleteServerHistory")
            }
            .disabled(!settings.enabled)
        }
    }
}
