import Foundation
import ScribeConfig
import Testing

/// `Scribe --replay` works in a copy of ~/Library/Scribe and deploys there.
/// Nothing it does to the copy may reach the original, however the user
/// links their directory to another disk or a dotfiles repository.
@Suite struct ReplayCopyTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "replay-copy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func write(_ text: String, to path: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: path).path(percentEncoded: false))
    }

    private func isLink(_ path: String) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: root.appending(path: path).path(percentEncoded: false))) != nil
    }

    @Test func aLinkedUserDirectoryKeepsItsDictionaries() throws {
        try write("patch: {}", to: "real/default.custom.yaml")
        try write("marker", to: "real/sample.userdb/marker")
        try write("dotfile", to: "dotfiles/installation.yaml")
        let fileManager = FileManager.default
        try fileManager.createSymbolicLink(at: root.appending(path: "real/installation.yaml"),
                                           withDestinationURL: root.appending(path: "dotfiles/installation.yaml"))
        try fileManager.createSymbolicLink(at: root.appending(path: "real/missing.yaml"),
                                           withDestinationURL: root.appending(path: "nowhere.yaml"))
        try fileManager.createSymbolicLink(at: root.appending(path: "Scribe"), withDestinationURL: root.appending(path: "real"))

        try ReplayCopy.make(of: root.appending(path: "Scribe"), at: root.appending(path: "copy"))

        #expect(!isLink("copy"))
        #expect(try String(contentsOf: root.appending(path: "copy/default.custom.yaml"), encoding: .utf8) == "patch: {}")
        #expect(!exists("copy/sample.userdb"))
        #expect(!exists("copy/missing.yaml"))
        #expect(!isLink("copy/installation.yaml"))

        // What a deploy in the copy writes stays in the copy.
        try write("deployed", to: "copy/installation.yaml")
        try fileManager.removeItem(at: root.appending(path: "copy"))
        #expect(try String(contentsOf: root.appending(path: "dotfiles/installation.yaml"), encoding: .utf8) == "dotfile")
        #expect(try String(contentsOf: root.appending(path: "real/sample.userdb/marker"), encoding: .utf8) == "marker")
    }

    @Test func refusesACopyInsideTheOriginal() throws {
        try write("patch: {}", to: "real/default.custom.yaml")
        #expect(throws: ReplayCopy.Failure.overlaps) {
            try ReplayCopy.make(of: root.appending(path: "real"), at: root.appending(path: "real/copy"))
        }
        #expect(throws: ReplayCopy.Failure.overlaps) {
            try ReplayCopy.make(of: root.appending(path: "real"), at: root)
        }
    }
}
