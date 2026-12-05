import CoreGraphics
import Foundation

/// Which way a split runs.
enum SplitAxis: String, Codable, Equatable, Sendable {
    /// Side by side: the divider is upright.
    case horizontal
    /// One above the other: the divider lies flat.
    case vertical
}

/// A side of a pane: where focus moves, and where a dropped pane lands.
enum PaneDirection: String, CaseIterable, Equatable, Sendable {
    case left, right, up, down

    /// The split that puts something on this side.
    var axis: SplitAxis { self == .left || self == .right ? .horizontal : .vertical }

    /// Left and up come first in a split.
    var isLeading: Bool { self == .left || self == .up }
}

/// One branch of a split, on the way from the root to a node.
enum SplitSide: Equatable, Sendable {
    case first, second
}

/// Panes in nested splits: each split holds two nodes, along an axis, the first taking
/// `ratio` of the room. Live tabs keep pane IDs in it; saved workspaces keep hosts.
indirect enum SplitNode<Leaf> {
    case leaf(Leaf)
    case split(SplitAxis, ratio: Double, SplitNode, SplitNode)

    /// A divider can't go closer to an edge than this, whatever is asked.
    static var ratioRange: ClosedRange<Double> { 0.05...0.95 }

    /// Left to right, top to bottom.
    var leaves: [Leaf] {
        switch self {
        case .leaf(let leaf): [leaf]
        case .split(_, _, let first, let second): first.leaves + second.leaves
        }
    }

    var count: Int {
        switch self {
        case .leaf: 1
        case .split(_, _, let first, let second): first.count + second.count
        }
    }

    var isLeaf: Bool {
        if case .leaf = self { return true }
        return false
    }

    /// The axes the splits run along, for the tab's glyph.
    var axes: Set<SplitAxis> {
        switch self {
        case .leaf: []
        case .split(let axis, _, let first, let second): first.axes.union(second.axes).union([axis])
        }
    }

    func map<T>(_ transform: (Leaf) throws -> T) rethrows -> SplitNode<T> {
        switch self {
        case .leaf(let leaf): .leaf(try transform(leaf))
        case .split(let axis, let ratio, let first, let second):
            .split(axis, ratio: ratio, try first.map(transform), try second.map(transform))
        }
    }

    /// Drops the leaves `transform` has nothing for. A split that loses one side becomes its
    /// other side, which takes the room; `nil` when nothing is left.
    func compactMap<T>(_ transform: (Leaf) throws -> T?) rethrows -> SplitNode<T>? {
        switch self {
        case .leaf(let leaf):
            return try transform(leaf).map { .leaf($0) }
        case .split(let axis, let ratio, let first, let second):
            let kept = (try first.compactMap(transform), try second.compactMap(transform))
            switch kept {
            case (let first?, let second?): return .split(axis, ratio: ratio, first, second)
            case (let only?, nil), (nil, let only?): return only
            case (nil, nil): return nil
            }
        }
    }

    // MARK: Paths

    /// The node at the end of a path from the root.
    func node(at path: [SplitSide]) -> SplitNode? {
        guard let step = path.first else { return self }
        guard case .split(_, _, let first, let second) = self else { return nil }
        return (step == .first ? first : second).node(at: Array(path.dropFirst()))
    }

    /// This tree with the node at `path` replaced. A path that leads nowhere changes nothing.
    func replacing(at path: [SplitSide], with node: SplitNode) -> SplitNode {
        guard let step = path.first else { return node }
        guard case .split(let axis, let ratio, let first, let second) = self else { return self }
        let rest = Array(path.dropFirst())
        return step == .first
            ? .split(axis, ratio: ratio, first.replacing(at: rest, with: node), second)
            : .split(axis, ratio: ratio, first, second.replacing(at: rest, with: node))
    }

    /// The path to the first leaf that matches.
    func path(where matches: (Leaf) -> Bool) -> [SplitSide]? {
        switch self {
        case .leaf(let leaf):
            return matches(leaf) ? [] : nil
        case .split(_, _, let first, let second):
            if let path = first.path(where: matches) { return [.first] + path }
            if let path = second.path(where: matches) { return [.second] + path }
            return nil
        }
    }

    // MARK: Sizes

    /// How many panes sit in a row along an axis: what an equal share is counted in.
    func weight(along axis: SplitAxis) -> Int {
        switch self {
        case .leaf: return 1
        case .split(let own, _, let first, let second):
            let pair = (first.weight(along: axis), second.weight(along: axis))
            return own == axis ? pair.0 + pair.1 : max(pair.0, pair.1)
        }
    }

    /// Every divider in this subtree placed so that the panes in a row are the same size.
    func equalized() -> SplitNode {
        guard case .split(let axis, _, let first, let second) = self else { return self }
        let a = Double(first.weight(along: axis)), b = Double(second.weight(along: axis))
        return .split(axis, ratio: a / (a + b), first.equalized(), second.equalized())
    }

    /// The smallest length this subtree fits in along an axis, with every pane at least
    /// `minimum` and `spacing` between neighbours.
    func minimumLength(along axis: SplitAxis, pane minimum: CGSize, spacing: CGFloat) -> CGFloat {
        switch self {
        case .leaf:
            return axis == .horizontal ? minimum.width : minimum.height
        case .split(let own, _, let first, let second):
            let a = first.minimumLength(along: axis, pane: minimum, spacing: spacing)
            let b = second.minimumLength(along: axis, pane: minimum, spacing: spacing)
            return own == axis ? a + b + spacing : max(a, b)
        }
    }

    // MARK: Geometry

    /// Where each pane goes in a rectangle, with `spacing` between neighbours.
    func frames(in rect: CGRect, spacing: CGFloat = 0) -> [(leaf: Leaf, frame: CGRect)] {
        switch self {
        case .leaf(let leaf):
            return [(leaf, rect)]
        case .split(let axis, let ratio, let first, let second):
            let (a, _, b) = Self.divide(rect, axis: axis, ratio: ratio, spacing: spacing)
            return first.frames(in: a, spacing: spacing) + second.frames(in: b, spacing: spacing)
        }
    }

    /// The dividers between panes, each with the path to its split.
    func dividers(in rect: CGRect, spacing: CGFloat = 0, at path: [SplitSide] = []) -> [SplitDivider] {
        guard case .split(let axis, let ratio, let first, let second) = self else { return [] }
        let (a, gap, b) = Self.divide(rect, axis: axis, ratio: ratio, spacing: spacing)
        return [SplitDivider(path: path, axis: axis, frame: gap, container: rect)]
            + first.dividers(in: a, spacing: spacing, at: path + [.first])
            + second.dividers(in: b, spacing: spacing, at: path + [.second])
    }

    private static func divide(
        _ rect: CGRect, axis: SplitAxis, ratio: Double, spacing: CGFloat
    ) -> (CGRect, CGRect, CGRect) {
        let length = axis == .horizontal ? rect.width : rect.height
        let room = max(0, length - spacing)
        let firstLength = room * CGFloat(ratio)
        switch axis {
        case .horizontal:
            return (
                CGRect(x: rect.minX, y: rect.minY, width: firstLength, height: rect.height),
                CGRect(x: rect.minX + firstLength, y: rect.minY, width: length - room, height: rect.height),
                CGRect(x: rect.minX + firstLength + (length - room), y: rect.minY,
                       width: room - firstLength, height: rect.height)
            )
        case .vertical:
            return (
                CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: firstLength),
                CGRect(x: rect.minX, y: rect.minY + firstLength, width: rect.width, height: length - room),
                CGRect(x: rect.minX, y: rect.minY + firstLength + (length - room),
                       width: rect.width, height: room - firstLength)
            )
        }
    }
}

extension SplitNode: Equatable where Leaf: Equatable {}
extension SplitNode: Sendable where Leaf: Sendable {}

/// The gap between the two sides of a split, which drags to resize them.
struct SplitDivider: Equatable, Sendable {
    let path: [SplitSide]
    let axis: SplitAxis
    /// The gap itself.
    let frame: CGRect
    /// The whole split, both sides and the gap.
    let container: CGRect

    /// The ratio that puts the divider's middle at `position`, measured along its axis in
    /// the same space as `container`.
    func ratio(at position: CGFloat, spacing: CGFloat) -> Double {
        let start = axis == .horizontal ? container.minX : container.minY
        let length = axis == .horizontal ? container.width : container.height
        let room = length - spacing
        guard room > 0 else { return 0.5 }
        return Double((position - start - spacing / 2) / room)
    }
}

/// Saved as `{"pane": …}` or `{"split": {"axis", "ratio", "first", "second"}}`, so that the
/// file reads plainly and stays the same across Swift versions.
extension SplitNode: Codable where Leaf: Codable {
    private enum CodingKeys: String, CodingKey { case pane, split }
    private enum SplitKeys: String, CodingKey { case axis, ratio, first, second }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let leaf = try container.decodeIfPresent(Leaf.self, forKey: .pane) {
            self = .leaf(leaf)
            return
        }
        let split = try container.nestedContainer(keyedBy: SplitKeys.self, forKey: .split)
        let ratio = try split.decode(Double.self, forKey: .ratio)
        guard ratio.isFinite else {
            throw DecodingError.dataCorruptedError(forKey: .ratio, in: split, debugDescription: "not a number")
        }
        self = .split(
            try split.decode(SplitAxis.self, forKey: .axis),
            ratio: min(max(ratio, Self.ratioRange.lowerBound), Self.ratioRange.upperBound),
            try split.decode(SplitNode.self, forKey: .first),
            try split.decode(SplitNode.self, forKey: .second))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .leaf(let leaf):
            try container.encode(leaf, forKey: .pane)
        case .split(let axis, let ratio, let first, let second):
            var split = container.nestedContainer(keyedBy: SplitKeys.self, forKey: .split)
            try split.encode(axis, forKey: .axis)
            try split.encode(ratio, forKey: .ratio)
            try split.encode(first, forKey: .first)
            try split.encode(second, forKey: .second)
        }
    }
}
