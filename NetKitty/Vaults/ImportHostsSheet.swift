import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Import Hosts…: hosts from PuTTY, MobaXterm, SecureCRT or a CSV file. Pick the client,
/// pick the file, tick what to bring over, import. Only the file the user picks is read.
struct ImportHostsSheet: View {
    /// New groups go under this one: the group open on the Hosts screen.
    let parentGroupId: String?
    @State var flow = HostImportFlow()
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ImportSheetHeader(
                title: "Import Hosts",
                subtitle: flow.step == .review
                    ? "\(flow.source.title) · \(flow.fileName ?? "")" : "Bring your saved sessions over from another app."
            )
            Divider().overlay(NK.Palette.subtleBorder)
            Group {
                switch flow.step {
                case .source: sourceStep
                case .review: reviewStep
                case .done: doneStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider().overlay(NK.Palette.subtleBorder)
            footer
        }
        // Shorter than the main window at its default size, so the sheet never hangs below it.
        .frame(width: 760, height: 540)
        .background(NK.Palette.app)
    }

    // MARK: Source

    private var sourceStep: some View {
        VStack(alignment: .leading, spacing: NK.space.lg) {
            Text("Import from")
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(NK.Palette.secondaryText)
            HStack(spacing: NK.space.md) {
                ForEach(HostImportSource.allCases) { source in
                    SourceTile(source: source, isSelected: flow.source == source) {
                        flow.source = source
                    }
                }
            }
            VStack(alignment: .leading, spacing: NK.space.sm) {
                Text("How to get the file")
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
                Text(verbatim: flow.source.howTo)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(NK.space.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: NK.radius.lg).fill(NK.Palette.surface))
            HStack(spacing: NK.space.sm) {
                Button {
                    chooseFile()
                } label: {
                    Label("Choose File…", systemImage: "doc.badge.arrow.up")
                }
                .buttonStyle(NKPrimaryButtonStyle())
                .disabled(flow.isReading)
                .accessibilityIdentifier("importChooseFile")
                if flow.source == .csv {
                    Button("Save Template…", action: saveTemplate)
                        .buttonStyle(NKChipButtonStyle())
                }
                if flow.isReading { ProgressView().controlSize(.small) }
            }
            FormError(message: flow.error)
            Spacer(minLength: 0)
            PasswordNotice()
        }
        .padding(NK.space.xxl)
    }

    // MARK: Review

    @ViewBuilder
    private var reviewStep: some View {
        if let plan = flow.plan {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(verbatim: plan.summary)
                        .font(NK.Fonts.body)
                        .foregroundStyle(NK.Palette.secondaryText)
                    Spacer()
                    Button("Select All") { flow.plan?.setAll(true) }
                        .buttonStyle(NKChipButtonStyle())
                    Button("Select None") { flow.plan?.setAll(false) }
                        .buttonStyle(NKChipButtonStyle())
                }
                .padding(.horizontal, NK.space.xxl)
                .padding(.vertical, NK.space.md)
                ReviewHeaderRow()
                NKScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(plan.candidates) { candidate in
                            CandidateRow(candidate: candidate) { included in
                                flow.plan?.setIncluded(candidate.id, included)
                            }
                            Divider().overlay(NK.Palette.subtleBorder).padding(.leading, NK.space.xxl)
                        }
                    }
                }
                FormError(message: flow.error)
                    .padding(.horizontal, NK.space.xxl)
                PasswordNotice()
                    .padding(.horizontal, NK.space.xxl)
                    .padding(.vertical, NK.space.md)
            }
        }
    }

    // MARK: Done

    @ViewBuilder
    private var doneStep: some View {
        if let result = flow.result {
            VStack(alignment: .leading, spacing: NK.space.md) {
                Label {
                    Text(verbatim: result.summary)
                        .font(NK.Fonts.bodyMedium)
                        .foregroundStyle(NK.Palette.text)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(NK.Palette.success)
                }
                Text("Hosts that used a key file note its old path in their notes. Add the key in Keychain, then pick it in the host's identity.")
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if !result.failures.isEmpty {
                    Text("Not saved")
                        .font(NK.Fonts.bodyMedium)
                        .foregroundStyle(NK.Palette.danger)
                    ForEach(result.failures, id: \.self) { line in
                        Text(verbatim: line)
                            .font(NK.Fonts.caption)
                            .foregroundStyle(NK.Palette.secondaryText)
                    }
                }
            }
            .padding(NK.space.xxl)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: NK.space.sm) {
            if flow.step == .review {
                Button("Back") { flow.startOver() }
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
            }
            Spacer()
            if flow.step == .done {
                Button("Done") { dismiss() }
                    .buttonStyle(NKPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .keyboardShortcut(.cancelAction)
                if flow.step == .review {
                    let count = flow.plan?.selected.count ?? 0
                    Button(count == 1 ? "Import 1 Host" : "Import \(count) Hosts") {
                        flow.importSelected(into: app.vault, under: parentGroupId)
                    }
                    .buttonStyle(NKPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
                    .accessibilityIdentifier("importConfirm")
                }
            }
        }
        .padding(.horizontal, NK.space.xl)
        .padding(.vertical, 14)
    }

    // MARK: Files

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.title = "Choose a \(flow.source.title) export"
        panel.prompt = "Choose"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = flow.source.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let existing = HostImportKey.existing(in: app.vault)
        Task { await flow.read(url, existing: existing) }
    }

    private func saveTemplate() {
        let panel = NSSavePanel()
        panel.title = "Save CSV Template"
        panel.nameFieldStringValue = "netkitty-hosts.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(CSVHostImport.template.utf8).write(to: url, options: .atomic)
        } catch {
            flow.error = "The template could not be saved: \(error.localizedDescription)"
        }
    }
}

// MARK: Parts

/// Title and a quiet line under it, at the top of an import sheet.
struct ImportSheetHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(NK.Fonts.title)
                .foregroundStyle(NK.Palette.text)
            Text(verbatim: subtitle)
                .font(NK.Fonts.body)
                .foregroundStyle(NK.Palette.secondaryText)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NK.space.xxl)
        .padding(.vertical, NK.space.lg)
    }
}

/// "Only usernames come across", said plainly wherever an import saves identities.
struct PasswordNotice: View {
    var text = "Only usernames are imported. Passwords and keys stay behind; add them in Keychain."

    var body: some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "lock")
        }
        .font(NK.Fonts.caption)
        .foregroundStyle(NK.Palette.secondaryText)
    }
}

private extension HostImportSource {
    /// Our own marks, not the other apps' logos.
    var symbol: String {
        switch self {
        case .putty: "desktopcomputer"
        case .mobaXterm: "rectangle.stack"
        case .secureCRT: "lock.rectangle"
        case .csv: "tablecells"
        }
    }

    var fileKind: String {
        switch self {
        case .putty: ".reg file"
        case .mobaXterm: ".mxtsessions file"
        case .secureCRT: "XML export"
        case .csv: "Spreadsheet"
        }
    }
}

private struct SourceTile: View {
    let source: HostImportSource
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: NK.space.sm) {
                SymbolBadge(
                    symbol: source.symbol, color: isSelected ? NK.Palette.accentFill : NK.Palette.group)
                Text(verbatim: source.title)
                    .font(NK.Fonts.bodyMedium)
                    .foregroundStyle(NK.Palette.text)
                Text(verbatim: source.fileKind)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            .padding(NK.space.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.lg)
                    .fill(isSelected ? NK.Palette.accentSoft : (hovering ? NK.Palette.hover : NK.Palette.surface))
            )
            .overlay(
                RoundedRectangle(cornerRadius: NK.radius.lg)
                    .strokeBorder(isSelected ? NK.Palette.accent : NK.Palette.subtleBorder, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: NK.radius.lg))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(source.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private enum ReviewColumns {
    static let check: CGFloat = 22
    static let group: CGFloat = 150
    static let target: CGFloat = 220
    static let kind: CGFloat = 64
}

private struct ReviewHeaderRow: View {
    var body: some View {
        HStack(spacing: NK.space.md) {
            Color.clear.frame(width: ReviewColumns.check, height: 1)
            Text("Host").frame(maxWidth: .infinity, alignment: .leading)
            Text("Group").frame(width: ReviewColumns.group, alignment: .leading)
            Text("Address").frame(width: ReviewColumns.target, alignment: .leading)
            Text("Type").frame(width: ReviewColumns.kind, alignment: .leading)
        }
        .font(NK.Fonts.caption)
        .foregroundStyle(NK.Palette.tertiaryText)
        .padding(.horizontal, NK.space.xxl)
        .padding(.vertical, 6)
        .background(NK.Palette.sidebar)
    }
}

private struct CandidateRow: View {
    let candidate: HostImportCandidate
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NK.space.md) {
            Toggle(
                "", isOn: Binding(get: { candidate.isIncluded && candidate.canInclude }, set: { onToggle($0) })
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!candidate.canInclude)
            .frame(width: ReviewColumns.check)
            .accessibilityLabel("Import \(candidate.host.label)")
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: candidate.host.label)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.text)
                    .lineLimit(1)
                if let note = candidate.note {
                    Text(verbatim: note)
                        .font(NK.Fonts.caption)
                        .foregroundStyle(candidate.isDuplicate || !candidate.host.protocolKind.isSSH
                            ? NK.Palette.warning : NK.Palette.secondaryText)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: candidate.groupText.isEmpty ? "—" : candidate.groupText)
                .frame(width: ReviewColumns.group, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.head)
            Text(verbatim: candidate.host.target)
                .font(NK.Fonts.table.monospaced())
                .frame(width: ReviewColumns.target, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: candidate.host.protocolKind.title)
                .font(NK.Fonts.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(
                    Capsule().fill(candidate.host.protocolKind.isSSH ? NK.Palette.accentSoft : NK.Palette.selected))
                .foregroundStyle(candidate.host.protocolKind.isSSH ? NK.Palette.accent : NK.Palette.secondaryText)
                .frame(width: ReviewColumns.kind, alignment: .leading)
        }
        .font(NK.Fonts.body)
        .foregroundStyle(NK.Palette.secondaryText)
        .padding(.horizontal, NK.space.xxl)
        .padding(.vertical, 8)
        .opacity(candidate.isIncluded || !candidate.canInclude ? 1 : 0.75)
        .contentShape(Rectangle())
        .onTapGesture { if candidate.canInclude { onToggle(!candidate.isIncluded) } }
    }
}

// MARK: Presenting

/// Opens Import Hosts and Cloud Import from the New menu or the File menu.
struct HostImportSheets: ViewModifier {
    let groupId: String?
    @State private var importing = false
    @State private var cloud = false

    func body(content: Content) -> some View {
        @Bindable var requests = MainWindowRequests.shared
        content
            .onChange(of: requests.importHosts, initial: true) { _, requested in
                if requested {
                    requests.importHosts = false
                    importing = true
                }
            }
            .onChange(of: requests.cloudImport, initial: true) { _, requested in
                if requested {
                    requests.cloudImport = false
                    cloud = true
                }
            }
            .sheet(isPresented: $importing) { ImportHostsSheet(parentGroupId: groupId) }
            .sheet(isPresented: $cloud) { CloudImportSheet() }
    }
}

extension View {
    func hostImportSheets(groupId: String?) -> some View {
        modifier(HostImportSheets(groupId: groupId))
    }
}
