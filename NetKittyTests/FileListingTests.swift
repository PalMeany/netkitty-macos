import XCTest

@testable import NetKittyLogic

final class FileListingTests: XCTestCase {
    private typealias Row = FileListing.Row
    private let rows = [
        Row(name: "b.txt", isDirectory: false, modified: Date(timeIntervalSince1970: 30), size: 10),
        Row(name: "a.log", isDirectory: false, modified: Date(timeIntervalSince1970: 10), size: 500),
        Row(name: "src", isDirectory: true, modified: Date(timeIntervalSince1970: 20), size: nil),
        Row(name: ".env", isDirectory: false, modified: nil, size: 1),
    ]

    private func names(_ sort: FileListing.Sort) -> [String] {
        FileListing.sorted(rows, by: sort) { $0 }.map(\.name)
    }

    func testFoldersStayFirstWhicheverWayItSorts() {
        XCTAssertEqual(names(.init(column: .name, ascending: true)), ["src", ".env", "a.log", "b.txt"])
        XCTAssertEqual(names(.init(column: .name, ascending: false)), ["src", "b.txt", "a.log", ".env"])
        XCTAssertEqual(names(.init(column: .size, ascending: false)), ["src", "a.log", "b.txt", ".env"])
        XCTAssertEqual(names(.init(column: .modified, ascending: true)), ["src", ".env", "a.log", "b.txt"])
        XCTAssertEqual(names(.init(column: .kind, ascending: true)), ["src", ".env", "a.log", "b.txt"])
    }

    func testKindReadsLikeTermius() {
        XCTAssertEqual(FileListing.kind(name: "run.SH", isDirectory: false), "sh")
        XCTAssertEqual(FileListing.kind(name: "Makefile", isDirectory: false), "file")
        XCTAssertEqual(FileListing.kind(name: ".bashrc", isDirectory: false), "file")
        XCTAssertEqual(FileListing.kind(name: ".config.yml", isDirectory: false), "yml")
        XCTAssertEqual(FileListing.kind(name: "etc", isDirectory: true), "folder")
        XCTAssertEqual(FileListing.kind(name: "lib", isDirectory: false, isLink: true), "alias")
    }

    func testFilterAndHiddenFiles() {
        XCTAssertEqual(FileListing.visible(rows, filter: "", showsHidden: false) { $0.name }.count, 3)
        XCTAssertEqual(FileListing.visible(rows, filter: "", showsHidden: true) { $0.name }.count, 4)
        XCTAssertEqual(FileListing.visible(rows, filter: " TXT", showsHidden: true) { $0.name }.map(\.name), ["b.txt"])
    }

    func testKindSortsFoldersAliasesPlainFilesThenExtensions() {
        let mixed = [
            Row(name: "z.tar.gz", isDirectory: false, modified: nil, size: 1),
            Row(name: "lib", isDirectory: false, modified: nil, size: nil, isLink: true),
            Row(name: "README", isDirectory: false, modified: nil, size: 1),
            Row(name: "a.sh", isDirectory: false, modified: nil, size: 1),
            Row(name: "etc", isDirectory: true, modified: nil, size: nil),
            Row(name: "b.sh", isDirectory: false, modified: nil, size: 1),
            Row(name: "Makefile", isDirectory: false, modified: nil, size: 1),
        ]
        let up = FileListing.sorted(mixed, by: .init(column: .kind, ascending: true)) { $0 }.map(\.name)
        XCTAssertEqual(up, ["etc", "lib", "Makefile", "README", "z.tar.gz", "a.sh", "b.sh"])
        // Turned round, folders stay on top, and names inside one kind still read A to Z.
        let down = FileListing.sorted(mixed, by: .init(column: .kind, ascending: false)) { $0 }.map(\.name)
        XCTAssertEqual(down, ["etc", "a.sh", "b.sh", "z.tar.gz", "Makefile", "README", "lib"])
        XCTAssertEqual(mixed[1].kind, "alias")
        XCTAssertEqual(mixed[0].kind, "gz")
    }

    func testTiesGoByNameEitherWay() {
        let same = [
            Row(name: "b", isDirectory: false, modified: nil, size: 5),
            Row(name: "a", isDirectory: false, modified: nil, size: 5),
        ]
        XCTAssertEqual(FileListing.sorted(same, by: .init(column: .size, ascending: false)) { $0 }.map(\.name), ["a", "b"])
        XCTAssertEqual(FileListing.sorted(same, by: .init(column: .size, ascending: true)) { $0 }.map(\.name), ["a", "b"])
    }

    func testFilterSaysWhyNothingShows() {
        XCTAssertEqual(FileListing.filterResult(rows, filter: "", showsHidden: false) { $0.name }, .showing)
        XCTAssertEqual(FileListing.filterResult(rows, filter: "log", showsHidden: false) { $0.name }, .showing)
        XCTAssertEqual(FileListing.filterResult(rows, filter: "nothing", showsHidden: false) { $0.name }, .noMatches(hidden: 0))
        XCTAssertEqual(FileListing.filterResult(rows, filter: "ENV", showsHidden: false) { $0.name }, .noMatches(hidden: 1))
        XCTAssertEqual(FileListing.filterResult(rows, filter: "env", showsHidden: true) { $0.name }, .showing)
        XCTAssertTrue(FileListing.noMatchesMessage(hidden: 1).contains("One hidden file"))
        XCTAssertTrue(FileListing.noMatchesMessage(hidden: 3).hasPrefix("3 hidden files"))
    }
}
