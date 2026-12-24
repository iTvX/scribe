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

    /// Two saves on a settings page within one second. A new second may begin
    /// between them here, so the first file gets the time of its replacement.
    @MainActor @Test func theSecondOfTwoQuickSavesMovesOn() throws {
        let fileManager = FileManager.default
        let user = fileManager.temporaryDirectory.appending(path: "patch-time-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: user) }
        let custom = user.appending(path: "default.custom.yaml")
        var writer = CustomPatchWriter(userDirectory: user, sharedDirectory: CustomPatchWriterTests.shared)
        _ = try writer.save("default", changes: [.set("menu/page_size", 6)], expectedOriginal: nil)

        var first: TimeInterval = 0
        writer.beforeReplace = {
            try fileManager.setAttributes([.modificationDate: Date.now], ofItemAtPath: custom.path(percentEncoded: false))
            first = try modified(custom)
        }
        let text = try String(contentsOf: custom, encoding: .utf8)
        _ = try writer.save("default", changes: [.set("menu/page_size", 7)], expectedOriginal: text)

        #expect(try modified(custom) == first.rounded(.down) + 1)
    }
}
