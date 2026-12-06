import SwiftUI

/// A card in the Hosts grid: a colored badge, the name and a second line. The selected card
/// gets an accent border; hover lightens it and shows the edit pencil.
struct VaultCard<Badge: View>: View {
    let title: String
    let subtitle: String
    var isSelected = false
    var showsEdit = true
    var locked = false
    /// A draft's card: the title is a prompt, so it is drawn in the secondary color.
    var isPlaceholder = false
    /// The teams a host was shared with, as a small tag.
    var teamBadge: String? = nil
    let onEdit: () -> Void
    @ViewBuilder var badge: Badge
    @State private var hovering = false

    var body: some View {
        HStack(spacing: NK.space.md) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(NK.Fonts.body)
                    .foregroundStyle(isPlaceholder ? NK.Palette.secondaryText : NK.Palette.text)
                    .lineLimit(1)
                Text(verbatim: subtitle)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let teamBadge { TeamBadge(name: teamBadge) }
            if locked {
                Image(systemName: "lock")
                    .font(.system(size: 11))
                    .foregroundStyle(NK.Palette.tertiaryText)
                    .help("Written by a newer NetKitty. Update to edit it.")
            } else if showsEdit && hovering {
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                }
                .buttonStyle(NKIconButtonStyle(tint: NK.Palette.text))
                .help("Edit")
            }
        }
        .padding(.horizontal, NK.space.sm)
        .padding(.leading, 2)
        .frame(height: NK.size.card)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .fill(hovering ? NK.Palette.hover : NK.Palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .strokeBorder(isSelected ? NK.Palette.accent : .clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: NK.radius.lg))
        .onHover { hovering = $0 }
    }
}

/// The same content as a full-width row, for the List view.
struct VaultRow<Badge: View>: View {
    let title: String
    let subtitle: String
    var detail: String = ""
    var isSelected = false
    /// As on the cards: no pencil on a draft, a lock on what a newer NetKitty wrote, and a
    /// draft's title quiet.
    var showsEdit = true
    var locked = false
    var isPlaceholder = false
    var teamBadge: String? = nil
    let onEdit: () -> Void
    @ViewBuilder var badge: Badge
    @State private var hovering = false

    var body: some View {
        HStack(spacing: NK.space.md) {
            badge
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(NK.Fonts.body)
                    .foregroundStyle(isPlaceholder ? NK.Palette.secondaryText : NK.Palette.text)
                Text(verbatim: subtitle).font(NK.Fonts.caption)
                    .foregroundStyle(NK.Palette.secondaryText)
            }
            .lineLimit(1)
            Spacer()
            if let teamBadge { TeamBadge(name: teamBadge) }
            Text(verbatim: detail)
                .font(NK.Fonts.caption)
                .foregroundStyle(NK.Palette.tertiaryText)
                .lineLimit(1)
            if locked {
                Image(systemName: "lock")
                    .font(.system(size: 11))
                    .foregroundStyle(NK.Palette.tertiaryText)
                    .frame(width: 28)
                    .help("Written by a newer NetKitty. Update to edit it.")
            } else if showsEdit {
                Button(action: onEdit) { Image(systemName: "pencil") }
                    .buttonStyle(NKIconButtonStyle(tint: NK.Palette.text))
                    .opacity(hovering ? 1 : 0)
                    .help("Edit")
            }
        }
        // The badge sits near the section title's edge, as in Termius's list.
        .padding(.leading, NK.space.xs)
        .padding(.trailing, NK.space.md)
        .frame(height: NK.size.row)
        .background(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .fill(isSelected ? NK.Palette.selected : (hovering ? NK.Palette.hover : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: NK.radius.lg)
                .strokeBorder(isSelected ? NK.Palette.accent : .clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// "Groups", "Hosts": the 15pt semibold titles above each block of cards.
struct GridSectionTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(NK.Fonts.title)
            .foregroundStyle(NK.Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, NK.space.sm)
    }
}
