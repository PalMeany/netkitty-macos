import AppKit
import SwiftUI

/// The file the user picks, from the standard open panel. Nothing is read until they pick:
/// the panel opens at a folder, and hidden files show, because `~/.ssh` is one.
@MainActor
enum OpenPanel {
    static var sshFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh", isDirectory: true)
    }

    static func chooseFile(
        title: String, message: String, prompt: String = "Choose", directory: URL? = nil,
        fileName: String? = nil
    ) async -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = prompt
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        let folder = directory ?? sshFolder
        panel.directoryURL = fileName.map { folder.appendingPathComponent($0) } ?? folder
        return await withCheckedContinuation { continuation in
            panel.begin { response in
                continuation.resume(returning: response == .OK ? panel.url : nil)
            }
        }
    }
}

/// A box to paste a key or certificate into, or drop its file on.
struct PasteBox: View {
    let prompt: String
    @Binding var text: String
    var height: CGFloat = 130
    var identifier: String
    let onDrop: (URL) -> Void
    @State private var dropTarget = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(verbatim: prompt)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.tertiaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 8)
            }
            TextEditor(text: $text)
                .font(.system(size: 11, design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .padding(4)
                .accessibilityLabel(prompt)
                .accessibilityIdentifier(identifier)
        }
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.md)
                .strokeBorder(
                    dropTarget ? NK.Palette.accent : NK.Palette.border,
                    style: StrokeStyle(lineWidth: dropTarget ? 2 : 1, dash: text.isEmpty ? [5, 4] : [])))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            onDrop(url)
            return true
        } isTargeted: { dropTarget = $0 }
    }
}

/// A row of equal choices in a pill, as the New Key panel's Generate and Import.
struct NKSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option in
                let selected = option.0 == selection
                Button {
                    selection = option.0
                } label: {
                    Text(verbatim: option.1)
                        .font(NK.Fonts.body)
                        .foregroundStyle(selected ? NK.Palette.onAccent : NK.Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(
                            RoundedRectangle(cornerRadius: NK.radius.sm).fill(selected ? NK.Palette.accentFill : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: NK.radius.md).fill(NK.Palette.selected))
    }
}

/// Which key to make: the family, then the size or curve.
struct KeyTypePicker: View {
    @Binding var selection: SshKeyType

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.sm) {
            Text("Type")
                .font(NK.Fonts.micro)
                .foregroundStyle(NK.Palette.secondaryText)
            NKSegments(
                selection: Binding(
                    get: { selection.family },
                    set: { family in
                        if family != selection.family { selection = family.types[0] }
                    }),
                options: KeyFamily.allCases.map { ($0, $0.title) })
                .accessibilityIdentifier("keyFamily")
            if selection.family.types.count > 1 {
                NKSegments(
                    selection: $selection,
                    options: selection.family.types.map { ($0, $0.sizeTitle) })
                    .accessibilityIdentifier("keySize")
            }
            Text(verbatim: selection.family.note)
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A caution in a panel: an icon and a line, in the warning colour.
struct NKNotice: View {
    let text: String
    var symbol = "exclamationmark.triangle.fill"
    var color: Color = NK.Palette.warning

    var body: some View {
        Label {
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
        }
        .font(NK.Fonts.caption)
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
