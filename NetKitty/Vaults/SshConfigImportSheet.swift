import SwiftUI

/// An SSH config picked for import, read and parsed, waiting for review.
struct SshConfigImportRequest: Identifiable {
    let id = UUID()
    let fileName: String
    let review: SshConfigReview
}

/// Picks an SSH config, starting at `~/.ssh/config`, and reads it. Nothing is read until
/// the user picks it.
@MainActor
enum SshConfigFilePicker {
    static func choose(vault: VaultModel) async throws -> SshConfigImportRequest? {
        guard
            let url = await OpenPanel.chooseFile(
                title: "Import from SSH Config",
                message: "Pick your SSH config to review its hosts before importing them.",
                prompt: "Review", fileName: "config")
        else { return nil }
        let text = try await ChosenFile.read(url, limit: ChosenFile.listLimit)
        let parse = parseSshConfig(contents: text)
        let importer = SshConfigImportFlow.importer(vault: vault)
        return SshConfigImportRequest(
            fileName: url.lastPathComponent,
            review: SshConfigReview(parse, existing: importer.savedHosts(), localUser: importer.localUser))
    }
}

@MainActor
enum SshConfigImportFlow {
    /// Reads only the key and certificate files the config names, while the import runs.
    static func importer(vault: VaultModel) -> SshConfigImporter {
        SshConfigImporter(
            vault: vault, home: FileManager.default.homeDirectoryForCurrentUser, localUser: NSUserName()
        ) { url in
            try await ChosenFile.read(url, limit: ChosenFile.keyLimit)
        }
    }
}

/// Reviewing the hosts an SSH config suggests, ticking which to import, then what happened.
struct SshConfigImportSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let fileName: String
    @State private var review: SshConfigReview
    @State private var report: SshConfigImportReport?
    @State private var working = false

    init(request: SshConfigImportRequest, report: SshConfigImportReport? = nil) {
        fileName = request.fileName
        _review = State(initialValue: request.review)
        _report = State(initialValue: report)
    }

    var body: some View {
        if let report {
            done(report)
        } else {
            reviewing
        }
    }

    private var steps: Int { review.plan.steps.filter { !$0.exists }.count }

    private var reviewing: some View {
        let needed = review.neededAsJumps
        return ImportSheet(
            title: "Import from SSH Config",
            subtitle: "\(UntrustedText.singleLine(fileName, limit: 120)): \(review.headline) Tick the hosts to add."
        ) {
            if review.rows.contains(where: { !$0.exists }) {
                HStack(spacing: NK.space.sm) {
                    NKCheckbox(isOn: review.allChosen, label: "All") { review.chooseAll(!review.allChosen) }
                    Text("All")
                        .font(NK.Fonts.bodyMedium)
                        .foregroundStyle(NK.Palette.text)
                    Spacer()
                    Text(verbatim: "\(counted(steps, "host")) to add")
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
                        rowView(row, needed: needed.contains(row.id))
                        Divider().overlay(NK.Palette.subtleBorder)
                    }
                    SkippedLines(skipped: review.skipped)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                }
            }
            .frame(height: 380)
            Text("Key files the config names, and their -cert.pub files, are read when you import.")
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        } buttons: {
            SheetButtons(
                confirm: steps == 0 ? "Import" : "Import \(counted(steps, "Host"))",
                enabled: steps > 0, working: working, onCancel: { dismiss() }, onConfirm: run)
        }
    }

    private func rowView(_ row: SshConfigReview.Row, needed: Bool) -> some View {
        let suggestion = row.suggestion
        let on = row.exists || needed || review.chosen.contains(row.id)
        return HStack(alignment: .top, spacing: NK.space.sm) {
            NKCheckbox(isOn: on, label: suggestion.alias) { review.toggle(row.id) }
                .disabled(row.exists)
                .opacity(row.exists || (needed && !review.chosen.contains(row.id)) ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: UntrustedText.visible(suggestion.alias, limit: 200))
                        .font(NK.Fonts.bodyMedium)
                        .foregroundStyle(NK.Palette.text)
                    Text(verbatim: UntrustedText.visible(SshConfigText.target(suggestion), limit: 300))
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                ForEach(facts(suggestion), id: \.self) { fact in
                    Text(verbatim: fact)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.secondaryText)
                        .lineLimit(2)
                }
                ForEach(Array(suggestion.notes.enumerated()), id: \.offset) { _, note in
                    Text(verbatim: UntrustedText.singleLine(note, limit: 300))
                        .font(NK.Fonts.caption)
                        .foregroundStyle(NK.Palette.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: NK.space.sm)
            if row.exists {
                NKStatusTag(text: "In your vault")
            } else if needed && !review.chosen.contains(row.id) {
                NKStatusTag(text: "Needed as jump host", color: NK.Palette.accent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { if !row.exists { review.toggle(row.id) } }
    }

    /// Keys, jumps, forwards and environment, a line each.
    private func facts(_ suggestion: SshConfigHostSuggestion) -> [String] {
        var lines: [String] = []
        if let keys = SshConfigText.keys(suggestion.identityFiles) { lines.append("Keys: " + keys) }
        if let jumps = SshConfigText.jumps(suggestion.jumpHosts) { lines.append(jumps.prefix(1).uppercased() + jumps.dropFirst()) }
        if !suggestion.forwards.isEmpty {
            lines.append(suggestion.forwards.map(SshConfigText.forward).joined(separator: ", "))
        }
        if !suggestion.env.isEmpty { lines.append("Environment: " + suggestion.env.map(\.name).joined(separator: ", ")) }
        if suggestion.agentForwarding { lines.append("Agent forwarding") }
        return lines.map { UntrustedText.singleLine($0, limit: 400) }
    }

    private func run() {
        working = true
        let plan = review.plan
        Task { @MainActor in
            report = await SshConfigImportFlow.importer(vault: app.vault).run(plan)
            working = false
        }
    }

    private func done(_ report: SshConfigImportReport) -> some View {
        ImportSheet(title: "SSH Config Imported", subtitle: report.headline) {
            NKScrollView {
                VStack(alignment: .leading, spacing: NK.space.sm) {
                    if !report.hostsCreated.isEmpty {
                        Label {
                            Text(verbatim: "Added " + report.hostsCreated.joined(separator: ", ") + ".")
                                .foregroundStyle(NK.Palette.text)
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(NK.Palette.accent)
                        }
                    }
                    ForEach(report.details, id: \.self) { line in
                        Label(line, systemImage: "info.circle")
                            .foregroundStyle(NK.Palette.secondaryText)
                    }
                    ForEach(report.problems, id: \.self) { problem in
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(NK.Palette.warning)
                    }
                }
                .font(NK.Fonts.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .frame(height: 260)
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
}
