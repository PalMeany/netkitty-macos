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
            ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        let shown = tab.layout.zoomed.map { id in tab.orderedPanes.filter { $0.model.id == id } }
            ?? tab.orderedPanes
        layout {
            ForEach(shown, id: \.model.id) { pane in
                PaneView(
                    pane: pane, isFocused: tab.layout.focused == pane.model.id,
                    broadcast: tab.broadcast, isZoomed: tab.layout.zoomed == pane.model.id,
                    onClose: { sessions.closePane(pane.model.id, in: tab.id) },
                    onFocus: {
                        tab.focus(pane.model.id)
                        pane.view.window?.makeFirstResponder(pane.view)
                    },
                    onBroadcast: { sessions.toggleBroadcast() },
                    onZoom: { tab.toggleZoom(pane.model.id) }
                )
            }
        }
    }
}

/// One pane of a split tab, as Termius draws it: a header with the host and the pane's
/// buttons, then the terminal. The focused pane has a solid outline; while broadcasting,
/// the panes that receive its keys have a dashed one.
private struct PaneView: View {
    let pane: TerminalTab
    let isFocused: Bool
    let broadcast: Bool
    let isZoomed: Bool
    let onClose: () -> Void
    let onFocus: () -> Void
    let onBroadcast: () -> Void
    let onZoom: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.chrome) private var chrome

    private var host: HostRecord? { app.vault.host(pane.model.hostId) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if pane.model.isLocal {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(chrome.secondaryText)
                        .frame(width: 18, height: 18)
                } else {
                    OSBadge(hostLabel: host?.label ?? pane.model.hostLabel, tags: host?.tags ?? [], size: 18)
                }
                Text(verbatim: pane.model.title)
                    .font(NK.Fonts.caption)
                    .foregroundStyle(isFocused ? chrome.text : chrome.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                if isFocused {
                    BroadcastPill(isOn: broadcast, action: onBroadcast)
                    headerButton(
                        isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        help: isZoomed ? "Show All Panes" : "Maximize Pane", highlighted: false, action: onZoom)
                }
                headerButton("xmark", help: "Close Pane", highlighted: false, action: onClose)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
            .onTapGesture(perform: onFocus)
            TerminalSessionView(tab: pane, onClose: onClose)
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
        .background(chrome.terminal)
        .clipShape(RoundedRectangle(cornerRadius: NK.radius.xl))
        .overlay(outline)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(pane.model.title)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }

    @ViewBuilder
    private var outline: some View {
        let shape = RoundedRectangle(cornerRadius: NK.radius.xl)
        if isFocused {
            shape.strokeBorder(broadcast ? NK.Palette.warning : chrome.accent.opacity(0.85), lineWidth: 1.5)
        } else if broadcast {
            shape.strokeBorder(NK.Palette.warning.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        } else {
            shape.strokeBorder(chrome.surface, lineWidth: 1)
        }
    }

    private func headerButton(_ symbol: String, help: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(highlighted ? NK.Palette.warning : chrome.secondaryText)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(PaneHeaderButtonStyle(highlighted: highlighted))
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Shown while broadcast input is on, so that it is never on by surprise. It keeps the
/// terminal's own colours: the warning is a badge and a line under the bar, not a fill, so
/// the text reads in every theme.
private struct BroadcastBar: View {
    let count: Int
    let onStop: () -> Void
    @Environment(\.chrome) private var chrome

    var body: some View {
        HStack(spacing: NK.space.sm) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.black.opacity(0.85))
                .frame(width: 20, height: 20)
                .background(Circle().fill(NK.Palette.warningFill))
            Text(verbatim: "Broadcast: typing goes to all \(count) panes")
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(chrome.text)
            Spacer()
            // Neutral, so that the teal accent does not argue with the amber.
            Button("Stop (⌘B)", action: onStop)
                .buttonStyle(ChromeChipButtonStyle())
                .accessibilityIdentifier("stopBroadcast")
        }
        .padding(.horizontal, NK.space.md)
        .frame(height: 34)
        .background(chrome.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(NK.Palette.warningFill).frame(height: 2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("broadcastBar")
    }
}

/// The focused pane's Broadcast button, named as in Termius; a pill in amber while on.
private struct BroadcastPill: View {
    let isOn: Bool
    let action: () -> Void
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 10, weight: .bold))
                Text("Broadcast")
                    .font(NK.Fonts.micro.weight(.medium))
            }
            .foregroundStyle(isOn ? SwiftUI.Color.black.opacity(0.85) : (hovering ? chrome.text : chrome.secondaryText))
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: NK.radius.sm)
                    .fill(isOn ? NK.Palette.warningFill : chrome.selected.opacity(hovering ? 1 : 0.6))
                    .opacity(isOn && hovering ? 0.85 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(isOn ? "Stop Broadcast (⌘B)" : "Broadcast Input (⌘B)")
        .accessibilityLabel(isOn ? "Stop Broadcast" : "Broadcast Input")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A pane header's icon button: lit under the pointer, as every chrome button is.
private struct PaneHeaderButtonStyle: ButtonStyle {
    let highlighted: Bool
    @Environment(\.chrome) private var chrome
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: NK.radius.sm)
                    .fill(highlighted || hovering || configuration.isPressed ? chrome.selected : .clear))
            .onHover { hovering = $0 }
    }
}

