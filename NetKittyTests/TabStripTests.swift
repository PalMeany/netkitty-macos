import XCTest

@testable import NetKittyLogic

@MainActor
final class TabStripTests: XCTestCase {
    func testStartsOnVaultsWithThePinnedTabs() {
        let strip = TabStrip()
        XCTAssertEqual(strip.selection, .vaults)
        XCTAssertEqual(strip.all, [.vaults, .sftp])
    }

    func testAddingInsertsAfterTheShownSessionAndShowsIt() {
        let strip = TabStrip()
        let (a, b, c) = (UUID(), UUID(), UUID())
        strip.add(a)
        strip.add(b)
        strip.select(.session(a))
        strip.add(c)
        XCTAssertEqual(strip.sessions, [a, c, b])
        XCTAssertEqual(strip.selection, .session(c))
    }

    func testClosingTheShownTabGoesBackToTheLastShown() {
        let strip = TabStrip()
        let (a, b, c) = (UUID(), UUID(), UUID())
        strip.add(a)
        strip.add(b)
        strip.add(c)
        strip.select(.session(a))
        strip.select(.session(c))
        strip.remove(c)
        XCTAssertEqual(strip.selection, .session(a))
        strip.remove(b)
        XCTAssertEqual(strip.selection, .session(a), "closing a hidden tab keeps the shown one")
        strip.remove(a)
        XCTAssertEqual(strip.selection, .vaults)
    }

    func testNumbersAndCycling() {
        let strip = TabStrip()
        let (a, b) = (UUID(), UUID())
        strip.add(a)
        strip.add(b)
        strip.select(number: 1)
        XCTAssertEqual(strip.selection, .vaults)
        strip.select(number: 2)
        XCTAssertEqual(strip.selection, .sftp)
        strip.select(number: 3)
        XCTAssertEqual(strip.selection, .session(a))
        strip.select(number: 9)
        XCTAssertEqual(strip.selection, .session(b))
        strip.select(number: 7)
        XCTAssertEqual(strip.selection, .session(b), "a number past the end does nothing")
        strip.selectNext()
        XCTAssertEqual(strip.selection, .vaults, "wraps around")
        strip.selectPrevious()
        XCTAssertEqual(strip.selection, .session(b))
    }

    func testMove() {
        let strip = TabStrip()
        let (a, b, c) = (UUID(), UUID(), UUID())
        [a, b, c].forEach(strip.add)
        strip.move(c, to: 0)
        XCTAssertEqual(strip.sessions, [c, a, b])
        strip.move(c, to: 99)
        XCTAssertEqual(strip.sessions, [a, b, c])
    }

    func testSelectingAnUnknownSessionDoesNothing() {
        let strip = TabStrip()
        strip.select(.session(UUID()))
        XCTAssertEqual(strip.selection, .vaults)
    }
}
