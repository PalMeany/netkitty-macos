import SwiftUI

/// The right end of a Vaults section's toolbar, as on Hosts: Grid or List, the tag filter
/// where items have tags, and Sort. Each section keeps its own choice.
struct VaultViewControls: View {
    @Binding var layout: VaultLayout
    @Binding var sort: HostSort
    /// The tags to filter by. `nil` leaves the filter out, for items that have no tags.
    var tags: [String]? = nil
    var tagFilter: Binding<Set<String>>? = nil
    /// `hosts` gives `hostsView`, `hostsTagFilter` and `hostsSort`.
    let identifier: String

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Menu {
                Picker("View", selection: $layout) {
                    Label("Grid", systemImage: "square.grid.2x2").tag(VaultLayout.grid)
                    Label("List", systemImage: "list.bullet").tag(VaultLayout.list)
                }
                .pickerStyle(.inline)
            } label: {
                Label("View", systemImage: layout == .grid ? "square.grid.2x2" : "list.bullet")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(NK.Palette.text)
            }
            .modifier(ToolbarMenu(help: "Grid or list", identifier: "\(identifier)View"))
            if let tags, let tagFilter {
                Menu {
                    if tags.isEmpty {
                        Text("No tags yet")
                    }
                    ForEach(tags, id: \.self) { tag in
                        Toggle(tag, isOn: Binding(
                            get: { tagFilter.wrappedValue.contains(tag) },
                            set: { on in
                                if on { tagFilter.wrappedValue.insert(tag) } else { tagFilter.wrappedValue.remove(tag) }
                            }))
                    }
                    if !tagFilter.wrappedValue.isEmpty {
                        Divider()
                        Button("Clear Filter") { tagFilter.wrappedValue = [] }
                    }
                } label: {
                    Label("Filter by Tag", systemImage: tagFilter.wrappedValue.isEmpty ? "tag" : "tag.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(tagFilter.wrappedValue.isEmpty ? NK.Palette.text : NK.Palette.accent)
                }
                .modifier(ToolbarMenu(help: "Filter by tag", identifier: "\(identifier)TagFilter"))
            }
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(HostSort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(sort == .nameAscending ? NK.Palette.text : NK.Palette.accent)
            }
            .modifier(ToolbarMenu(help: "Sort", identifier: "\(identifier)Sort"))
        }
    }
}

private struct ToolbarMenu: ViewModifier {
    let help: String
    let identifier: String

    func body(content: Content) -> some View {
        content
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 32, height: 32)
            .help(help)
            .accessibilityIdentifier(identifier)
    }
}

/// Cards in a grid, or full-width rows in a list.
struct VaultItemsGrid<Content: View>: View {
    let layout: VaultLayout
    var minimum: CGFloat = NK.size.cardMinWidth
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(
            columns: layout == .grid
                ? [GridItem(.adaptive(minimum: minimum), spacing: NK.space.md)]
                : [GridItem(.flexible())],
            spacing: layout == .grid ? NK.space.md : 2
        ) {
            content
        }
    }
}

/// One item as a card in Grid and as a row in List, with the same badge, lock and pencil.
struct VaultItemView<Badge: View>: View {
    let layout: VaultLayout
    let title: String
    let subtitle: String
    /// Shown at the right of a row only; a card has no room for it.
    var detail: String = ""
    var isSelected = false
    var showsEdit = true
    var locked = false
    var isPlaceholder = false
    let onEdit: () -> Void
    @ViewBuilder var badge: Badge

    var body: some View {
        if layout == .grid {
            VaultCard(
                title: title, subtitle: subtitle, isSelected: isSelected, showsEdit: showsEdit,
                locked: locked, isPlaceholder: isPlaceholder, onEdit: onEdit
            ) { badge }
        } else {
            VaultRow(
                title: title, subtitle: subtitle, detail: detail, isSelected: isSelected,
                showsEdit: showsEdit, locked: locked, isPlaceholder: isPlaceholder, onEdit: onEdit
            ) { badge }
        }
    }
}
