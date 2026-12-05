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
}
