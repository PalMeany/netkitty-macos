import SwiftUI

/// The bar above a Vaults section: its title on the left and its actions on the right, in
/// place of a window toolbar, which belongs to the tab bar.
private struct SectionHeader<Actions: View>: ViewModifier {
    let title: String
    @ViewBuilder var actions: Actions

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: NK.space.sm) {
                Text(verbatim: title)
                    .font(NK.Fonts.title)
                    .foregroundStyle(NK.Palette.text)
                Spacer()
                actions
                    .buttonStyle(NKToolbarButtonStyle(prominent: true))
                    .labelStyle(.titleAndIcon)
            }
            .padding(.horizontal, NK.space.xl)
            .frame(height: 52)
            content
        }
        .background(NK.Palette.app)
    }
}

extension View {
    func sectionHeader<Actions: View>(
        _ title: String, @ViewBuilder actions: () -> Actions
    ) -> some View {
        modifier(SectionHeader(title: title, actions: actions))
    }
}
