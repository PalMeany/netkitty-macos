import Foundation
import XCTest

@testable import NetKitty

/// An app on a throwaway database with in-memory secrets. The real core, nothing faked.
@MainActor
func makeTestApp(file: StaticString = #filePath, line: UInt = #line) throws -> AppModel {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("netkitty-test-\(UUID().uuidString)", isDirectory: true)
    let name = "test.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name), file: file, line: line)
    let app = AppModel(
        environment: AppEnvironment(
            dataDirectory: directory, secretStore: MemorySecretStore(), defaults: defaults,
            usesKeychain: false
        )
    )
    app.start()
    return app
}
