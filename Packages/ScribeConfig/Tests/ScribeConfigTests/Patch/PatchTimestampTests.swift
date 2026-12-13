import Foundation
@testable import ScribeConfig
import Testing

/// librime redeploys a file only when its modification time, in whole
/// seconds, differs from the one it recorded. A save in the same second as
/// the file it replaces moves on to the next second; others keep their time.
struct PatchTimestampTests {
    private func file(modified seconds: TimeInterval) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "patch-time-\(UUID().uuidString).yaml")
        try Data("patch: {}\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)],
                                              ofItemAtPath: url.path(percentEncoded: false))
        return url
    }

    private func modified(_ url: URL) throws -> TimeInterval {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        return try #require(attributes[.modificationDate] as? Date).timeIntervalSince1970
    }

    @Test func aSaveInTheSameSecondMovesOn() throws {
        let displaced = try file(modified: 1_700_000_000.2)
        let saved = try file(modified: 1_700_000_000.7)
        CustomPatchWriter.moveModificationPastSecond(of: displaced, file: saved)
        #expect(try modified(saved) == 1_700_000_001)
    }

    /// The replaced file was moved on already: the next save goes past it.
    @Test func aSaveBeforeAMovedTimeGoesPastIt() throws {
        let displaced = try file(modified: 1_700_000_001)
        let saved = try file(modified: 1_700_000_000.9)
        CustomPatchWriter.moveModificationPastSecond(of: displaced, file: saved)
        #expect(try modified(saved) == 1_700_000_002)
    }

    @Test func aSaveInAnotherSecondKeepsItsTime() throws {
        let displaced = try file(modified: 1_700_000_000.2)
        let saved = try file(modified: 1_700_000_002.5)
        CustomPatchWriter.moveModificationPastSecond(of: displaced, file: saved)
        #expect(try modified(saved) == 1_700_000_002.5)
    }
}
