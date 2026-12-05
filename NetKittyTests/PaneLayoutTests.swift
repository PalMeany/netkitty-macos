import XCTest

@testable import NetKittyLogic

final class PaneLayoutTests: XCTestCase {
    private let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()

    func testStartsWithOnePaneAndNoBroadcast() {
        var layout = PaneLayout(first: a)
        XCTAssertFalse(layout.isSplit)
        layout.broadcast = true
        XCTAssertFalse(layout.broadcast, "one pane has nobody to broadcast to")
        XCTAssertEqual(layout.targets(forInputFrom: a), [a])
    }

    func testSplitInsertsAfterTheFocusedPaneAndFocusesIt() {
        var layout = PaneLayout(first: a)
        XCTAssertTrue(layout.split(adding: b, axis: .vertical))
        XCTAssertEqual(layout.axis, .vertical)
        layout.focus(a)
        layout.split(adding: c, axis: .horizontal)
        XCTAssertEqual(layout.panes, [a, c, b])
        XCTAssertEqual(layout.focused, c)
        XCTAssertEqual(layout.axis, .vertical, "a split tab keeps its direction")
        XCTAssertFalse(layout.split(adding: c, axis: .vertical), "no pane twice")
    }

    func testStopsAtFourPanes() {
        var layout = PaneLayout(first: a)
        [b, c, d].forEach { layout.split(adding: $0, axis: .horizontal) }
        XCTAssertFalse(layout.canSplit)
        XCTAssertFalse(layout.split(adding: e, axis: .horizontal))
        XCTAssertEqual(layout.panes.count, PaneLayout.maxPanes)
    }

    func testRemovingFocusesANeighbourAndEndsBroadcastAtOnePane() {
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
    }

    func testFocusCycles() {
        var layout = PaneLayout(first: a)
        layout.split(adding: b, axis: .horizontal)
        layout.focusNext()
        XCTAssertEqual(layout.focused, a)
        layout.focusPrevious()
        XCTAssertEqual(layout.focused, b)
        layout.focus(e)
        XCTAssertEqual(layout.focused, b, "an unknown pane is ignored")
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
        layout.split(adding: c, axis: .horizontal)
        XCTAssertNil(layout.zoomed, "a new pane brings the split back")
        layout.toggleZoom(c)
        layout.remove(c)
        XCTAssertNil(layout.zoomed)
    }

    func testArrowsMoveAlongTheAxisOnly() {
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
}
