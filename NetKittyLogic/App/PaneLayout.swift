import CoreGraphics
import Foundation

/// The panes of one session tab: a tree of splits, one pane focused, and whether keys typed
/// in the focused one go to all of them.
struct PaneLayout: Equatable {
    typealias Axis = SplitAxis
    typealias Direction = PaneDirection

    /// Three by three. More would leave each terminal too small to use.
    static let maxPanes = 9

    private(set) var root: SplitNode<UUID>
    private(set) var focused: UUID
    /// Keys typed in the focused pane go to every pane. Off again when one pane is left.
    var broadcast = false {
        didSet { if !isSplit { broadcast = false } }
    }
    /// One pane blown up to the whole tab (Maximize); the others keep running behind it.
    private(set) var zoomed: UUID?

    init(first: UUID) {
        root = .leaf(first)
        focused = first
    }

    /// A saved or moved tree. `nil` if a pane is in it twice or it is too big.
    init?(root: SplitNode<UUID>, focused: UUID? = nil) {
        let panes = root.leaves
        guard Set(panes).count == panes.count, panes.count <= Self.maxPanes, let first = panes.first
        else { return nil }
        self.root = root
        self.focused = focused.flatMap { panes.contains($0) ? $0 : nil } ?? first
    }

    /// Left to right, top to bottom.
    var panes: [UUID] { root.leaves }
    var isSplit: Bool { !root.isLeaf }
    var canSplit: Bool { root.count < Self.maxPanes }

    /// What the tab's glyph shows.
    enum Shape: Equatable {
        case single, columns, rows, grid
    }

    var shape: Shape {
        switch root.axes {
        case []: .single
        case [.horizontal]: .columns
        case [.vertical]: .rows
        default: .grid
        }
    }

    // MARK: Adding and removing

    /// Splits the focused pane: the new one goes to its right, or below it, and is focused.
    @discardableResult
    mutating func split(adding id: UUID, axis: Axis) -> Bool {
        insert(.leaf(id), beside: focused, on: axis == .horizontal ? .right : .down)
    }

    /// Puts panes on one side of a pane, which gives up half its room. The new focused pane
    /// is `focus`, or the first of the new panes.
    @discardableResult
    mutating func insert(
        _ added: SplitNode<UUID>, beside target: UUID, on side: Direction, focus: UUID? = nil
    ) -> Bool {
        let new = added.leaves
        guard let path = path(to: target), root.count + new.count <= Self.maxPanes,
            Set(new).isDisjoint(with: panes), Set(new).count == new.count
        else { return false }
        let pane = SplitNode<UUID>.leaf(target)
        let split: SplitNode<UUID> = side.isLeading
            ? .split(side.axis, ratio: 0.5, added, pane) : .split(side.axis, ratio: 0.5, pane, added)
        root = root.replacing(at: path, with: split)
        focused = focus.flatMap { new.contains($0) ? $0 : nil } ?? new[0]
        zoomed = nil
        return true
    }

    /// Removes a pane, and its neighbour in the split takes the room. Returns false for the
    /// last one, which closes the tab instead.
    @discardableResult
    mutating func remove(_ id: UUID) -> Bool {
        guard isSplit, let path = path(to: id), let side = path.last else { return false }
        let parent = Array(path.dropLast())
        guard let sibling = root.node(at: parent + [side == .first ? .second : .first]) else { return false }
        root = root.replacing(at: parent, with: sibling)
        if focused == id {
            // The pane that was next to it, in the part that grew.
            focused = (side == .first ? sibling.leaves.first : sibling.leaves.last) ?? panes[0]
        }
        if zoomed == id || !isSplit { zoomed = nil }
        if !isSplit { broadcast = false }
        return true
    }

    /// Moves a pane of this tab next to another one.
    @discardableResult
    mutating func move(_ id: UUID, beside target: UUID, on side: Direction) -> Bool {
        guard id != target, panes.contains(id), panes.contains(target) else { return false }
        var moved = self
        guard moved.remove(id), moved.insert(.leaf(id), beside: target, on: side) else { return false }
        moved.broadcast = broadcast
        self = moved
        return true
    }

    /// Two panes trade places; the sizes stay where they are.
    @discardableResult
    mutating func swap(_ a: UUID, _ b: UUID) -> Bool {
        guard a != b, panes.contains(a), panes.contains(b) else { return false }
        root = root.map { $0 == a ? b : ($0 == b ? a : $0) }
        return true
    }

    // MARK: Sizes

    /// Moves a divider. The ratio stays inside `SplitNode.ratioRange`.
    mutating func setRatio(_ ratio: Double, at path: [SplitSide]) {
        guard case .split(let axis, _, let first, let second)? = root.node(at: path), ratio.isFinite else { return }
        let range = SplitNode<UUID>.ratioRange
        let clamped = min(max(ratio, range.lowerBound), range.upperBound)
        root = root.replacing(at: path, with: .split(axis, ratio: clamped, first, second))
    }

    /// Double-clicking a divider: the panes on both sides of it, and in every split inside
    /// them, get the same share.
    mutating func equalize(at path: [SplitSide] = []) {
        guard let node = root.node(at: path) else { return }
        root = root.replacing(at: path, with: node.equalized())
    }

    /// The ratio a divider can take when dragged towards `proposed`, keeping every pane at
    /// least `minimum`. `container` is the split's own length along its axis.
    func clampedRatio(
        _ proposed: Double, at path: [SplitSide], container: CGFloat, minimum: CGSize, spacing: CGFloat
    ) -> Double {
        guard case .split(let axis, let ratio, let first, let second)? = root.node(at: path) else { return proposed }
        let room = container - spacing
        guard room > 0, proposed.isFinite else { return ratio }
        let low = Double(first.minimumLength(along: axis, pane: minimum, spacing: spacing) / room)
        let high = 1 - Double(second.minimumLength(along: axis, pane: minimum, spacing: spacing) / room)
        let range = SplitNode<UUID>.ratioRange
        // Too small for both minimums: keep the divider where it is.
        guard low <= high else { return ratio }
        return min(max(proposed, max(low, range.lowerBound)), min(high, range.upperBound))
    }

    func frames(in rect: CGRect, spacing: CGFloat = 0) -> [UUID: CGRect] {
        Dictionary(uniqueKeysWithValues: root.frames(in: rect, spacing: spacing).map { ($0.leaf, $0.frame) })
    }

    func dividers(in rect: CGRect, spacing: CGFloat = 0) -> [SplitDivider] {
        root.dividers(in: rect, spacing: spacing)
    }

    // MARK: Focus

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

    /// ⌥⌘ and an arrow: the pane next to the focused one on that side, as they are drawn.
    mutating func focus(_ direction: Direction, in size: CGSize = CGSize(width: 1, height: 1)) {
        if let next = neighbour(of: focused, toward: direction, in: size) { focus(next) }
    }

    /// The pane that touches `id` on a side: the nearest one there that shares some of its
    /// edge, and of those the one that shares the most, then the top or left one.
    func neighbour(of id: UUID, toward direction: Direction, in size: CGSize = CGSize(width: 1, height: 1)) -> UUID? {
        let frames = root.frames(in: CGRect(origin: .zero, size: size))
        guard let source = frames.first(where: { $0.leaf == id })?.frame else { return nil }
        let epsilon = max(size.width, size.height) * 1e-6
        var best: (id: UUID, distance: CGFloat, overlap: CGFloat, start: CGFloat)?
        for (other, frame) in frames where other != id {
            let distance: CGFloat
            let overlap: CGFloat
            let start: CGFloat
            switch direction {
            case .left: distance = source.minX - frame.maxX
            case .right: distance = frame.minX - source.maxX
            case .up: distance = source.minY - frame.maxY
            case .down: distance = frame.minY - source.maxY
            }
            if direction.axis == .horizontal {
                overlap = min(source.maxY, frame.maxY) - max(source.minY, frame.minY)
                start = frame.minY
            } else {
                overlap = min(source.maxX, frame.maxX) - max(source.minX, frame.minX)
                start = frame.minX
            }
            guard distance >= -epsilon, overlap > epsilon else { continue }
            if let current = best {
                if distance > current.distance + epsilon { continue }
                if abs(distance - current.distance) <= epsilon {
                    if overlap < current.overlap - epsilon { continue }
                    if abs(overlap - current.overlap) <= epsilon, start >= current.start { continue }
                }
            }
            best = (other, distance, overlap, start)
        }
        return best?.id
    }

    mutating func focusNext() { step(1) }
    mutating func focusPrevious() { step(-1) }

    private mutating func step(_ delta: Int) {
        let panes = self.panes
        guard let index = panes.firstIndex(of: focused) else { return }
        focus(panes[(index + delta + panes.count) % panes.count])
    }

    /// Where keys typed in `source` go.
    func targets(forInputFrom source: UUID) -> [UUID] {
        broadcast && source == focused ? panes : [source]
    }

    private func path(to id: UUID) -> [SplitSide]? {
        root.path { $0 == id }
    }
}

/// Where something dragged over a pane would go.
enum PaneDropTarget: Equatable, Sendable {
    /// A new split on that side of the pane.
    case edge(PaneDirection)
    /// In the pane's place: the two trade places.
    case center

    /// The side whose edge the point is nearest, or the middle when `allowsCenter` and the
    /// point is in the inner third of both directions.
    static func at(_ point: CGPoint, in frame: CGRect, allowsCenter: Bool) -> PaneDropTarget? {
        guard frame.width > 0, frame.height > 0, frame.contains(point) else { return nil }
        let x = (point.x - frame.minX) / frame.width
        let y = (point.y - frame.minY) / frame.height
        if allowsCenter, (1.0 / 3...2.0 / 3).contains(x), (1.0 / 3...2.0 / 3).contains(y) {
            return .center
        }
        let distances: [(PaneDirection, CGFloat)] = [(.left, x), (.right, 1 - x), (.up, y), (.down, 1 - y)]
        return .edge(distances.min { $0.1 < $1.1 }!.0)
    }

    /// The part of the pane to light up: the half the new pane would take, or all of it.
    func highlight(in frame: CGRect) -> CGRect {
        switch self {
        case .center: frame
        case .edge(.left): CGRect(x: frame.minX, y: frame.minY, width: frame.width / 2, height: frame.height)
        case .edge(.right): CGRect(x: frame.midX, y: frame.minY, width: frame.width / 2, height: frame.height)
        case .edge(.up): CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height / 2)
        case .edge(.down): CGRect(x: frame.minX, y: frame.midY, width: frame.width, height: frame.height / 2)
        }
    }
}

/// What a drag inside the window carries: a session tab from the strip, or a pane by its
/// header. Sent as text, so that it rides the system's drag and drop.
enum PaneDragPayload: Equatable, Hashable, Sendable {
    case tab(UUID)
    case pane(UUID)

    private static let tabPrefix = "netkitty-tab:"
    private static let panePrefix = "netkitty-pane:"

    var text: String {
        switch self {
        case .tab(let id): Self.tabPrefix + id.uuidString
        case .pane(let id): Self.panePrefix + id.uuidString
        }
    }

    init?(text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix(Self.tabPrefix), let id = UUID(uuidString: String(text.dropFirst(Self.tabPrefix.count))) {
            self = .tab(id)
        } else if text.hasPrefix(Self.panePrefix),
            let id = UUID(uuidString: String(text.dropFirst(Self.panePrefix.count)))
        {
            self = .pane(id)
        } else {
            return nil
        }
    }

    /// A pane can trade places with another one; a whole tab only goes beside one.
    var allowsCenter: Bool {
        if case .pane = self { return true }
        return false
    }
}
