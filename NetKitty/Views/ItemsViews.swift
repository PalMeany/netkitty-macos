import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
        .sectionHeader("Known Hosts") { EmptyView() }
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
