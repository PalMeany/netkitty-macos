import SwiftUI

/// A `known_hosts` file picked for import, read and parsed, waiting for review.
struct KnownHostsImportRequest: Identifiable {
    let id = UUID()
    let fileName: String
    let review: KnownHostsReview
}

/// Picks a `known_hosts` file, starting at `~/.ssh/known_hosts`, and reads it. Nothing is
/// read until the user picks it.
@MainActor
enum KnownHostsFilePicker {
    static func choose(vault: VaultModel) async throws -> KnownHostsImportRequest? {
        guard
            let url = await OpenPanel.chooseFile(
                title: "Import Known Hosts", message: "Pick a known_hosts file to review its keys before trusting them.",
                prompt: "Review", fileName: "known_hosts")
        else { return nil }
        let text = try await ChosenFile.read(url, limit: ChosenFile.listLimit)
        let parse = try vault.parseKnownHosts(contents: text)
        return KnownHostsImportRequest(
            fileName: url.lastPathComponent, review: KnownHostsReview(parse, trusted: vault.knownHosts))
    }
}

/// Reviewing a `known_hosts` file's keys, ticking which to trust, then what happened.
struct KnownHostsImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let fileName: String
    @State private var review: KnownHostsReview
    @State private var result: KnownHostsImport?
    @State private var error: String?

    init(request: KnownHostsImportRequest, result: KnownHostsImport? = nil) {
        fileName = request.fileName
        _review = State(initialValue: request.review)
        _result = State(initialValue: result)
    }

    var body: some View {
        if let result {
            done(result)
        } else {
            reviewing
        }
    }

    private var reviewing: some View {
        ImportSheet(
            title: "Import Known Hosts",
            subtitle: "\(UntrustedText.singleLine(fileName, limit: 120)): \(review.headline) Tick the keys to trust."
        ) {
            if !review.rows.isEmpty {
                HStack(spacing: NK.space.sm) {
                    NKCheckbox(isOn: review.allChosen, label: "All") { review.chooseAll(!review.allChosen) }
                    Text("All")
                        .font(NK.Fonts.bodyMedium)
                        .foregroundStyle(NK.Palette.text)
                    Spacer()
                    Text(verbatim: "\(review.chosen.count) chosen")
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                Divider().overlay(NK.Palette.subtleBorder)
            }
            NKScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(review.rows) { row in
                        rowView(row)
                        Divider().overlay(NK.Palette.subtleBorder)
                    }
                    SkippedLines(skipped: review.skipped)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                    FormError(message: error)
                        .padding(.horizontal, 20)
                }
            }
            .frame(height: 340)
        } buttons: {
            SheetButtons(
                confirm: review.chosen.isEmpty ? "Import" : "Import \(counted(review.chosen.count, "Key"))",
                enabled: !review.chosen.isEmpty, onCancel: { dismiss() }, onConfirm: importChosen)
        }
    }

    private func rowView(_ row: KnownHostsReview.Row) -> some View {
        HStack(spacing: NK.space.sm) {
            NKCheckbox(isOn: review.chosen.contains(row.id), label: row.title) { review.toggle(row.id) }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(verbatim: UntrustedText.visible(row.title, limit: 200))
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if row.entry.hashed {
                        Image(systemName: "number")
                            .font(.system(size: 10))
                            .foregroundStyle(NK.Palette.tertiaryText)
                            .help("The file hashed this name; it matched a saved host.")
                    }
                }
                Text(verbatim: "\(row.typeName) · \(row.entry.fingerprintSha256)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(NK.Palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: NK.space.sm)
            switch row.status {
            case .new: NKStatusTag(text: "New", color: NK.Palette.accent)
            case .trusted: NKStatusTag(text: "Already trusted")
            case .conflict: NKStatusTag(text: "Different key trusted", color: NK.Palette.warning)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture { review.toggle(row.id) }
    }

    private func importChosen() {
        do {
            result = try app.vault.importKnownHosts(review.chosenEntries)
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }

    private func done(_ result: KnownHostsImport) -> some View {
        let summary = KnownHostsImportSummary(result)
        return ImportSheet(title: "Known Hosts Imported", subtitle: summary.headline) {
            NKScrollView {
                VStack(alignment: .leading, spacing: NK.space.md) {
                    ForEach(summary.details, id: \.self) { line in
                        Label(line, systemImage: "info.circle")
                            .font(NK.Fonts.body)
                            .foregroundStyle(NK.Palette.secondaryText)
                    }
                    if !result.conflicts.isEmpty {
                        Text("These hosts keep the key NetKitty already trusts. If a server’s key really changed, NetKitty shows both keys the next time you connect and lets you replace it.")
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(Array(result.conflicts.enumerated()), id: \.offset) { _, conflict in
                            conflictView(conflict)
                        }
                    }
                    SkippedLines(skipped: result.invalid, title: "Could not be read")
                }
                .padding(20)
            }
            .frame(height: result.conflicts.isEmpty && result.invalid.isEmpty ? 120 : 300)
        } buttons: {
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(NKPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("sheetConfirm")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private func conflictView(_ conflict: KnownHostConflict) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(NK.Palette.warning)
                Text(verbatim: UntrustedText.visible(KnownHostsReview.address(conflict.host, conflict.port), limit: 200))
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
                Text(verbatim: "\(KnownHostsReview.typeName(conflict.algorithm)) · line \(conflict.line)")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            fingerprint("Trusted", conflict.trustedFingerprint)
            fingerprint("In file", conflict.fileFingerprint)
        }
        .padding(NK.space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
    }

    private func fingerprint(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NK.space.sm) {
            Text(verbatim: title)
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .frame(width: 56, alignment: .leading)
            Text(verbatim: value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(NK.Palette.text)
                .textSelection(.enabled)
        }
    }
}
