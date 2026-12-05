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
}
