import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A session tab's terminals: one, or several in nested splits with dividers that drag,
/// with the focused one outlined and a bar while keys go to all of them. A session tab
/// dragged from the strip, or a pane by its header, drops onto an edge of a pane to split.
struct SessionPanesView: View {
    let tab: SessionTab
    @Environment(SessionManager.self) private var sessions
    @Environment(\.chrome) private var chrome
    /// The pane and the part of it a drag is over.
    @State private var drop: PaneDrop?

    /// The gap between panes, which is also where a divider is grabbed.
    static let spacing: CGFloat = 8
    /// No pane gets smaller than this by dragging a divider: a header and a few lines.
    static let minimumPane = CGSize(width: 180, height: 110)

    init(tab: SessionTab, dropPreview: PaneDrop? = nil) {
        self.tab = tab
        _drop = State(initialValue: dropPreview)
    }

    var body: some View {
        VStack(spacing: 0) {
            if tab.broadcast {
                BroadcastBar(count: tab.layout.panes.count) { sessions.toggleBroadcast() }
            }
            if let note = tab.note {
                TabNoteBar(text: note) { tab.note = nil }
            }
            GeometryReader { proxy in
                let area = CGRect(origin: .zero, size: proxy.size)
                let frames = paneFrames(in: area)
                ZStack(alignment: .topLeading) {
                    if tab.layout.isSplit {
                        split(in: area, frames: frames)
                    } else {
                        TerminalSessionView(tab: tab.terminal) { sessions.close(tab.id) }
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    if let drop, let frame = frames[drop.pane] {
                        DropZoneHighlight(target: drop.target, frame: drop.target.highlight(in: frame))
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .coordinateSpace(name: SplitDividerHandle.space)
                .onDrop(
                    of: [.utf8PlainText, .plainText],
                    delegate: PaneDropDelegate(tab: tab, sessions: sessions, frames: frames, drop: $drop))
                .onAppear { tab.paneArea = proxy.size }
                .onChange(of: proxy.size) { _, size in tab.paneArea = size }
            }
            .padding(tab.layout.isSplit ? 6 : 10)
        }
    }

    /// Where each shown pane is: the zoomed one takes everything.
    private func paneFrames(in area: CGRect) -> [UUID: CGRect] {
        if let zoomed = tab.layout.zoomed { return [zoomed: area] }
        if !tab.layout.isSplit { return [tab.layout.focused: area] }
        return tab.layout.frames(in: area, spacing: Self.spacing)
    }

    @ViewBuilder
    private func split(in area: CGRect, frames: [UUID: CGRect]) -> some View {
        let layout = tab.layout
        let shown = layout.zoomed.map { id in tab.orderedPanes.filter { $0.model.id == id } } ?? tab.orderedPanes
        ForEach(shown, id: \.model.id) { pane in
            let frame = frames[pane.model.id] ?? area
            paneView(pane)
                .frame(width: max(0, frame.width), height: max(0, frame.height))
                .position(x: frame.midX, y: frame.midY)
        }
        if layout.zoomed == nil {
            ForEach(layout.dividers(in: area, spacing: Self.spacing), id: \.path) { divider in
                SplitDividerHandle(tab: tab, divider: divider)
            }
        }
    }

    private func paneView(_ pane: TerminalTab) -> some View {
        let id = pane.model.id
        return PaneView(
            pane: pane, isFocused: tab.layout.focused == id,
            broadcast: tab.broadcast, isZoomed: tab.layout.zoomed == id,
            canSplit: tab.layout.canSplit,
            actions: PaneActions(
                close: { sessions.closePane(id, in: tab.id) },
                focus: {
                    tab.focus(id)
                    pane.view.window?.makeFirstResponder(pane.view)
                },
                broadcast: { sessions.toggleBroadcast() },
                zoom: { tab.toggleZoom(id) },
                split: { axis in
                    sessions.strip.select(.session(tab.id))
                    tab.focus(id)
                    sessions.split(axis)
                },
                moveToNewTab: { sessions.moveToNewTab(id, from: tab.id) },
                startDrag: {
                    sessions.dragging = .pane(id)
                    return NSItemProvider(object: PaneDragPayload.pane(id).text as NSString)
                }
            )
        )
    }
}

/// A drag over a pane, and where it would land.
struct PaneDrop: Equatable {
    var pane: UUID
    var target: PaneDropTarget
}

/// Follows a drag over the terminals, lights the zone under the pointer, and on drop moves
/// the tab or pane there. Only drags this window started count.
private struct PaneDropDelegate: DropDelegate {
    let tab: SessionTab
    let sessions: SessionManager
    let frames: [UUID: CGRect]
    @Binding var drop: PaneDrop?

    private var payload: PaneDragPayload? {
        guard let payload = sessions.dragging, sessions.accepts(payload, on: tab.id) else { return nil }
        return payload
    }

    func validateDrop(info: DropInfo) -> Bool {
        payload != nil && info.hasItemsConforming(to: [.utf8PlainText, .plainText])
    }

    func dropEntered(info: DropInfo) { update(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: drop == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { drop = nil }

    func performDrop(info: DropInfo) -> Bool {
        update(info)
        guard let expected = payload, let landing = drop,
            let provider = info.itemProviders(for: [.utf8PlainText, .plainText]).first
        else {
            drop = nil
            return false
        }
        drop = nil
        let tabId = tab.id
        let sessions = sessions
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            let text = (object as? NSString).map { String($0) }
            DispatchQueue.main.async {
                // The item has to be the drag this window started, not text from elsewhere.
                guard let text, PaneDragPayload(text: text) == expected else { return }
                sessions.drop(expected, on: tabId, at: landing.pane, target: landing.target)
            }
        }
        return true
    }

    private func update(_ info: DropInfo) {
        guard let payload else { return drop = nil }
        guard let hit = frames.first(where: { $0.value.contains(info.location) }), payload != .pane(hit.key),
            let target = PaneDropTarget.at(info.location, in: hit.value, allowsCenter: payload.allowsCenter)
        else { return drop = nil }
        let new = PaneDrop(pane: hit.key, target: target)
        if drop != new { drop = new }
    }
}

/// The part of a pane a drop would take, lit in the accent, with what it does.
private struct DropZoneHighlight: View {
    let target: PaneDropTarget
    let frame: CGRect
    @Environment(\.chrome) private var chrome

    private var label: (title: String, symbol: String) {
        switch target {
        case .edge(.left): ("Split Left", "rectangle.lefthalf.filled")
        case .edge(.right): ("Split Right", "rectangle.righthalf.filled")
        case .edge(.up): ("Split Up", "rectangle.tophalf.filled")
        case .edge(.down): ("Split Down", "rectangle.bottomhalf.filled")
        case .center: ("Swap Panes", "arrow.left.arrow.right")
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NK.radius.xl)
        shape
            .fill(chrome.accent.opacity(0.18))
            .overlay(shape.strokeBorder(chrome.accent, lineWidth: 2))
            .overlay {
                HStack(spacing: 6) {
                    Image(systemName: label.symbol)
                    Text(verbatim: label.title)
                }
                .font(NK.Fonts.bodyMedium)
                .foregroundStyle(chrome.onAccent)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(chrome.accent))
            }
            .frame(width: max(0, frame.width), height: max(0, frame.height))
            .position(x: frame.midX, y: frame.midY)
            .allowsHitTesting(false)
            .transition(.opacity)
            .animation(.easeOut(duration: 0.12), value: frame)
            .accessibilityHidden(true)
    }
}

/// The gap between two sides of a split: drag it to resize them, double-click it to make
/// them equal. It shows a thin line in the accent while the pointer is on it.
private struct SplitDividerHandle: View {
    static let space = "splitPanes"

    let tab: SessionTab
    let divider: SplitDivider
    @Environment(\.chrome) private var chrome
    @State private var hovering = false
    @State private var dragging = false

    private var isUpright: Bool { divider.axis == .horizontal }

    var body: some View {
        Color.clear
            .overlay {
                RoundedRectangle(cornerRadius: 1)
                    .fill(chrome.accent)
                    .frame(width: isUpright ? 2 : nil, height: isUpright ? nil : 2)
                    .padding(isUpright ? .vertical : .horizontal, 4)
                    .opacity(hovering || dragging ? 0.8 : 0)
                    .animation(.easeOut(duration: 0.12), value: hovering || dragging)
            }
            .contentShape(Rectangle())
            .frame(width: divider.frame.width, height: divider.frame.height)
            .position(x: divider.frame.midX, y: divider.frame.midY)
            .onHover { inside in
                hovering = inside
                if inside {
                    (isUpright ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        dragging = true
                        let position = isUpright ? value.location.x : value.location.y
                        let length = isUpright ? divider.container.width : divider.container.height
                        let ratio = tab.layout.clampedRatio(
                            divider.ratio(at: position, spacing: SessionPanesView.spacing), at: divider.path,
                            container: length, minimum: SessionPanesView.minimumPane,
                            spacing: SessionPanesView.spacing)
                        tab.setRatio(ratio, at: divider.path)
                    }
                    .onEnded { _ in dragging = false }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { tab.equalize(at: divider.path) })
            .help("Drag to resize. Double-click to make the panes equal.")
            .accessibilityElement()
            .accessibilityLabel("Pane divider")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Make Panes Equal") { tab.equalize(at: divider.path) }
    }
}

/// What a pane's header can do.
private struct PaneActions {
    let close: () -> Void
    let focus: () -> Void
    let broadcast: () -> Void
    let zoom: () -> Void
    let split: (PaneLayout.Axis) -> Void
    let moveToNewTab: () -> Void
    /// Dragging the header moves the pane: onto another pane's edge, or onto the tab strip.
    let startDrag: () -> NSItemProvider
}

/// One pane of a split tab, as Termius draws it: a header with the host, a menu and the
/// pane's buttons, then the terminal. The focused pane has a solid outline; while
/// broadcasting, the panes that receive its keys have a dashed one.
private struct PaneView: View {
    let pane: TerminalTab
    let isFocused: Bool
    let broadcast: Bool
    let isZoomed: Bool
    let canSplit: Bool
    let actions: PaneActions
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
                paneMenu
                Spacer(minLength: 4)
                if isFocused {
                    BroadcastPill(isOn: broadcast, action: actions.broadcast)
                    headerButton(
                        isZoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        help: isZoomed ? "Show All Panes" : "Maximize Pane", highlighted: false, action: actions.zoom)
                }
                headerButton("xmark", help: "Close Pane", highlighted: false, action: actions.close)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
            .onTapGesture(perform: actions.focus)
            .onDrag(actions.startDrag)
            .help("Drag to move this pane")
            TerminalSessionView(tab: pane, onClose: actions.close)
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

    /// The ⌄ after the host's name, as in Termius.
    private var paneMenu: some View {
        Menu {
            Button("Split Right") { actions.split(.horizontal) }
                .disabled(!canSplit)
            Button("Split Down") { actions.split(.vertical) }
                .disabled(!canSplit)
            Divider()
            Button("Move to New Tab", action: actions.moveToNewTab)
            Button(isZoomed ? "Show All Panes" : "Maximize Pane", action: actions.zoom)
            Divider()
            Button("Close Pane", action: actions.close)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(chrome.secondaryText)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Pane Actions")
        .accessibilityLabel("Pane Actions")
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

