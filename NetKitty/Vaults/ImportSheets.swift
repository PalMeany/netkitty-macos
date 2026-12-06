import SwiftUI

/// A tick box drawn with symbols, so that it looks the same in both themes and renders
/// without a window.
struct NKCheckbox: View {
    let isOn: Bool
    var label: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .font(.system(size: 15))
                .foregroundStyle(isOn ? NK.Palette.accent : NK.Palette.tertiaryText)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// An import sheet: a title and a line, the content, then the buttons.
struct ImportSheet<Content: View, Buttons: View>: View {
    let title: String
    let subtitle: String
    var width: CGFloat = 620
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title)
                    .font(NK.Fonts.title)
                    .foregroundStyle(NK.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: subtitle)
                    .font(NK.Fonts.body)
                    .foregroundStyle(NK.Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)
            Divider().overlay(NK.Palette.subtleBorder)
            content
            Divider().overlay(NK.Palette.subtleBorder)
            buttons
        }
        .frame(width: width)
        .background(NK.Palette.app)
    }
}

/// Lines a file had that were left out, with why, shown folded.
struct SkippedLines: View {
    let skipped: [ImportSkip]
    var title = "Left out"
    @State private var open = false

    var body: some View {
        if !skipped.isEmpty {
            VStack(alignment: .leading, spacing: NK.space.xs) {
                Button {
                    open.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: open ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                        Text(verbatim: "\(title) (\(skipped.count))")
                            .font(NK.Fonts.bodyMedium)
                    }
                    .foregroundStyle(NK.Palette.secondaryText)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("skippedLines")
                if open {
                    ForEach(Array(skipped.enumerated()), id: \.offset) { _, skip in
                        HStack(alignment: .firstTextBaseline, spacing: NK.space.sm) {
                            Text(verbatim: "Line \(skip.line)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(NK.Palette.tertiaryText)
                                .frame(width: 70, alignment: .leading)
                            Text(verbatim: UntrustedText.singleLine(skip.reason, limit: 300))
                                .font(NK.Fonts.caption)
                                .foregroundStyle(NK.Palette.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A small status word on a row: "New", "Exists".
struct NKStatusTag: View {
    let text: String
    var color: Color = NK.Palette.secondaryText

    var body: some View {
        Text(verbatim: text)
            .font(NK.Fonts.micro)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .fixedSize()
    }
}
