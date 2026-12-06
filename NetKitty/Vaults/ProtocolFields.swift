import SwiftUI

/// SSH, Telnet or Mosh, at the top of a host's connection card. A protocol a newer version
/// wrote shows as a note, and stays until one is picked here.
struct ProtocolPicker: View {
    @Binding var selection: HostProtocol

    var body: some View {
        VStack(alignment: .leading, spacing: NK.space.xs) {
            Text("Protocol")
                .font(NK.Fonts.micro)
                .foregroundStyle(NK.Palette.secondaryText)
            NKSegments(selection: $selection, options: HostProtocol.choices.map { ($0, $0.title) })
                .accessibilityIdentifier("hostProtocol")
            if case .other = selection {
                Text(verbatim: "Connects with \(selection.title). Update NetKitty to use it.")
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.warning)
            }
        }
    }
}

/// "SSH on [22] port", as Termius words it.
struct PortRow: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let valid: Bool
    let identifier: String

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Text(verbatim: title).font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(NK.Fonts.body)
                .multilineTextAlignment(.center)
                .frame(width: 56, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: NK.radius.md)
                        .strokeBorder(valid ? NK.Palette.border : NK.Palette.danger))
                .help(valid ? "" : "A port from 1 to 65535")
                .accessibilityIdentifier(identifier)
            Text("port").font(NK.Fonts.body).foregroundStyle(NK.Palette.text)
            Spacer()
        }
    }
}

/// Whether this Mac has `mosh-client`, which Mosh needs, and how to get it.
struct MoshClientLine: View {
    let status: MoshClientStatus

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NK.space.xs) {
            Image(systemName: status.path == nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(status.path == nil ? NK.Palette.warning : NK.Palette.success)
            Text(verbatim: status.message)
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.secondaryText)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("moshClientStatus")
    }
}
