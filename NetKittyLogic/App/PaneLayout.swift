import Foundation

/// The panes of one session tab: side by side or stacked, one of them focused, and whether
/// keys typed in the focused one go to all of them.
struct PaneLayout: Equatable {
    enum Axis: Equatable {
        /// Side by side.
        case horizontal
        /// One above the other.
        case vertical
    }

    /// More would leave each terminal too small to use.
    static let maxPanes = 4

    private(set) var panes: [UUID]
    private(set) var focused: UUID
    var axis: Axis = .horizontal
    /// Keys typed in the focused pane go to every pane. Off again when one pane is left.
    var broadcast = false {
        didSet { if panes.count < 2 { broadcast = false } }
    }
    /// One pane blown up to the whole tab (Maximize); the others keep running behind it.
    private(set) var zoomed: UUID?

    enum Direction { case left, right, up, down }

    init(first: UUID) {
        panes = [first]
        focused = first
    }

    var isSplit: Bool { panes.count > 1 }
    var canSplit: Bool { panes.count < Self.maxPanes }

    /// Adds a pane after the focused one and focuses it. Splitting the other way turns the
    /// whole tab, as there is one row or one column.
    @discardableResult
    mutating func split(adding id: UUID, axis: Axis) -> Bool {
        guard canSplit, !panes.contains(id) else { return false }
        if panes.count == 1 { self.axis = axis }
        let index = panes.firstIndex(of: focused) ?? panes.count - 1
        panes.insert(id, at: index + 1)
        focused = id
        zoomed = nil
        return true
    }

    /// Removes a pane. Returns false for the last one, which closes the tab instead.
    @discardableResult
    mutating func remove(_ id: UUID) -> Bool {
        guard panes.count > 1, let index = panes.firstIndex(of: id) else { return false }
        panes.remove(at: index)
        if focused == id { focused = panes[min(index, panes.count - 1)] }
        if zoomed == id || panes.count < 2 { zoomed = nil }
        if panes.count < 2 { broadcast = false }
        return true
    }

    mutating func focus(_ id: UUID) {
        guard panes.contains(id) else { return }
        focused = id
        if zoomed != nil { zoomed = id }
    }

    /// Maximize, or back to the split. Only a split tab has anything to zoom.
    mutating func toggleZoom(_ id: UUID) {
        guard isSplit, panes.contains(id) else { return }
        zoomed = zoomed == id ? nil : id
        focused = id
    }

    /// ⌥⌘ and an arrow: the neighbour that way, if the panes run that way.
    mutating func focus(_ direction: Direction) {
        switch (axis, direction) {
        case (.horizontal, .left), (.vertical, .up): moveFocus(-1)
        case (.horizontal, .right), (.vertical, .down): moveFocus(1)
        default: break
        }
    }

    private mutating func moveFocus(_ delta: Int) {
        guard let index = panes.firstIndex(of: focused) else { return }
        let next = index + delta
        guard panes.indices.contains(next) else { return }
        focus(panes[next])
    }

    mutating func focusNext() { step(1) }
    mutating func focusPrevious() { step(-1) }

    private mutating func step(_ delta: Int) {
        guard let index = panes.firstIndex(of: focused) else { return }
        focused = panes[(index + delta + panes.count) % panes.count]
    }

    /// Where keys typed in `source` go.
    func targets(forInputFrom source: UUID) -> [UUID] {
        broadcast && source == focused ? panes : [source]
    }
}
