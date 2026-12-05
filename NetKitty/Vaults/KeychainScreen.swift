import AppKit
import UniformTypeIdentifiers
import SwiftUI

/// What the Keychain inspector shows.
enum KeychainItem: Equatable {
    case key(SshKeyRecord)
    case identity(IdentityRecord)
    /// A key being made here, or brought in from a file.
    case newKey(importing: Bool)

    var id: String {
        switch self {
        case .key(let key): "key:" + (key.id ?? "new")
        case .identity(let identity): "identity:" + (identity.id ?? "new")
        case .newKey(let importing): importing ? "key:import" : "key:generate"
        }
    }

    var itemId: String? {
        switch self {
        case .key(let key): key.id
        case .identity(let identity): identity.id
        case .newKey: nil
        }
    }
}

/// Vaults → Keychain: keys and identities as cards, as Termius shows them, and an inspector.
struct KeychainScreen: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @AppStorage(VaultViewSection.keychain.layoutKey) private var layout: VaultLayout = .grid
    @AppStorage(VaultViewSection.keychain.sortKey) private var sort: HostSort = .nameAscending
    @State private var inspected: KeychainItem?
    /// A card whose Delete was picked from its menu, waiting for the answer.
    @State private var deleting: KeychainItem?
    @State private var deleteError: String?

    init(inspected: KeychainItem? = nil) {
        _inspected = State(initialValue: inspected)
    }

    private var isNewKey: Bool {
        if case .newKey? = inspected { return true }
        return false
    }

    private var isNewIdentity: Bool {
        if case .identity(let draft)? = inspected { return draft.id == nil }
        return false
    }

    private var keys: [SshKeyRecord] { KeychainListing.keys(app.vault.sshKeys, matching: search, sort: sort) }
    private var identities: [IdentityRecord] {
        KeychainListing.identities(app.vault.identities, matching: search, sort: sort)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                if app.vault.sshKeys.isEmpty && app.vault.identities.isEmpty && inspected == nil {
                    NKEmptyState(
                        symbol: "key", title: "Keep your keys and identities here",
                        message: "Keys are encrypted in your vault and sync to your devices. An identity is a username with a key or a password."
                    ) {
                        HStack {
                            Button("Generate Key") { inspected = .newKey(importing: false) }
                                .buttonStyle(NKPrimaryButtonStyle())
                                .accessibilityIdentifier("emptyGenerateKey")
                            Button("Import Key") { inspected = .newKey(importing: true) }
                                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                                .accessibilityIdentifier("emptyImportKey")
                        }
                    }
                } else {
                    NKScrollView {
                        VStack(alignment: .leading, spacing: NK.space.md) {
                            if !keys.isEmpty || isNewKey {
                                GridSectionTitle(title: "Keys")
                                grid {
                                    if case .newKey(let importing)? = inspected {
                                        VaultItemView(
                                            layout: layout,
                                            title: importing ? "Import a key…" : "Name the new key…", subtitle: "Type ED25519",
                                            isSelected: true, showsEdit: false, isPlaceholder: true, onEdit: {}
                                        ) { SymbolBadge(symbol: "key.fill") }
                                    }
                                    ForEach(keys, id: \.itemId) { keyCard($0) }
                                }
                            }
                            if !identities.isEmpty || isNewIdentity {
                                GridSectionTitle(title: "Identities")
                                grid {
                                    if case .identity(let draft)? = inspected, draft.id == nil {
                                        VaultItemView(
                                            layout: layout, title: "Set a Label…", subtitle: "username",
                                            isSelected: true, showsEdit: false, isPlaceholder: true, onEdit: {}
                                        ) { SymbolBadge(symbol: "person.text.rectangle.fill") }
                                    }
                                    ForEach(identities, id: \.itemId) { identityCard($0) }
                                }
                            }
                            if keys.isEmpty && identities.isEmpty && !isNewKey && !isNewIdentity {
                                NKEmptyState(symbol: "magnifyingglass", title: "Nothing matches", message: "Try another key or identity name, or a username.")
                                    .frame(maxWidth: .infinity, minHeight: 360)
                            }
                        }
                        .padding(NK.space.xl)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let inspected {
                Divider().overlay(NK.Palette.subtleBorder)
                Group {
                    switch inspected {
                    case .key(let key): KeyInspector(record: key) { self.inspected = nil }
                    case .identity(let identity): IdentityInspector(record: identity) { self.inspected = nil }
                    case .newKey(let importing):
                        NewKeyInspector(importing: importing) { saved in
                            self.inspected = saved.map(KeychainItem.key)
                        }
                    }
                }
                .id(inspected.id)
                .transition(.move(edge: .trailing))
            }
        }
        .background(NK.Palette.app)
        .animation(.easeOut(duration: NK.T.Motion.panel), value: inspected?.id)
        .alert(
            deleting.map { if case .identity = $0 { "Delete this identity?" } else { "Delete this key?" } } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("Delete", role: .destructive) { delete(item) }
        } message: { item in
            if case .identity = item {
                Text("Hosts that use it will have no identity until you choose another.")
            } else {
                Text("Servers that trust only this key will stop accepting you.")
            }
        }
        .alert(
            "Could not delete",
            isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(verbatim: deleteError ?? "")
        }
    }

    private func delete(_ item: KeychainItem) {
        guard let id = item.itemId else { return }
        do {
            try app.vault.delete(id)
            if inspected?.itemId == id { inspected = nil }
        } catch {
            deleteError = error.displayMessage
        }
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VaultItemsGrid(layout: layout, content: content)
    }

    private var toolbar: some View {
        HStack(spacing: NK.space.sm) {
            NKSplitButton(title: "New key", identifier: "addKey") {
                inspected = .newKey(importing: false)
            } menu: {
                Button("Generate Key…", systemImage: "wand.and.stars") { inspected = .newKey(importing: false) }
                Button("Import Key…", systemImage: "square.and.arrow.down") { inspected = .newKey(importing: true) }
            }
            Button {
                inspected = .identity(.draft())
            } label: {
                Label("Identity", systemImage: "person.text.rectangle")
            }
            .buttonStyle(NKToolbarButtonStyle())
            .accessibilityIdentifier("addIdentity")
            Spacer()
            NKSearchField(text: $search, prompt: "Search keys and identities", focus: $searchFocused)
                .focusesOnFind($searchFocused)
                .frame(maxWidth: 260)
            VaultViewControls(layout: $layout, sort: $sort, identifier: "keychain")
        }
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, NK.space.md)
        .background(NK.Palette.sidebar)
        .overlay(alignment: .bottom) { Divider().overlay(NK.Palette.subtleBorder) }
    }

    private func keyCard(_ key: SshKeyRecord) -> some View {
        VaultItemView(
            layout: layout, title: key.label, subtitle: KeychainListing.keySubtitle(key),
            detail: KeychainListing.shortFingerprint(key.fingerprintSha256),
            isSelected: inspected?.itemId == key.id, locked: key.readOnly,
            onEdit: { inspected = .key(key) }
        ) {
            SymbolBadge(symbol: "key.fill")
        }
        .onTapGesture { inspected = .key(key) }
        .contextMenu {
            Button("Copy Public Key", systemImage: "doc.on.doc") { copy(key.publicOpenssh) }
            Button("Edit", systemImage: "pencil") { inspected = .key(key) }
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = .key(key) }
                .disabled(key.readOnly)
        }
    }

    private func identityCard(_ identity: IdentityRecord) -> some View {
        VaultItemView(
            layout: layout, title: identity.label,
            subtitle: KeychainListing.identitySubtitle(
                identity, keyLabel: app.vault.sshKey(identity.sshKeyId)?.label),
            detail: KeychainListing.hostCountText(
                KeychainListing.hostCount(using: identity.itemId, in: app.vault)),
            isSelected: inspected?.itemId == identity.id, locked: identity.readOnly,
            onEdit: { inspected = .identity(identity) }
        ) {
            SymbolBadge(symbol: "person.text.rectangle.fill")
        }
        .onTapGesture { inspected = .identity(identity) }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { inspected = .identity(identity) }
            Divider()
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = .identity(identity) }
                .disabled(identity.readOnly)
        }
    }
}

private func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// A key: its name, type and fingerprint, and the public half to copy. The private half is
/// never shown.
struct KeyInspector: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var app
    @State private var record: SshKeyRecord
    @State private var error: String?
    @State private var deleting = false
    @State private var copied = false
    @State private var pendingSave: Task<Void, Never>?

    init(record: SshKeyRecord, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _record = State(initialValue: record)
    }

    var body: some View {
        InspectorPanel(title: "Key", onClose: close) {
            Button("Delete Key", role: .destructive) { deleting = true }
                .disabled(record.readOnly)
        } content: {
            InspectorSection {
                HStack(spacing: NK.space.sm) {
                    SymbolBadge(symbol: "key.fill", size: 34)
                    NKField(prompt: "Label", text: $record.label, identifier: "keyLabel")
                }
                NKDetailRow(
                    title: "Type",
                    value: KeychainListing.keySubtitle(record).replacingOccurrences(of: "Type ", with: ""))
            }
            InspectorSection(title: "Fingerprint") {
                Text(verbatim: record.fingerprintSha256)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(NK.Palette.secondaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            InspectorSection(title: "Public key") {
                Text(verbatim: record.publicOpenssh)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(NK.Palette.secondaryText)
                    .textSelection(.enabled)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Add it to ~/.ssh/authorized_keys on a server to sign in with this key.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.tertiaryText)
            }
            FormError(message: error)
        } footer: {
            Button(copied ? "Copied" : "Copy Public Key") {
                copy(record.publicOpenssh)
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            }
            .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
            .accessibilityIdentifier("copyPublicKey")
        }
        // A new name is kept as it is typed, and when another card is picked.
        .onChange(of: record.label) { _, _ in scheduleSave() }
        .onDisappear { pendingSave?.cancel(); saveLabel() }
        .alert("Delete this key?", isPresented: $deleting) {
            Button("Delete", role: .destructive, action: remove)
        } message: {
            Text("Servers that trust only this key will stop accepting you.")
        }
    }

    private func scheduleSave() {
        guard !record.readOnly else { return }
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            saveLabel()
        }
    }

    /// Saves the name if it changed. False when saving failed.
    @discardableResult
    private func saveLabel() -> Bool {
        let label = record.label.trimmingCharacters(in: .whitespaces)
        guard !record.readOnly, !label.isEmpty, let existing = app.vault.sshKey(record.id), existing.label != label
        else { return true }
        var key = existing
        key.label = label
        do {
            try app.vault.save(key)
            error = nil
            return true
        } catch {
            self.error = error.displayMessage
            return false
        }
    }

    private func close() {
        pendingSave?.cancel()
        if saveLabel() { onClose() }
    }

    private func remove() {
        do {
            pendingSave?.cancel()
            if let id = record.id { try app.vault.delete(id) }
            onClose()
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// An identity: a username with a key or a password. Saved as you type, once it has a name
/// and a username.
struct IdentityInspector: View {
    let onClose: () -> Void
    @Environment(AppModel.self) private var app
    @State private var record: IdentityRecord
    @State private var password: String
    @State private var error: String?
    @State private var deleting = false
    @State private var pendingSave: Task<Void, Never>?

    init(record: IdentityRecord, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _record = State(initialValue: record)
        _password = State(initialValue: record.password ?? "")
    }

    var body: some View {
        InspectorPanel(title: record.id == nil ? "New Identity" : "Identity", onClose: close, showsMenu: record.id != nil) {
            Button("Delete Identity", role: .destructive) { deleting = true }
                .disabled(record.id == nil || record.readOnly)
        } content: {
            InspectorSection {
                FilledLabel(title: "Label", filled: !record.label.isEmpty) {
                    NKField(prompt: "Label", text: $record.label, identifier: "identityLabel")
                }
                FilledLabel(title: "Username", filled: !record.username.isEmpty) {
                    NKField(symbol: "person", prompt: "Username", text: $record.username, identifier: "identityUsername")
                }
                NKField(symbol: "lock", prompt: "Password, or leave it to be asked", text: $password,
                        secure: true, identifier: "identityPassword")
                NKPickerField(
                    symbol: "key", prompt: "SSH key", selection: $record.sshKeyId,
                    options: app.vault.sshKeys.map { ($0.itemId, $0.label) })
            }
            if let id = record.id {
                let count = KeychainListing.hostCount(using: id, in: app.vault)
                Text(count == 0 ? "No host uses this identity yet." : "\(count) \(count == 1 ? "host uses" : "hosts use") this identity.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Anything you leave out, NetKitty asks for when connecting.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            FormError(message: error)
        } footer: {
            EmptyView()
        }
        .onChange(of: record.label) { _, _ in scheduleSave() }
        .onChange(of: record.username) { _, _ in scheduleSave() }
        .onChange(of: record.sshKeyId) { _, _ in scheduleSave() }
        .onChange(of: password) { _, _ in scheduleSave() }
        .onDisappear { pendingSave?.cancel(); saveNow() }
        .alert("Delete this identity?", isPresented: $deleting) {
            Button("Delete", role: .destructive, action: remove)
        } message: {
            Text("Hosts that use it will have no identity until you choose another.")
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

    private func saveNow() {
        var identity = record
        identity.label = identity.label.trimmingCharacters(in: .whitespaces)
        identity.username = identity.username.trimmingCharacters(in: .whitespaces)
        identity.password = password.isEmpty ? nil : password
        guard !record.readOnly, !identity.label.isEmpty, !identity.username.isEmpty else { return }
        if let existing = app.vault.identity(identity.id), existing == identity { return }
        do {
            identity.id = try app.vault.save(identity)
            if record.id == nil { record.id = identity.id }
            error = nil
        } catch {
            self.error = error.displayMessage
        }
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

/// Making a key, or bringing one in, in the inspector rather than a sheet, as Termius does.
/// The private key is read from a file dropped or chosen here, or pasted; it never leaves
/// this view except into the vault.
struct NewKeyInspector: View {
    @State var importing: Bool
    let onDone: (SshKeyRecord?) -> Void
    @Environment(AppModel.self) private var app
    @State private var label = ""
    @State private var privateKey = ""
    @State private var passphrase = ""
    @State private var choosingFile = false
    @State private var dropTarget = false
    @State private var error: String?

    init(importing: Bool, onDone: @escaping (SshKeyRecord?) -> Void) {
        _importing = State(initialValue: importing)
        self.onDone = onDone
    }

    private var facts: SshKeyFacts? {
        guard importing, !privateKey.isEmpty else { return nil }
        return try? inspectSshKey(privateOpenssh: privateKey, passphrase: passphrase.isEmpty ? nil : passphrase)
    }

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespaces).isEmpty && (!importing || facts != nil)
    }

    var body: some View {
        InspectorPanel(title: importing ? "Import Key" : "New Key", onClose: close, showsMenu: false) {
            EmptyView()
        } content: {
            InspectorSection {
                HStack(spacing: 2) {
                    modeButton("Generate", selected: !importing) { importing = false }
                    modeButton("Import", selected: importing) { importing = true }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
                NKField(prompt: "Label", text: $label, identifier: "keyLabel")
                if !importing {
                    Text("NetKitty makes an Ed25519 key. It is encrypted in your vault and syncs to your devices.")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
            }
            if importing {
                InspectorSection(title: "Private key") {
                    ZStack(alignment: .topLeading) {
                        if privateKey.isEmpty {
                            Text("Drop a key file here, or paste the key")
                                .font(NK.Fonts.body)
                                .foregroundStyle(NK.Palette.tertiaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 8)
                        }
                        TextEditor(text: $privateKey)
                            .font(.system(size: 11, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .autocorrectionDisabled()
                            .padding(4)
                            .accessibilityLabel("Private key")
                            .accessibilityIdentifier("keyText")
                    }
                    .frame(height: 130)
                    .background(
                        RoundedRectangle(cornerRadius: NK.radius.md)
                            .strokeBorder(dropTarget ? NK.Palette.accent : NK.Palette.border,
                                          style: StrokeStyle(lineWidth: dropTarget ? 2 : 1, dash: privateKey.isEmpty ? [5, 4] : [])))
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first(where: \.isFileURL) else { return false }
                        read(url)
                        return true
                    } isTargeted: { dropTarget = $0 }
                    Button("Choose File…") { choosingFile = true }
                        .buttonStyle(NKNeutralWideButtonStyle())
                    NKField(symbol: "lock", prompt: "Passphrase, if it has one", text: $passphrase, secure: true)
                    if let facts {
                        Text(verbatim: "\(facts.algorithm)  \(facts.fingerprintSha256)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(NK.Palette.secondaryText)
                            .textSelection(.enabled)
                    } else if !privateKey.isEmpty {
                        Text("Can’t read this key. Check the passphrase.")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.danger)
                    }
                }
            }
            FormError(message: error)
        } footer: {
            Button(importing ? "Import Key" : "Generate Key", action: save)
                .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("saveKey")
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data, .text]) { result in
            if case .success(let url) = result { read(url) }
        }
    }

    private func modeButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(NK.Fonts.body)
                .foregroundStyle(selected ? NK.Palette.onAccent : NK.Palette.text)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: NK.radius.sm).fill(selected ? NK.Palette.accentFill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Key files are small. Anything large is not one, and is not read into memory.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 64 * 1024 {
            error = "That file is too big to be a key."
            return
        }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            privateKey = text
            if label.isEmpty { label = url.lastPathComponent }
            error = nil
        } else {
            error = "That file is not a text key file."
        }
    }

    private func save() {
        let name = label.trimmingCharacters(in: .whitespaces)
        do {
            let id: String
            if importing {
                id = try app.vault.importKey(
                    label: name, privateOpenssh: privateKey, passphrase: passphrase.isEmpty ? nil : passphrase)
            } else {
                id = try app.vault.generateKey(label: name)
            }
            privateKey = ""
            passphrase = ""
            onDone(app.vault.sshKey(id))
        } catch {
            self.error = error.displayMessage
        }
    }

    private func close() {
        privateKey = ""
        passphrase = ""
        onDone(nil)
    }
}
