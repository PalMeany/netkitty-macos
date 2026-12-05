import CoreGraphics
import XCTest

@testable import NetKittyLogic

final class PaneLayoutTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()

    /// a | b on top, c | d below: split right, then each one down.
    private func grid() -> PaneLayout {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.focus(a)
        layout.split(adding: c, axis: .vertical)
        layout.focus(b)
        layout.split(adding: d, axis: .vertical)
        return layout
    }

    func testStartsWithOnePaneAndNoBroadcast() {
        var layout = PaneLayout(first: a)
        XCTAssertFalse(layout.isSplit)
        XCTAssertEqual(layout.shape, .single)
        layout.broadcast = true
        XCTAssertFalse(layout.broadcast, "one pane has nobody to broadcast to")
        XCTAssertEqual(layout.targets(forInputFrom: a), [a])
    }

    func testSplitTheFocusedPaneRightOrDown() {
        var layout = PaneLayout(first: a)
        XCTAssertTrue(layout.split(adding: b, axis: .vertical))
        XCTAssertEqual(layout.root, .split(.vertical, ratio: 0.5, .leaf(a), .leaf(b)))
        XCTAssertEqual(layout.focused, b)
        XCTAssertEqual(layout.shape, .rows)
        layout.focus(a)
        layout.split(adding: c, axis: .horizontal)
        XCTAssertEqual(
            layout.root,
            .split(.vertical, ratio: 0.5, .split(.horizontal, ratio: 0.5, .leaf(a), .leaf(c)), .leaf(b)),
            "only the focused pane is split; the other keeps its room")
        XCTAssertEqual(layout.panes, [a, c, b])
        XCTAssertEqual(layout.focused, c)
        XCTAssertEqual(layout.shape, .grid)
        XCTAssertFalse(layout.split(adding: c, axis: .vertical), "no pane twice")
    }

    func testAGridIsTwoByTwo() {
        let layout = grid()
        XCTAssertEqual(layout.panes, [a, c, b, d])
        let frames = layout.frames(in: CGRect(x: 0, y: 0, width: 200, height: 100))
        XCTAssertEqual(frames[a], CGRect(x: 0, y: 0, width: 100, height: 50))
        XCTAssertEqual(frames[c], CGRect(x: 0, y: 50, width: 100, height: 50))
        XCTAssertEqual(frames[b], CGRect(x: 100, y: 0, width: 100, height: 50))
        XCTAssertEqual(frames[d], CGRect(x: 100, y: 50, width: 100, height: 50))
    }

    func testFramesLeaveSpacingBetweenPanes() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        let frames = layout.frames(in: CGRect(x: 10, y: 0, width: 208, height: 100), spacing: 8)
        XCTAssertEqual(frames[a], CGRect(x: 10, y: 0, width: 100, height: 100))
        XCTAssertEqual(frames[b], CGRect(x: 118, y: 0, width: 100, height: 100))
        let dividers = layout.dividers(in: CGRect(x: 10, y: 0, width: 208, height: 100), spacing: 8)
        XCTAssertEqual(dividers.count, 1)
        XCTAssertEqual(dividers[0].frame, CGRect(x: 110, y: 0, width: 8, height: 100))
        XCTAssertEqual(dividers[0].path, [])
        XCTAssertEqual(dividers[0].ratio(at: 114, spacing: 8), 0.5, accuracy: 1e-9)
        XCTAssertEqual(dividers[0].ratio(at: 64, spacing: 8), 0.25, accuracy: 1e-9)
    }

    func testDividersCarryThePathToTheirSplit() {
        let layout = grid()
        let dividers = layout.dividers(in: CGRect(x: 0, y: 0, width: 200, height: 100))
        XCTAssertEqual(dividers.map(\.path), [[], [.first], [.second]])
        XCTAssertEqual(dividers.map(\.axis), [.horizontal, .vertical, .vertical])
        XCTAssertEqual(dividers[2].container, CGRect(x: 100, y: 0, width: 100, height: 100))
    }

    func testStopsAtNinePanes() {
        var layout = PaneLayout(first: a)
        for _ in 1..<PaneLayout.maxPanes { XCTAssertTrue(layout.split(adding: UUID(), axis: .horizontal)) }
        XCTAssertFalse(layout.canSplit)
        XCTAssertFalse(layout.split(adding: e, axis: .vertical))
        XCTAssertEqual(layout.panes.count, PaneLayout.maxPanes)
    }

    func testClosingAPaneGivesItsRoomToTheOtherSide() {
        var layout = grid()
        layout.setRatio(0.7, at: [])
        layout.focus(c)
        XCTAssertTrue(layout.remove(c))
        XCTAssertEqual(layout.root, .split(.horizontal, ratio: 0.7, .leaf(a), .split(.vertical, ratio: 0.5, .leaf(b), .leaf(d))))
        XCTAssertEqual(layout.focused, a, "the pane that grew takes focus")
        layout.focus(b)
        XCTAssertTrue(layout.remove(a))
        XCTAssertEqual(layout.root, .split(.vertical, ratio: 0.5, .leaf(b), .leaf(d)))
        XCTAssertEqual(layout.focused, b, "closing a pane that is not focused keeps focus")
    }

    func testClosingTheFirstSideFocusesTheNearestPaneOfTheSecond() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .horizontal)
        layout.focus(a)
        layout.remove(a)
        XCTAssertEqual(layout.focused, b, "b was next to a, c is further away")
    }

    func testRemovingEndsBroadcastAtOnePane() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .horizontal)
        layout.broadcast = true
        XCTAssertTrue(layout.remove(c))
        XCTAssertEqual(layout.focused, b)
        XCTAssertTrue(layout.broadcast)
        XCTAssertTrue(layout.remove(a))
        XCTAssertFalse(layout.broadcast)
        XCTAssertFalse(layout.remove(b), "the last pane closes the tab instead")
        XCTAssertFalse(layout.remove(e), "an unknown pane is ignored")
    }

    func testFocusCyclesInReadingOrder() {
        var layout = grid()
        layout.focus(a)
        layout.focusNext()
        XCTAssertEqual(layout.focused, c)
        layout.focusNext()
        layout.focusNext()
        layout.focusNext()
        XCTAssertEqual(layout.focused, a, "wraps around")
        layout.focusPrevious()
        XCTAssertEqual(layout.focused, d)
        layout.focus(e)
        XCTAssertEqual(layout.focused, d, "an unknown pane is ignored")
    }

    func testBroadcastSendsOnlyWhatTheFocusedPaneTypes() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.broadcast = true
        XCTAssertEqual(layout.targets(forInputFrom: b), [a, b])
        // A pane that is not focused only answers for itself, such as a terminal's reply
        // to a status query.
        XCTAssertEqual(layout.targets(forInputFrom: a), [a])
    }

    func testMaximizeShowsOnePaneUntilToggledOrSplit() {
        var layout = PaneLayout(first: a)
        layout.toggleZoom(a)
        XCTAssertNil(layout.zoomed, "one pane has nothing to zoom")
        layout.split(adding: b, axis: .horizontal)
        layout.toggleZoom(a)
        XCTAssertEqual(layout.zoomed, a)
        XCTAssertEqual(layout.focused, a)
        layout.focus(b)
        XCTAssertEqual(layout.zoomed, b, "moving focus while zoomed shows that pane")
        layout.toggleZoom(b)
        XCTAssertNil(layout.zoomed)
        layout.toggleZoom(b)
        layout.split(adding: c, axis: .vertical)
        XCTAssertNil(layout.zoomed, "a new pane brings the split back")
        layout.toggleZoom(c)
        layout.remove(c)
        XCTAssertNil(layout.zoomed)
    }

    // MARK: Moving focus by geometry

    func testArrowsInARow() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .horizontal)
        layout.focus(.left)
        XCTAssertEqual(layout.focused, b)
        layout.focus(.left)
        layout.focus(.left)
        XCTAssertEqual(layout.focused, a, "the edge stops it")
        layout.focus(.down)
        XCTAssertEqual(layout.focused, a, "side by side, up and down do nothing")
        layout.focus(.right)
        XCTAssertEqual(layout.focused, b)
    }

    func testArrowsInAGrid() {
        var layout = grid()
        layout.focus(a)
        layout.focus(.down)
        XCTAssertEqual(layout.focused, c)
        layout.focus(.right)
        XCTAssertEqual(layout.focused, d)
        layout.focus(.up)
        XCTAssertEqual(layout.focused, b)
        layout.focus(.left)
        XCTAssertEqual(layout.focused, a)
        layout.focus(.up)
        XCTAssertEqual(layout.focused, a)
    }

    func testArrowsAcrossPanesOfDifferentSizes() {
        // a on the left the whole height; b above c on the right.
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .vertical)
        XCTAssertEqual(layout.neighbour(of: a, toward: .right), b, "a tie goes to the top one")
        XCTAssertEqual(layout.neighbour(of: c, toward: .left), a)
        XCTAssertEqual(layout.neighbour(of: b, toward: .left), a)
        XCTAssertNil(layout.neighbour(of: a, toward: .down))
        // Move the right column's divider up: c now shares more of a's edge.
        layout.setRatio(0.3, at: [.second])
        XCTAssertEqual(layout.neighbour(of: a, toward: .right), c, "the one that shares more of the edge")
    }

    func testArrowsSkipPanesThatDoNotShareTheEdge() {
        // Top row a | b; below it c the full width, then d | e at the bottom.
        let root: SplitNode<UUID> = .split(
            .vertical, ratio: 0.33,
            .split(.horizontal, ratio: 0.5, .leaf(a), .leaf(b)),
            .split(.vertical, ratio: 0.5, .leaf(c), .split(.horizontal, ratio: 0.8, .leaf(d), .leaf(e))))
        var layout = PaneLayout(root: root, focused: e)!
        layout.focus(.up)
        XCTAssertEqual(layout.focused, c, "the pane right above, not the top row")
        layout.focus(.up)
        XCTAssertEqual(layout.focused, a)
        layout.focus(b)
        layout.focus(.down)
        XCTAssertEqual(layout.focused, c)
        layout.focus(.down)
        XCTAssertEqual(layout.focused, d, "the leftmost of the two below")
        XCTAssertEqual(layout.neighbour(of: d, toward: .right), e)
    }

    func testArrowsUseTheRealSizeWhenGiven() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.focus(.left, in: CGSize(width: 1600, height: 900))
        XCTAssertEqual(layout.focused, a)
    }

    // MARK: Ratios

    func testDraggingADividerKeepsEveryPaneAboveTheMinimum() {
        let layout = grid()
        let minimum = CGSize(width: 100, height: 60)
        // 400 wide with 8 between: each side needs 100.
        XCTAssertEqual(layout.clampedRatio(0.1, at: [], container: 408, minimum: minimum, spacing: 8), 0.25, accuracy: 1e-9)
        XCTAssertEqual(layout.clampedRatio(0.9, at: [], container: 408, minimum: minimum, spacing: 8), 0.75, accuracy: 1e-9)
        XCTAssertEqual(layout.clampedRatio(0.6, at: [], container: 408, minimum: minimum, spacing: 8), 0.6, accuracy: 1e-9)
        XCTAssertEqual(
            layout.clampedRatio(0.2, at: [], container: 150, minimum: minimum, spacing: 8), 0.5,
            "too small for both: the divider stays")
    }

    func testTheMinimumCountsEveryPaneInARow() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .horizontal)
        // a | (b | c): the right side needs two panes and a gap.
        let ratio = layout.clampedRatio(0.9, at: [], container: 1008, minimum: CGSize(width: 100, height: 50), spacing: 8)
        XCTAssertEqual(ratio, 1 - 208.0 / 1000, accuracy: 1e-9)
        XCTAssertEqual(layout.root.minimumLength(along: .vertical, pane: CGSize(width: 100, height: 50), spacing: 8), 50)
    }

    func testSetRatioStaysInRange() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.setRatio(2, at: [])
        XCTAssertEqual(layout.root, .split(.horizontal, ratio: 0.95, .leaf(a), .leaf(b)))
        layout.setRatio(.nan, at: [])
        XCTAssertEqual(layout.root, .split(.horizontal, ratio: 0.95, .leaf(a), .leaf(b)))
        layout.setRatio(0.3, at: [.first])
        XCTAssertEqual(layout.root, .split(.horizontal, ratio: 0.95, .leaf(a), .leaf(b)), "a pane has no divider")
    }

    func testEqualizeGivesEveryPaneInARowTheSameShare() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .horizontal)
        layout.split(adding: d, axis: .vertical)
        // a | (b | (c / d)): three columns.
        layout.equalize()
        let frames = layout.frames(in: CGRect(x: 0, y: 0, width: 300, height: 100))
        XCTAssertEqual(frames[a]!.width, 100, accuracy: 1e-9)
        XCTAssertEqual(frames[b]!.width, 100, accuracy: 1e-9)
        XCTAssertEqual(frames[c]!.width, 100, accuracy: 1e-9)
        XCTAssertEqual(frames[d]!.height, 50, accuracy: 1e-9)
    }

    func testEqualizeOnlyTouchesTheSplitUnderTheDivider() {
        var layout = grid()
        layout.setRatio(0.8, at: [])
        layout.setRatio(0.2, at: [.first])
        layout.setRatio(0.3, at: [.second])
        layout.equalize(at: [.first])
        XCTAssertEqual(
            layout.root,
            .split(.horizontal, ratio: 0.8, .split(.vertical, ratio: 0.5, .leaf(a), .leaf(c)),
                   .split(.vertical, ratio: 0.3, .leaf(b), .leaf(d))))
    }

    // MARK: Moving panes

    func testInsertPutsPanesOnTheChosenSide() {
        for (side, expected) in [
            (PaneDirection.left, SplitNode<UUID>.split(.horizontal, ratio: 0.5, .leaf(b), .leaf(a))),
            (.right, .split(.horizontal, ratio: 0.5, .leaf(a), .leaf(b))),
            (.up, .split(.vertical, ratio: 0.5, .leaf(b), .leaf(a))),
            (.down, .split(.vertical, ratio: 0.5, .leaf(a), .leaf(b))),
        ] {
            var layout = PaneLayout(first: a)
            XCTAssertTrue(layout.insert(.leaf(b), beside: a, on: side))
            XCTAssertEqual(layout.root, expected, "\(side)")
            XCTAssertEqual(layout.focused, b)
        }
    }

    func testInsertingASplitTabKeepsItsLayout() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        let other: SplitNode<UUID> = .split(.vertical, ratio: 0.3, .leaf(c), .leaf(d))
        XCTAssertTrue(layout.insert(other, beside: b, on: .down, focus: d))
        XCTAssertEqual(
            layout.root,
            .split(.horizontal, ratio: 0.5, .leaf(a), .split(.vertical, ratio: 0.5, .leaf(b), other)))
        XCTAssertEqual(layout.focused, d)
        XCTAssertFalse(layout.insert(.leaf(c), beside: a, on: .left), "a pane that is already here")
        XCTAssertFalse(layout.insert(.leaf(e), beside: UUID(), on: .left), "next to nothing")
    }

    func testInsertRefusesWhatWouldGoPastTheLimit() {
        var layout = PaneLayout(first: a)
        for _ in 2..<PaneLayout.maxPanes { layout.split(adding: UUID(), axis: .horizontal) }
        XCTAssertFalse(layout.insert(.split(.vertical, ratio: 0.5, .leaf(b), .leaf(c)), beside: a, on: .up))
        XCTAssertTrue(layout.insert(.leaf(b), beside: a, on: .up))
    }

    func testMoveAPaneWithinTheTab() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.split(adding: c, axis: .horizontal)
        layout.broadcast = true
        XCTAssertTrue(layout.move(a, beside: c, on: .down))
        XCTAssertEqual(
            layout.root, .split(.horizontal, ratio: 0.5, .leaf(b), .split(.vertical, ratio: 0.5, .leaf(c), .leaf(a))))
        XCTAssertEqual(layout.focused, a)
        XCTAssertTrue(layout.broadcast)
        XCTAssertFalse(layout.move(a, beside: a, on: .left))
    }

    func testMovingOneOfTwoPanesKeepsBroadcast() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.broadcast = true
        XCTAssertTrue(layout.move(b, beside: a, on: .up))
        XCTAssertEqual(layout.root, .split(.vertical, ratio: 0.5, .leaf(b), .leaf(a)))
        XCTAssertTrue(layout.broadcast)
    }

    func testSwapKeepsTheSizes() {
        var layout = grid()
        layout.setRatio(0.7, at: [])
        layout.focus(a)
        XCTAssertTrue(layout.swap(a, d))
        XCTAssertEqual(
            layout.root,
            .split(.horizontal, ratio: 0.7, .split(.vertical, ratio: 0.5, .leaf(d), .leaf(c)),
                   .split(.vertical, ratio: 0.5, .leaf(b), .leaf(a))))
        XCTAssertEqual(layout.focused, a, "focus follows the pane, wherever it went")
        XCTAssertFalse(layout.swap(a, e))
    }

    func testARestoredTreeIsChecked() {
        XCTAssertNil(PaneLayout(root: .split(.horizontal, ratio: 0.5, .leaf(a), .leaf(a))), "a pane twice")
        let layout = PaneLayout(root: .split(.horizontal, ratio: 0.5, .leaf(a), .leaf(b)), focused: e)
        XCTAssertEqual(layout?.focused, a, "an unknown focus falls back to the first pane")
        XCTAssertEqual(PaneLayout(root: .split(.horizontal, ratio: 0.5, .leaf(a), .leaf(b)), focused: b)?.focused, b)
    }

    // MARK: Drop zones

    func testDropZonesAreTheNearestEdge() {
        let frame = CGRect(x: 100, y: 0, width: 400, height: 200)
        XCTAssertEqual(PaneDropTarget.at(CGPoint(x: 110, y: 100), in: frame, allowsCenter: false), .edge(.left))
        XCTAssertEqual(PaneDropTarget.at(CGPoint(x: 490, y: 100), in: frame, allowsCenter: false), .edge(.right))
        XCTAssertEqual(PaneDropTarget.at(CGPoint(x: 300, y: 10), in: frame, allowsCenter: false), .edge(.up))
        XCTAssertEqual(PaneDropTarget.at(CGPoint(x: 300, y: 190), in: frame, allowsCenter: false), .edge(.down))
        XCTAssertEqual(
            PaneDropTarget.at(CGPoint(x: 300, y: 100), in: frame, allowsCenter: false), .edge(.left),
            "the middle still goes somewhere")
        XCTAssertNil(PaneDropTarget.at(CGPoint(x: 50, y: 100), in: frame, allowsCenter: false), "outside the pane")
    }

    func testTheMiddleSwapsWhenAllowed() {
        let frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        XCTAssertEqual(PaneDropTarget.at(CGPoint(x: 150, y: 150), in: frame, allowsCenter: true), .center)
        XCTAssertEqual(PaneDropTarget.at(CGPoint(x: 150, y: 20), in: frame, allowsCenter: true), .edge(.up))
    }

    func testDropHighlightIsTheHalfTheNewPaneTakes() {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        XCTAssertEqual(PaneDropTarget.edge(.right).highlight(in: frame), CGRect(x: 200, y: 0, width: 200, height: 200))
        XCTAssertEqual(PaneDropTarget.edge(.up).highlight(in: frame), CGRect(x: 0, y: 0, width: 400, height: 100))
        XCTAssertEqual(PaneDropTarget.center.highlight(in: frame), frame)
    }
}

final class PaneDragPayloadTests: XCTestCase {
    func testRoundTripsAsText() {
        let id = UUID()
        for payload in [PaneDragPayload.tab(id), .pane(id)] {
            XCTAssertEqual(PaneDragPayload(text: payload.text), payload)
        }
        XCTAssertEqual(PaneDragPayload(text: " \(PaneDragPayload.tab(id).text)\n"), .tab(id))
        XCTAssertTrue(PaneDragPayload.pane(id).allowsCenter)
        XCTAssertFalse(PaneDragPayload.tab(id).allowsCenter)
    }

    func testOtherTextIsNotAPayload() {
        for text in ["", "hello", UUID().uuidString, "netkitty-tab:", "netkitty-pane:not-a-uuid", "netkitty-window:\(UUID())"] {
            XCTAssertNil(PaneDragPayload(text: text), text)
        }
    }
}

final class SplitTreeTests: XCTestCase {
    func testCompactMapGivesTheRoomToTheSibling() {
        let tree: SplitNode<String> = .split(
            .horizontal, ratio: 0.3, .leaf("a"), .split(.vertical, ratio: 0.6, .leaf("b"), .leaf("c")))
        XCTAssertEqual(
            tree.compactMap { $0 == "b" ? nil : $0 },
            .split(.horizontal, ratio: 0.3, .leaf("a"), .leaf("c")))
        XCTAssertEqual(tree.compactMap { $0 == "a" ? $0 : nil }, .leaf("a"))
        XCTAssertNil(tree.compactMap { _ -> String? in nil })
        XCTAssertEqual(tree.map { $0.uppercased() }.leaves, ["A", "B", "C"])
    }

    func testCodableRoundTripAndPlainFormat() throws {
        let tree: SplitNode<String> = .split(.vertical, ratio: 0.25, .leaf("a"), .leaf("b"))
        let data = try JSONEncoder().encode(tree)
        XCTAssertEqual(try JSONDecoder().decode(SplitNode<String>.self, from: data), tree)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"axis\":\"vertical\""), json)
        XCTAssertTrue(json.contains("\"pane\":\"a\""), json)
    }

    func testDecodingClampsRatiosAndRejectsJunk() throws {
        let wild = #"{"split":{"axis":"horizontal","ratio":7,"first":{"pane":"a"},"second":{"pane":"b"}}}"#
        XCTAssertEqual(
            try JSONDecoder().decode(SplitNode<String>.self, from: Data(wild.utf8)),
            .split(.horizontal, ratio: 0.95, .leaf("a"), .leaf("b")))
        for junk in [#"{"split":{"axis":"diagonal","ratio":0.5,"first":{"pane":"a"},"second":{"pane":"b"}}}"#, "{}", "[]"] {
            XCTAssertThrowsError(try JSONDecoder().decode(SplitNode<String>.self, from: Data(junk.utf8)), junk)
        }
    }

    func testWeightCountsPanesInARow() {
        let tree: SplitNode<Int> = .split(
            .horizontal, ratio: 0.5, .split(.vertical, ratio: 0.5, .leaf(1), .leaf(2)),
            .split(.horizontal, ratio: 0.5, .leaf(3), .leaf(4)))
        XCTAssertEqual(tree.weight(along: .horizontal), 3)
        XCTAssertEqual(tree.weight(along: .vertical), 2)
        XCTAssertEqual(tree.count, 4)
        XCTAssertEqual(tree.axes, [.horizontal, .vertical])
    }

    func testPathsReachNodes() {
        let tree: SplitNode<Int> = .split(.horizontal, ratio: 0.5, .leaf(1), .split(.vertical, ratio: 0.5, .leaf(2), .leaf(3)))
        XCTAssertEqual(tree.path { $0 == 3 }, [.second, .second])
        XCTAssertEqual(tree.node(at: [.second, .first]), .leaf(2))
        XCTAssertNil(tree.node(at: [.first, .first]))
        XCTAssertEqual(tree.replacing(at: [.first, .second], with: .leaf(9)), tree, "a path to nowhere changes nothing")
    }
}
