import Foundation
import Observation

/// The Import Hosts sheet: pick a client, read the file the user chose, review, import.
@MainActor
@Observable
final class HostImportFlow {
    enum Step: Equatable { case source, review, done }

    var source: HostImportSource = .putty
    var plan: HostImportPlan?
    private(set) var fileName: String?
    var error: String?
    private(set) var result: HostImportResult?
    private(set) var isReading = false

    /// Larger than any session export; anything bigger is the wrong file.
    nonisolated static let maxFileSize = 20 * 1024 * 1024

    var step: Step {
        if result != nil { return .done }
        return plan == nil ? .source : .review
    }

    /// Reads the one file the user picked, off the main thread.
    func read(_ url: URL, existing: Set<HostImportKey>) async {
        isReading = true
        defer { isReading = false }
        let source = self.source
        let outcome: Result<HostImportParse, Error> = await Task.detached {
            Result {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= Self.maxFileSize else { throw HostImportError.unreadable }
                return try source.parse(try Data(contentsOf: url))
            }
        }.value
        load(outcome, fileName: url.lastPathComponent, existing: existing)
    }

    /// The same as `read`, for data already in memory.
    func load(_ data: Data, fileName: String, existing: Set<HostImportKey>) {
        load(Result { try source.parse(data) }, fileName: fileName, existing: existing)
    }

    private func load(_ outcome: Result<HostImportParse, Error>, fileName: String, existing: Set<HostImportKey>) {
        switch outcome {
        case .success(let parse):
            plan = HostImportPlan.build(parse, source: source, existing: existing)
            self.fileName = fileName
            error = nil
        case .failure(let failure):
            plan = nil
            error = (failure as? HostImportError)?.errorDescription
                ?? "This file could not be read: \(failure.localizedDescription)"
        }
    }

    func importSelected(into vault: VaultModel, under groupId: String?) {
        guard let plan else { return }
        do {
            result = try plan.apply(to: vault, under: groupId)
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }

    /// Back to picking a client and a file.
    func startOver() {
        plan = nil
        fileName = nil
        error = nil
        result = nil
    }
}
