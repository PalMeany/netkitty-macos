import SwiftUI

/// A session tab's terminals: one, or several side by side or stacked, with the focused one
/// outlined and a bar while keys go to all of them.
struct SessionPanesView: View {
    let tab: SessionTab
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome

    var body: some View {
        VStack(spacing: 0) {
            if tab.broadcast {
                BroadcastBar(count: tab.layout.panes.count) { sessions.toggleBroadcast() }
            }
            if tab.layout.isSplit {
                split
                    .padding(6)
            } else {
                TerminalSessionView(tab: tab.terminal) { sessions.close(tab.id) }
                    .padding(10)
            }
        }
    }

    @ViewBuilder
    private var split: some View {
        let layout = tab.layout.axis == .horizontal
            ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            ForEach(tab.orderedPanes, id: \.model.id) { pane in
                PaneView(
                    pane: pane, isFocused: tab.layout.focused == pane.model.id,
                    broadcast: tab.broadcast
                ) {
                    sessions.closePane(pane.model.id, in: tab.id)
                } onFocus: {
                    tab.focus(pane.model.id)
                    pane.view.window?.makeFirstResponder(pane.view)
                }
            }
        }
    }
}

/// One pane of a split tab: a thin header with the host and a close button, then the terminal.
private struct PaneView: View {
    let pane: TerminalTab
    let isFocused: Bool
    let broadcast: Bool
    let onClose: () -> Void
    let onFocus: () -> Void
    @Environment(\.chrome) private var chrome

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: broadcast ? "dot.radiowaves.left.and.right" : "apple.terminal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(broadcast ? NK.Palette.warning : chrome.secondaryText)
                Text(verbatim: pane.model.title)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(isFocused ? chrome.text : chrome.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(chrome.secondaryText)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close Pane")
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(isFocused ? chrome.surface : chrome.background)
            .contentShape(Rectangle())
            .onTapGesture(perform: onFocus)
            TerminalSessionView(tab: pane, onClose: onClose)
                .padding(6)
        }
        .background(chrome.terminal)
        .clipShape(RoundedRectangle(cornerRadius: NK.radius.md))
        .overlay(
            RoundedRectangle(cornerRadius: NK.radius.md)
                .strokeBorder(
                    isFocused ? (broadcast ? NK.Palette.warning : chrome.accent) : chrome.surface,
                    lineWidth: isFocused ? 1.5 : 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pane.model.title)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}

/// Shown while broadcast input is on, so that it is never on by surprise.
private struct BroadcastBar: View {
    let count: Int
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: "dot.radiowaves.left.and.right")
            Text(verbatim: "Typing goes to all \(count) panes")
                .font(NK.Fonts.bodyMedium)
            Spacer()
            Button("Stop (⌘B)", action: onStop)
                .buttonStyle(.plain)
                .font(NK.Fonts.bodyMedium)
                .accessibilityIdentifier("stopBroadcast")
        }
        .foregroundStyle(.black.opacity(0.85))
        .padding(.horizontal, NK.space.md)
        .frame(height: 30)
        .background(NK.Palette.warning)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("broadcastBar")
    }
}
