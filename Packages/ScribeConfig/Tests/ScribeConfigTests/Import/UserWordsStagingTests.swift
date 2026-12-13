import Foundation
@testable import ScribeConfig
import Testing

struct UserWordsStagingTests {
    let root: URL
    let staging: UserWordsStaging

    init() throws {
        root = try Self.makeRoot()
        staging = UserWordsStaging(syncDirectory: root.appending(path: "sync", directoryHint: .isDirectory),
                                   manifest: root.appending(path: "Scribe/\(UserWordsStaging.manifestName)"))
        try FileManager.default.createDirectory(at: root.appending(path: "Scribe"), withIntermediateDirectories: true)
    }

    private var own: URL { staging.syncDirectory.appending(path: "scribe-id", directoryHint: .isDirectory) }

    @Test func stagesSnapshotsForTheNextSync() throws {
        let first = try Self.write("# first\n", to: root.appending(path: "work/a.userdb.txt"))
        let second = try Self.write("# second\n", to: root.appending(path: "work/other.txt"))

        let folder = try staging.stage(["rime_ice": first, "wubi86": second])

        #expect(folder.path(percentEncoded: false) == staging.syncDirectory.appending(path: "squirrel-import/").path(percentEncoded: false))
        #expect(try names(in: folder) == ["rime_ice.userdb.txt", "wubi86.userdb.txt"])
        #expect(FileManager.default.contents(atPath: folder.appending(path: "wubi86.userdb.txt").path(percentEncoded: false))
                == Data("# second\n".utf8))
        #expect(staging.ownStaged().map(\.name) == ["rime_ice", "wubi86"])

        // Staging again replaces what is there.
        _ = try staging.stage(["rime_ice": second])
        #expect(FileManager.default.contents(atPath: folder.appending(path: "rime_ice.userdb.txt").path(percentEncoded: false))
                == Data("# second\n".utf8))
        #expect(staging.ownStaged().map(\.name) == ["rime_ice", "wubi86"])
    }

    @Test func findsTheSyncDirectoryOfAUserDirectory() throws {
        let scribe = root.appending(path: "Scribe", directoryHint: .isDirectory)

        #expect(UserWordsStaging(userDirectory: scribe).syncDirectory.path(percentEncoded: false)
                == scribe.appending(path: "sync/").path(percentEncoded: false))
        #expect(UserWordsStaging(userDirectory: scribe).manifest == scribe.appending(path: UserWordsStaging.manifestName))
        #expect(UserWordsStaging.installationID(in: scribe) == nil)

        try Self.write("installation_id: \"scribe-id\"\nsync_dir: \"/Volumes/Cloud/Rime 同步\"\n", to: scribe.appending(path: "installation.yaml"))
        #expect(UserWordsStaging(userDirectory: scribe).syncDirectory.path(percentEncoded: false) == "/Volumes/Cloud/Rime 同步/")
        #expect(UserWordsStaging.installationID(in: scribe) == "scribe-id")
    }

    @Test func waitsUntilItsOwnSyncRunsAfterTheStaging() throws {
        let stagedAt = Date(timeIntervalSinceNow: -60)
        let snapshot = try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))
        let other = try Self.write("# b\n", to: root.appending(path: "work/b.userdb.txt"))
        try staging.stage(["a": snapshot, "b": other], now: stagedAt)
        let posted = stagedAt.addingTimeInterval(10)

        // No backups of its own yet.
        #expect(staging.pendingNames(installationID: "scribe-id", since: posted) == ["a", "b"])
        #expect(!staging.removeIfMerged(installationID: "scribe-id", since: posted))

        // A backup from before Sync was posted does not count, nor does
        // another installation's.
        try Self.write("# a\n", to: own.appending(path: "a.userdb.txt"), modified: posted.addingTimeInterval(-5))
        try Self.write("# b\n", to: own.appending(path: "b.userdb.txt"), modified: posted.addingTimeInterval(5))
        #expect(staging.pendingNames(installationID: "scribe-id", since: posted) == ["a"])
        #expect(staging.pendingNames(installationID: "other-id", since: posted) == ["a", "b"])
        #expect(!staging.removeIfMerged(installationID: "scribe-id", since: posted))
        #expect(itemExists(staging.folder.appending(path: "a.userdb.txt")))
        #expect(!itemExists(staging.folder.appending(path: "b.userdb.txt")))

        try Self.write("# a\n", to: own.appending(path: "a.userdb.txt"), modified: posted.addingTimeInterval(6))
        #expect(staging.removeIfMerged(installationID: "scribe-id", since: posted))
        #expect(!itemExists(staging.folder))
        #expect(!itemExists(try #require(staging.manifest)))
        #expect(itemExists(own.appending(path: "a.userdb.txt")))
        // Nothing staged is nothing to wait for.
        #expect(staging.removeIfMerged(installationID: "scribe-id", since: posted))
    }

    @Test func leftoverStagingGoesOnceItsSyncRunsAfterIt() throws {
        let stagedAt = Date(timeIntervalSinceNow: -3600)
        try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))], now: stagedAt)
        let backup = own.appending(path: "a.userdb.txt")

        try Self.write("# a\n", to: backup, modified: stagedAt.addingTimeInterval(-0.5))
        #expect(!staging.removeIfMerged(installationID: "scribe-id"))

        try Self.write("# a\n", to: backup, modified: stagedAt.addingTimeInterval(1))
        #expect(staging.removeIfMerged(installationID: "scribe-id"))
        #expect(!itemExists(staging.folder))
    }

    /// Snapshots that arrive from another machine keep old times; a backup
    /// newer than those times proves nothing, so only what this
    /// installation staged and listed may go.
    @Test func neverRemovesWhatItDidNotStage() throws {
        let old = Date(timeIntervalSinceNow: -3600)
        let arrived = try Self.write("# from elsewhere\n", to: staging.folder.appending(path: "a.userdb.txt"), modified: old)
        let unrelated = try Self.write("other\n", to: staging.folder.appending(path: "other.txt"))
        try Self.write("# a\n", to: own.appending(path: "a.userdb.txt"))
        #expect(staging.pendingNames(installationID: "scribe-id").isEmpty)
        #expect(staging.removeIfMerged(installationID: "scribe-id"))
        #expect(itemExists(arrived))
        #expect(itemExists(unrelated))

        // Staged, then changed by someone else: no longer its to remove.
        let stagedAt = Date(timeIntervalSinceNow: -60)
        try staging.stage(["b": try Self.write("# b\n", to: root.appending(path: "work/b.userdb.txt"))], now: stagedAt)
        let changed = try Self.write("# changed\n", to: staging.folder.appending(path: "b.userdb.txt"), modified: stagedAt)
        try Self.write("# b\n", to: own.appending(path: "b.userdb.txt"))
        #expect(staging.removeIfMerged(installationID: "scribe-id"))
        #expect(itemExists(changed))
        #expect(itemExists(staging.folder))
    }

    @Test func neverWorksThroughALink() throws {
        let elsewhere = root.appending(path: "elsewhere", directoryHint: .isDirectory)
        let outside = try Self.write("# outside\n", to: elsewhere.appending(path: "a.userdb.txt"))
        try FileManager.default.createDirectory(at: staging.syncDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: staging.folder, withDestinationURL: elsewhere)

        #expect(throws: UserWordsStaging.Failure.notScribes(staging.folder)) {
            try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))])
        }
        try Self.write("# a\n", to: own.appending(path: "a.userdb.txt"))
        #expect(staging.removeIfMerged(installationID: "scribe-id"))
        #expect(itemExists(outside))
        let link = staging.syncDirectory.appending(path: UserWordsStaging.folderName, directoryHint: .notDirectory)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path(percentEncoded: false))) != nil)
    }

    @Test func refusesANameTakenByAFolder() throws {
        let taken = staging.folder.appending(path: "a.userdb.txt", directoryHint: .isDirectory)
        let inside = try Self.write("keep\n", to: taken.appending(path: "keep.txt"))
        #expect(throws: UserWordsStaging.Failure.notScribes(staging.folder.appending(path: "a.userdb.txt"))) {
            try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))])
        }
        #expect(itemExists(inside))
    }

    @Test func leavesTheFolderWhenSomethingElseIsInIt() throws {
        let stagedAt = Date(timeIntervalSinceNow: -60)
        try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))], now: stagedAt)
        let other = try Self.write("other\n", to: staging.folder.appending(path: "other.txt"))
        try Self.write("# a\n", to: own.appending(path: "a.userdb.txt"))
        #expect(staging.removeIfMerged(installationID: "scribe-id"))
        #expect(!itemExists(staging.folder.appending(path: "a.userdb.txt")))
        #expect(itemExists(other))

        try FileManager.default.removeItem(at: other)
        try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))], now: stagedAt)
        try Self.write("", to: staging.folder.appending(path: ".DS_Store"))
        #expect(staging.removeIfMerged(installationID: "scribe-id"))
        #expect(!itemExists(staging.folder))
    }

    private static func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @discardableResult
    private static func write(_ text: String, to url: URL, modified: Date? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path(percentEncoded: false))
        }
        return url
    }
}
