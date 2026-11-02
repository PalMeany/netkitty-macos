import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct IdentityEdit: Identifiable {
    let id = UUID()
    let record: IdentityRecord
}

struct IdentitiesView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: Set<String> = []
    @State private var editing: IdentityEdit?
    @State private var deleting: IdentityRecord?
    @State private var error: String?

    private func credentials(_ identity: IdentityRecord) -> String {
        var parts: [String] = []
        if let key = app.vault.sshKey(identity.sshKeyId) { parts.append(key.label) }
        if identity.password != nil { parts.append("Saved password") }
        return parts.isEmpty ? "Asks when connecting" : parts.joined(separator: ", ")
    }

    var body: some View {
        Table(app.vault.identities.map(ItemRow.init), selection: $selection) {
            TableColumn("Name") { (row: ItemRow<IdentityRecord>) in let identity = row.value; Text(verbatim: identity.label) }
            TableColumn("Username") { (row: ItemRow<IdentityRecord>) in let identity = row.value;
                Text(verbatim: identity.username).foregroundStyle(.secondary)
            }
            TableColumn("Credentials") { (row: ItemRow<IdentityRecord>) in let identity = row.value;
                Text(verbatim: credentials(identity)).foregroundStyle(.secondary)
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let identity = ids.first.flatMap(app.vault.identity) {
                Button("Edit…") { editing = IdentityEdit(record: identity) }
                    .disabled(identity.readOnly)
                Button("Delete…", role: .destructive) { deleting = identity }
            }
        } primaryAction: { ids in
            if let identity = ids.first.flatMap(app.vault.identity), !identity.readOnly {
                editing = IdentityEdit(record: identity)
            }
        }
        .overlay {
            if app.vault.identities.isEmpty {
                ContentUnavailableView {
                    Label("No identities yet", systemImage: "person.crop.circle")
                } description: {
                    Text("An identity is a username, with an SSH key or password if you save one.")
                } actions: {
                    Button("Add Identity") { editing = IdentityEdit(record: .draft()) }
                }
            }
        }
        .navigationTitle("Identities")
        .toolbar {
            Button {
                editing = IdentityEdit(record: .draft())
            } label: {
                Label("Add Identity", systemImage: "plus")
            }
            .accessibilityIdentifier("addIdentity")
        }
        .safeAreaInset(edge: .bottom) {
            if error != nil { FormError(message: error).padding(8) }
        }
        .sheet(item: $editing) { IdentityEditor(record: $0.record) }
        .alert(
            "Delete this identity?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { identity in
            Button("Delete", role: .destructive) {
                do {
                    try app.vault.delete(identity.itemId)
                    error = nil
                } catch {
                    self.error = error.displayMessage
                }
            }
        } message: { _ in
            Text("Hosts that use it will have no identity until you choose another.")
        }
    }
}

struct IdentityEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var record: IdentityRecord
    @State private var password: String
    @State private var error: String?
    var onSaved: ((String) -> Void)?

    init(record: IdentityRecord, onSaved: ((String) -> Void)? = nil) {
        _record = State(initialValue: record)
        _password = State(initialValue: record.password ?? "")
        self.onSaved = onSaved
    }

    private var canSave: Bool {
        !record.label.trimmingCharacters(in: .whitespaces).isEmpty
            && !record.username.trimmingCharacters(in: .whitespaces).isEmpty && !record.readOnly
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $record.label, prompt: Text("Work"))
                        .accessibilityIdentifier("identityLabel")
                    TextField("Username", text: $record.username, prompt: Text("root"))
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("identityUsername")
                }
                Section {
                    SecureField("Password", text: $password, prompt: Text("Ask when connecting"))
                        .accessibilityIdentifier("identityPassword")
                    Picker("SSH key", selection: $record.sshKeyId) {
                        Text("None").tag(String?.none)
                        ForEach(app.vault.sshKeys, id: \.itemId) { key in
                            Text(verbatim: key.label).tag(String?.some(key.itemId))
                        }
                    }
                    .accessibilityIdentifier("identityKey")
                } footer: {
                    Text("Anything you leave out, NetKitty asks for when connecting.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 270)
            SheetButtons(
                confirm: record.id == nil ? "Add Identity" : "Save", enabled: canSave,
                onCancel: { dismiss() }, onConfirm: save
            )
        }
        .sheetForm(width: 440)
    }

    private func save() {
        record.password = password.isEmpty ? nil : password
        do {
            let id = try app.vault.save(record)
            password = ""
            onSaved?(id)
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct KeysView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: Set<String> = []
    @State private var generating = false
    @State private var importing = false
    @State private var deleting: SshKeyRecord?
    @State private var error: String?

    private func copyPublicKey(_ key: SshKeyRecord) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key.publicOpenssh, forType: .string)
    }

    var body: some View {
        Table(app.vault.sshKeys.map(ItemRow.init), selection: $selection) {
            TableColumn("Name") { (row: ItemRow<SshKeyRecord>) in let key = row.value; Text(verbatim: key.label) }
            TableColumn("Type") { (row: ItemRow<SshKeyRecord>) in let key = row.value;
                Text(verbatim: key.algorithm).foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80, max: 100)
            TableColumn("Fingerprint") { (row: ItemRow<SshKeyRecord>) in let key = row.value;
                Text(verbatim: key.fingerprintSha256)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let key = ids.first.flatMap(app.vault.sshKey) {
                Button("Copy Public Key") { copyPublicKey(key) }
                Divider()
                Button("Delete…", role: .destructive) { deleting = key }
            }
        }
        .overlay {
            if app.vault.sshKeys.isEmpty {
                ContentUnavailableView {
                    Label("No SSH keys yet", systemImage: "key")
                } description: {
                    Text("Keys are encrypted in your vault and sync to your devices.")
                } actions: {
                    Button("Generate Key") { generating = true }
                    Button("Import Key") { importing = true }
                }
            }
        }
        .navigationTitle("SSH Keys")
        .toolbar {
            Button {
                selection.first.flatMap(app.vault.sshKey).map(copyPublicKey)
            } label: {
                Label("Copy Public Key", systemImage: "doc.on.doc")
            }
            .disabled(selection.count != 1)
            Menu {
                Button("Generate Key…") { generating = true }
                Button("Import Key…") { importing = true }
            } label: {
                Label("Add Key", systemImage: "plus")
            }
            .accessibilityIdentifier("addKey")
        }
        .safeAreaInset(edge: .bottom) {
            if error != nil { FormError(message: error).padding(8) }
        }
        .sheet(isPresented: $generating) { GenerateKeySheet() }
        .sheet(isPresented: $importing) { ImportKeySheet() }
        .alert(
            "Delete this key?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { key in
            Button("Delete", role: .destructive) {
                do {
                    try app.vault.delete(key.itemId)
                    selection = []
                    error = nil
                } catch {
                    self.error = error.displayMessage
                }
            }
        } message: { _ in
            Text("Servers that trust only this key will stop accepting you.")
        }
    }
}

struct GenerateKeySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $label, prompt: Text("My Mac"))
                        .accessibilityIdentifier("keyLabel")
                } footer: {
                    Text("NetKitty creates an Ed25519 key.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 120)
            SheetButtons(
                confirm: "Generate", enabled: !label.isEmpty, onCancel: { dismiss() }
            ) {
                do {
                    try app.vault.generateKey(label: label)
                    dismiss()
                } catch {
                    self.error = error.displayMessage
                }
            }
        }
        .sheetForm(width: 400)
    }
}

struct ImportKeySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var privateKey = ""
    @State private var passphrase = ""
    @State private var choosingFile = false
    @State private var error: String?

    /// What the key is, once it can be read.
    private var facts: SshKeyFacts? {
        guard !privateKey.isEmpty else { return nil }
        return try? inspectSshKey(
            privateOpenssh: privateKey, passphrase: passphrase.isEmpty ? nil : passphrase
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $label)
                        .accessibilityIdentifier("keyLabel")
                    SecureField("Passphrase", text: $passphrase, prompt: Text("If it has one"))
                }
                Section {
                    TextEditor(text: $privateKey)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(height: 120)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("keyText")
                    Button("Choose File…") { choosingFile = true }
                    if let facts {
                        Text(verbatim: "\(facts.algorithm)  \(facts.fingerprintSha256)")
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else if !privateKey.isEmpty {
                        Text("Can’t read this key. Check the passphrase.")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Private key")
                }
                if error != nil { FormError(message: error) }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 340)
            SheetButtons(
                confirm: "Import", enabled: !label.isEmpty && facts != nil, onCancel: { dismiss() }
            ) {
                do {
                    try app.vault.importKey(
                        label: label, privateOpenssh: privateKey,
                        passphrase: passphrase.isEmpty ? nil : passphrase
                    )
                    privateKey = ""
                    passphrase = ""
                    dismiss()
                } catch {
                    self.error = error.displayMessage
                }
            }
        }
        .sheetForm()
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data, .text]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                privateKey = text
                if label.isEmpty { label = url.lastPathComponent }
            } else {
                error = "That file is not a text key file."
            }
        }
    }
}

struct KnownHostsView: View {
    @Environment(AppModel.self) private var app
    @State private var selection: Set<String> = []
    @State private var forgetting: KnownHostRecord?
    @State private var error: String?

    var body: some View {
        Table(app.vault.knownHosts.map(ItemRow.init), selection: $selection) {
            TableColumn("Host") { (row: ItemRow<KnownHostRecord>) in let known = row.value;
                Text(verbatim: known.port == 22 ? known.host : "\(known.host):\(known.port)")
            }
            TableColumn("Type") { (row: ItemRow<KnownHostRecord>) in let known = row.value;
                Text(verbatim: known.algorithm).foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 130)
            TableColumn("Fingerprint") { (row: ItemRow<KnownHostRecord>) in let known = row.value;
                Text(verbatim: known.fingerprintSha256)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(known.fingerprintSha256)
            }
            TableColumn("First Seen") { (row: ItemRow<KnownHostRecord>) in let known = row.value;
                Text(verbatim: firstSeen(known)).foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 140)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let known = app.vault.knownHosts.first(where: { ids.contains($0.itemId) }) {
                Button("Forget…", role: .destructive) { forgetting = known }
            }
        }
        .overlay {
            if app.vault.knownHosts.isEmpty {
                ContentUnavailableView(
                    "No known hosts yet", systemImage: "checkmark.shield",
                    description: Text("Hosts you trust appear here, on all your devices.")
                )
            }
        }
        .navigationTitle("Known Hosts")
        .safeAreaInset(edge: .bottom) {
            if error != nil { FormError(message: error).padding(8) }
        }
        .alert(
            "Forget this host?",
            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
            presenting: forgetting
        ) { known in
            Button("Forget", role: .destructive) {
                do {
                    try app.vault.delete(known.itemId)
                    error = nil
                } catch {
                    self.error = error.displayMessage
                }
            }
        } message: { _ in
            Text("Next time you connect, you’ll have to verify its key again.")
        }
    }

    private func firstSeen(_ known: KnownHostRecord) -> String {
        guard let date = try? Date(known.firstSeenAt, strategy: .iso8601) else {
            return known.firstSeenAt
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
