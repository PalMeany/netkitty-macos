import XCTest

@testable import NetKittyLogic

final class PaletteSearchTests: XCTestCase {
    func testRanking() throws {
        let prefix = try XCTUnwrap(PaletteSearch.score("web", in: "web-1"))
        let word = try XCTUnwrap(PaletteSearch.score("web", in: "prod web"))
        let inside = try XCTUnwrap(PaletteSearch.score("eb", in: "web"))
        let scattered = try XCTUnwrap(PaletteSearch.score("pdw", in: "prod web"))
        XCTAssertGreaterThan(prefix, word)
        XCTAssertGreaterThan(word, inside)
        XCTAssertGreaterThan(inside, scattered)
        XCTAssertNil(PaletteSearch.score("xyz", in: "prod web"))
        XCTAssertEqual(PaletteSearch.score("", in: "anything"), 0)
        XCTAssertNotNil(PaletteSearch.score("ZURICH", in: "Zürich gateway"))
    }

    func testBestFieldWins() {
        XCTAssertEqual(
            PaletteSearch.score("10.0", in: ["db", "10.0.0.5"]), PaletteSearch.score("10.0", in: "10.0.0.5"))
        XCTAssertNil(PaletteSearch.score("q", in: ["db", "10.0.0.5"]))
    }

    @MainActor
    func testRecentHostsKeepsTheNewestFirst() {
        let recent = RecentHosts(limit: 3)
        ["a", "b", "c", "a", "d"].forEach(recent.record)
        XCTAssertEqual(recent.ids, ["d", "a", "c"])
        recent.forget()
        XCTAssertTrue(recent.ids.isEmpty)
    }
}
