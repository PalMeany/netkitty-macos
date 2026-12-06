import SwiftUI

/// Vaults → Snippets: cards by package, and the snippet's inspector with targets to run on.
struct SnippetsScreen: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @AppStorage(VaultViewSection.snippets.layoutKey) private var layout: VaultLayout = .grid
    @AppStorage(VaultViewSection.snippets.sortKey) private var sort: HostSort = .nameAscending
    @State private var tagFilter: Set<String> = []
    @State private var editing: SnippetRecord?
    /// The id a new snippet open in the inspector was saved as, so that it keeps its inspector.
    @State private var savedDraftId: String?

    /// `editing` opens with that snippet in the inspector.
    init(editing: SnippetRecord? = nil) {
        _editing = State(initialValue: editing)
    }

    private var groups: [(package: String?, snippets: [SnippetRecord])] {
        let matching = SnippetText.filter(app.vault.snippets, query: search)
        return SnippetText.grouped(VaultListing.tagged(matching, with: tagFilter, tags: \.tags), sort: sort)
    }

    private var draft: SnippetRecord? {
        guard let editing, editing.id == nil else { return nil }
        return editing
    }

    private var draftCard: some View {
        VaultItemView(
            layout: layout, title: "Set a Label or Script…", subtitle: "", isSelected: true,
            showsEdit: false, isPlaceholder: true, onEdit: {}
        ) { SymbolBadge(symbol: "curlybraces", color: NK.Palette.group) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                if app.vault.snippets.isEmpty && editing == nil {
                    NKEmptyState(
                        symbol: "curlybraces", title: "Create snippets from your commands",
                        message: "Keep the commands you use most, then paste or run them from a terminal’s side panel (⌘.) or on several hosts at once."
                    ) {
                        Button("New Snippet") { editing = .draft() }
                            .buttonStyle(NKPrimaryButtonStyle())
                    }
                } else {
                    NKScrollView {
                        VStack(alignment: .leading, spacing: NK.space.md) {
                            // The new snippet's card goes into its package's section, as Termius
                            // shows it while the inspector fills it; a package of its own only when
                            // no snippet is in that package yet.
                            if let draft, !groups.contains(where: { $0.package == draft.package }) {
                                GridSectionTitle(title: draft.package ?? "Snippets")
                                VaultItemsGrid(layout: layout) {
                                    draftCard
                                }
                            }
                            ForEach(groups, id: \.package) { group in
                                GridSectionTitle(title: group.package ?? "Snippets")
                                VaultItemsGrid(layout: layout) {
                                    if let draft, draft.package == group.package { draftCard }
                                    ForEach(group.snippets, id: \.itemId) { snippet in
                                        card(snippet)
                                    }
                                }
                            }
                            if groups.isEmpty && draft == nil {
                                NKEmptyState(
                                    symbol: "magnifyingglass", title: "No snippets match",
                                    message: tagFilter.isEmpty ? "Try another name, script, package or tag." : "Try another search, or clear the tag filter.")
                                    .frame(maxWidth: .infinity, minHeight: 360)
                            }
                        }
                        .padding(NK.space.xl)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let editing {
                Divider().overlay(NK.Palette.subtleBorder)
                SnippetInspector(
                    record: editing, onOpen: { self.editing = $0 },
                    onSaved: { saved in
                        // The saved snippet's card takes the place of the draft's.
                        savedDraftId = saved.id
                        self.editing = saved
                    }
                ) { self.editing = nil }
                    .id(editing.id == nil || editing.id == savedDraftId ? "new" : editing.id!)
                    .transition(.move(edge: .trailing))
            }
        }
        .background(NK.Palette.app)
        .animation(.easeOut(duration: NK.T.Motion.panel), value: editing?.id)
        .onChange(of: editing?.id) { _, id in
            if id != savedDraftId { savedDraftId = nil }
        }
    }

    private var toolbar: some View {
        HStack(spacing: NK.space.sm) {
            NKSplitButton(title: "New snippet", identifier: "newSnippetButton") {
                editing = .draft()
            } menu: {
                Button("New Snippet") { editing = .draft() }
                let packages = SnippetText.packages(app.vault.snippets)
                if !packages.isEmpty {
                    Divider()
                    ForEach(packages, id: \.self) { name in
                        Button("New Snippet in \(name)") {
                            var draft = SnippetRecord.draft()
                            draft.package = name
                            editing = draft
                        }
                    }
                }
            }
            Spacer()
            NKSearchField(text: $search, prompt: "Search snippets", focus: $searchFocused)
                .focusesOnFind($searchFocused)
                .frame(maxWidth: 260)
            VaultViewControls(
                layout: $layout, sort: $sort,
                tags: VaultListing.allTags(app.vault.snippets, tags: \.tags), tagFilter: $tagFilter,
                identifier: "snippets")
        }
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, NK.space.md)
        .background(NK.Palette.sidebar)
        .overlay(alignment: .bottom) { Divider().overlay(NK.Palette.subtleBorder) }
    }

    private func card(_ snippet: SnippetRecord) -> some View {
        VaultItemView(
            layout: layout, title: SnippetText.title(snippet),
            subtitle: SnippetText.preview(snippet.script, limit: 60),
            detail: snippet.tags.joined(separator: ", "),
            isSelected: editing?.id != nil && editing?.id == snippet.id,
            locked: snippet.readOnly, onEdit: { editing = snippet }
        ) {
            SymbolBadge(symbol: "curlybraces", color: NK.Palette.group)
        }
        .onTapGesture { editing = snippet }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editing = snippet }
            Button("Duplicate", systemImage: "plus.square.on.square") {
                var copy = snippet
                copy.id = nil
                copy.label = snippet.label.isEmpty ? "" : "\(snippet.label) copy"
                _ = try? app.vault.save(copy)
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                if editing?.id == snippet.id { editing = nil }
                try? app.vault.delete(snippet.itemId)
            }
            .disabled(snippet.readOnly)
        }
    }
}

/// A snippet's details: name, package, script and tags, saved as you type, and the hosts
/// to run it on.
struct SnippetInspector: View {
    /// Opens another snippet in the inspector, as Duplicate does with its copy.
    var onOpen: (SnippetRecord) -> Void = { _ in }
    /// Called when a new snippet is first written.
    var onSaved: (SnippetRecord) -> Void = { _ in }
    let onClose: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(SessionManager.self) private var sessions
    @State private var record: SnippetRecord
    @State private var package: String
    @State private var targets: [String] = []
    @State private var error: String?
    @State private var pendingSave: Task<Void, Never>?

    init(
        record: SnippetRecord, onOpen: @escaping (SnippetRecord) -> Void = { _ in },
        onSaved: @escaping (SnippetRecord) -> Void = { _ in }, onClose: @escaping () -> Void
    ) {
        self.onOpen = onOpen
        self.onSaved = onSaved
        self.onClose = onClose
        _record = State(initialValue: record)
        _package = State(initialValue: record.package ?? "")
        _targets = State(initialValue: record.targetHostIds)
    }

    /// The saved targets whose hosts are still in the vault, in order.
    private var liveTargets: [String] { SnippetText.liveTargets(targets, in: app.vault.hosts) }

    private var hasScript: Bool { !record.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        InspectorPanel(title: record.id == nil ? "New Snippet" : "Snippet", onClose: close, showsMenu: record.id != nil) {
            Button("Duplicate", action: duplicate)
            .disabled(record.id == nil)
            Divider()
            Button("Delete Snippet", role: .destructive) { remove() }
                .disabled(record.id == nil || record.readOnly)
        } content: {
            InspectorSection {
                FilledLabel(title: "Action description", filled: !record.label.isEmpty) {
                    NKField(prompt: "Action description", text: $record.label, identifier: "snippetLabel")
                }
                GenerateSnippetButton(description: record.label) { record.script = $0 }
                    .buttonStyle(NKChipButtonStyle())
                HStack(alignment: .bottom, spacing: NK.space.xs) {
                    FilledLabel(title: "Package", filled: !package.isEmpty) {
                        NKField(symbol: "shippingbox", prompt: "Add a Package", text: $package, identifier: "snippetPackage")
                    }
                    let packages = SnippetText.packages(app.vault.snippets)
                    if !packages.isEmpty {
                        Menu {
                            ForEach(packages, id: \.self) { name in
                                Button(name) { package = name }
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(NK.Palette.secondaryText)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .frame(width: NK.size.field, height: NK.size.field)
                        .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
                        .help("Existing packages")
                    }
                }
                FilledLabel(title: "Script", filled: !record.script.isEmpty) {
                ZStack(alignment: .topLeading) {
                    if record.script.isEmpty {
                        Text("Script *")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(NK.Palette.tertiaryText)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 8)
                    }
                    TextEditor(text: $record.script)
                        .font(.system(size: 13, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .accessibilityLabel("Script")
                        .accessibilityIdentifier("snippetScript")
                }
                .frame(minHeight: 140)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
                }
                NKTagField(tags: $record.tags)
            }
            InspectorSection(title: "Targets for execution") {
                Text("Pick hosts and run the snippet on each, in a tab of its own.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                ForEach(liveTargets, id: \.self) { id in
                    if let host = app.vault.host(id) {
                        HStack(spacing: NK.space.sm) {
                            OSBadge(hostLabel: host.label, tags: host.tags, size: 24)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(verbatim: host.label).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
                                Text(verbatim: host.address).font(NK.Fonts.caption).foregroundStyle(NK.Palette.secondaryText)
                            }
                            Spacer()
                            Button {
                                targets = liveTargets.filter { $0 != id }
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(NKIconButtonStyle())
                            .help("Remove")
                        }
                    }
                }
                Menu {
                    ForEach(app.vault.hosts.filter { !liveTargets.contains($0.itemId) }, id: \.itemId) { host in
                        Button(host.label) { targets = liveTargets + [host.itemId] }
                    }
                } label: {
                    // A field, as Termius draws the host picker of a snippet's targets.
                    HStack(spacing: NK.space.sm) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 12))
                            .foregroundStyle(NK.Palette.tertiaryText)
                            .frame(width: 16)
                        Text("Add a host")
                            .font(NK.Fonts.body)
                            .foregroundStyle(NK.Palette.tertiaryText)
                        Spacer()
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(NK.Palette.accent)
                    }
                    .padding(.horizontal, NK.space.sm)
                    .frame(height: NK.size.field)
                    .background(RoundedRectangle(cornerRadius: NK.radius.md).strokeBorder(NK.Palette.border))
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(maxWidth: .infinity)
                .disabled(app.vault.hosts.count == liveTargets.count)
                .accessibilityIdentifier("snippetAddTarget")
            }
            FormError(message: error)
        } footer: {
            let count = liveTargets.count
            Button(count > 1 ? "Run on \(count) hosts" : "Run") { run() }
                .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
                .disabled(count == 0 || !hasScript)
                .accessibilityIdentifier("runSnippet")
        }
        .onChange(of: record.label) { _, _ in scheduleSave() }
        .onChange(of: record.script) { _, _ in scheduleSave() }
        .onChange(of: record.tags) { _, _ in scheduleSave() }
        .onChange(of: package) { _, _ in scheduleSave() }
        .onChange(of: targets) { _, _ in scheduleSave() }
        .onDisappear { pendingSave?.cancel(); saveNow() }
    }

    /// A copy with everything typed so far, package included, opened for editing.
    private func duplicate() {
        pendingSave?.cancel()
        saveNow()
        var copy = record
        copy.id = nil
        copy.package = package
        copy.targetHostIds = liveTargets
        copy.label = record.label.isEmpty ? "" : "\(record.label) copy"
        do {
            let id = try app.vault.save(copy)
            if let saved = app.vault.snippet(id) { onOpen(saved) }
        } catch {
            self.error = error.displayMessage
        }
    }

    private func scheduleSave() {
        guard !record.readOnly else { return }
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    /// A snippet with no script is not worth keeping, so a blank draft is never saved.
    private func saveNow() {
        guard !record.readOnly, hasScript else { return }
        var snippet = record
        snippet.label = snippet.label.trimmingCharacters(in: .whitespaces)
        snippet.package = package
        snippet.targetHostIds = liveTargets
        if let existing = app.vault.snippets.first(where: { $0.id == snippet.id }), existing == snippet { return }
        do {
            snippet.id = try app.vault.save(snippet)
            if record.id == nil {
                record.id = snippet.id
                onSaved(snippet)
            }
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }

    private func run() {
        pendingSave?.cancel()
        saveNow()
        sessions.run(record.script, on: liveTargets)
    }

    private func close() {
        pendingSave?.cancel()
        saveNow()
        onClose()
    }

    private func remove() {
        do {
            if let id = record.id { try app.vault.delete(id) }
            pendingSave?.cancel()
            onClose()
        } catch {
            self.error = error.displayMessage
        }
    }
}
