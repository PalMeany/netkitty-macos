import SwiftUI

/// The colored square on a host card, with the system's letter or a server glyph.
struct OSBadge: View {
    let os: HostOS
    var size: CGFloat = NK.size.cardIcon

    init(os: HostOS, size: CGFloat = NK.size.cardIcon) {
        self.os = os
        self.size = size
    }

    init(hostLabel: String, tags: [String] = [], size: CGFloat = NK.size.cardIcon) {
        self.init(os: HostOS.guess(label: hostLabel, tags: tags), size: size)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(Color(os.color))
            if os.glyph.isEmpty {
                Image(systemName: os == .macos ? "apple.logo" : "server.rack")
                    .font(.system(size: size * 0.42, weight: .semibold))
            } else {
                Text(verbatim: os.glyph)
                    .font(.system(size: size * (os.glyph.count > 2 ? 0.3 : 0.42), weight: .bold, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A square with a symbol, for groups, keys and other non-host items.
struct SymbolBadge: View {
    let symbol: String
    var color: Color = NK.Palette.group
    var size: CGFloat = NK.size.cardIcon

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.22).fill(color))
            .accessibilityHidden(true)
    }
}
