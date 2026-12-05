import AppKit
import SwiftUI

/// What the Keychain inspector shows.
enum KeychainItem: Equatable {
    case key(SshKeyRecord)
    case identity(IdentityRecord)

    var id: String {
        switch self {
        case .key(let key): "key:" + (key.id ?? "new")
        case .identity(let identity): "identity:" + (identity.id ?? "new")
        }
    }

    var itemId: String? {
        switch self {
        case .key(let key): key.id
        case .identity(let identity): identity.id
        }
    }
}

/// Vaults → Keychain: keys and identities as cards, as Termius shows them, and an inspector.
struct KeychainScreen: View {
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var inspected: KeychainItem?
    @State private var generating = false
    @State private var importing = false

    private var keys: [SshKeyRecord] { KeychainListing.keys(app.vault.sshKeys, matching: search) }
    private var identities: [IdentityRecord] {
        KeychainListing.identities(app.vault.identities, matching: search)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                toolbar
                if app.vault.sshKeys.isEmpty && app.vault.identities.isEmpty {
                    NKEmptyState(
                        symbol: "key", title: "Keep your keys and identities here",
                        message: "Keys are encrypted in your vault and sync to your devices. An identity is a username with a key or a password."
                    ) {
                        HStack {
                            Button("Generate Key") { generating = true }
                                .buttonStyle(NKPrimaryButtonStyle())
                            Button("Import Key") { importing = true }
                                .buttonStyle(NKToolbarButtonStyle(prominent: true))
                        }
                    }
                } else {
                    NKScrollView {
                        VStack(alignment: .leading, spacing: NK.space.md) {
                            if !keys.isEmpty {
                                GridSectionTitle(title: "Keys")
                                grid {
                                    ForEach(keys, id: \.itemId) { keyCard($0) }
                                }
                            }
                            if !identities.isEmpty {
                                GridSectionTitle(title: "Identities")
                                grid {
                                    ForEach(identities, id: \.itemId) { identityCard($0) }
                                }
                            }
                            if keys.isEmpty && identities.isEmpty {
                                Text("Nothing matches.")
                                    .font(NK.Fonts.body)
                                    .foregroundStyle(NK.Palette.secondaryText)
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
                    }
                }
                .id(inspected.id)
                .transition(.move(edge: .trailing))
            }
        }
        .background(NK.Palette.app)
        .animation(.easeOut(duration: NK.T.Motion.panel), value: inspected?.id)
        .sheet(isPresented: $generating) { GenerateKeySheet() }
        .sheet(isPresented: $importing) { ImportKeySheet() }
    }

    private func grid<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: NK.size.cardMinWidth), spacing: NK.space.md)],
            spacing: NK.space.md, content: content)
    }

    private var toolbar: some View {
        HStack(spacing: NK.space.sm) {
            Menu {
                Button("Generate Key…", systemImage: "wand.and.stars") { generating = true }
                Button("Import Key…", systemImage: "square.and.arrow.down") { importing = true }
            } label: {
                Label("New key", systemImage: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(NKToolbarButtonStyle(prominent: true))
            .fixedSize()
            .accessibilityIdentifier("addKey")
            Button {
                inspected = .identity(.draft())
            } label: {
                Label("Identity", systemImage: "person.text.rectangle")
            }
            .buttonStyle(NKToolbarButtonStyle())
            .accessibilityIdentifier("addIdentity")
            Spacer()
            NKSearchField(text: $search, prompt: "Search keys and identities")
                .frame(maxWidth: 260)
        }
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, NK.space.md)
        .background(NK.Palette.sidebar)
        .overlay(alignment: .bottom) { Divider().overlay(NK.Palette.subtleBorder) }
    }

    private func keyCard(_ key: SshKeyRecord) -> some View {
        VaultCard(
            title: key.label, subtitle: KeychainListing.keySubtitle(key),
            isSelected: inspected?.itemId == key.id, locked: key.readOnly,
            onEdit: { inspected = .key(key) }
        ) {
            SymbolBadge(symbol: "key.fill")
        }
        .onTapGesture { inspected = .key(key) }
        .contextMenu {
            Button("Copy Public Key", systemImage: "doc.on.doc") { copy(key.publicOpenssh) }
            Button("Edit", systemImage: "pencil") { inspected = .key(key) }
        }
    }

    private func identityCard(_ identity: IdentityRecord) -> some View {
        VaultCard(
            title: identity.label,
            subtitle: KeychainListing.identitySubtitle(
                identity, keyLabel: app.vault.sshKey(identity.sshKeyId)?.label),
            isSelected: inspected?.itemId == identity.id, locked: identity.readOnly,
            onEdit: { inspected = .identity(identity) }
        ) {
            SymbolBadge(symbol: "person.text.rectangle.fill")
        }
        .onTapGesture { inspected = .identity(identity) }
        .contextMenu {
            Button("Edit", systemImage: "pencil") { inspected = .identity(identity) }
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
                LabeledContent("Type") {
                    Text(verbatim: KeychainListing.keySubtitle(record).replacingOccurrences(of: "Type ", with: ""))
                }
                .font(NK.Fonts.body)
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
            }
            .buttonStyle(NKPrimaryButtonStyle(fullWidth: true))
            .accessibilityIdentifier("copyPublicKey")
        }
        .alert("Delete this key?", isPresented: $deleting) {
            Button("Delete", role: .destructive, action: remove)
        } message: {
            Text("Servers that trust only this key will stop accepting you.")
        }
    }

    private func close() {
        let label = record.label.trimmingCharacters(in: .whitespaces)
        if !record.readOnly, !label.isEmpty, let existing = app.vault.sshKey(record.id), existing.label != label {
            var key = existing
            key.label = label
            do {
                try app.vault.save(key)
            } catch {
                self.error = error.displayMessage
                return
            }
        }
        onClose()
    }

    private func remove() {
        do {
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
        InspectorPanel(title: record.id == nil ? "New Identity" : "Identity", onClose: close) {
            Button("Delete Identity", role: .destructive) { deleting = true }
                .disabled(record.id == nil || record.readOnly)
        } content: {
            InspectorSection {
                NKField(prompt: "Label", text: $record.label, identifier: "identityLabel")
                NKField(symbol: "person", prompt: "Username", text: $record.username, identifier: "identityUsername")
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
