import Foundation
@testable import ScribeConfig
import Testing

struct UserWordsStagingTests {
    let root: URL

    init() throws {
        root = try Self.makeRoot()
        try FileManager.default.createDirectory(at: root.appending(path: "Scribe"), withIntermediateDirectories: true)
    }

    /// A staging of the shared sync directory, listing its snapshots in the
    /// manifest of `installation`.
    private func staging(_ installation: String = "Scribe") -> UserWordsStaging {
        UserWordsStaging(syncDirectory: root.appending(path: "sync", directoryHint: .isDirectory),
                         manifest: root.appending(path: "\(installation)/\(UserWordsStaging.manifestName)"))
    }

    private func backup(_ name: String, of installation: String = "scribe-id") -> URL {
        root.appending(path: "sync/\(installation)/\(name).userdb.txt")
    }

    @Test func stagesSnapshotsInAFolderOfItsOwn() throws {
        let first = try Self.write("# first\n", to: root.appending(path: "work/a.userdb.txt"))
        let second = try Self.write("# second\n", to: root.appending(path: "work/other.txt"))
        var staging = staging()

        let folder = try staging.stage(["rime_ice": first, "wubi86": second])

        #expect(folder.deletingLastPathComponent().standardizedFileURL == staging.syncDirectory.standardizedFileURL)
        #expect(folder.lastPathComponent.hasPrefix(UserWordsStaging.folderPrefix))
        #expect(staging.folder == folder)
        #expect(try names(in: folder) == ["rime_ice.userdb.txt", "wubi86.userdb.txt"])
        #expect(FileManager.default.contents(atPath: folder.appending(path: "wubi86.userdb.txt").path(percentEncoded: false))
                == Data("# second\n".utf8))
        #expect(staging.pendingNames(installationID: "scribe-id") == ["rime_ice", "wubi86"])

        // Staging again uses another folder and replaces nothing.
        let again = try staging.stage(["rime_ice": second])
        #expect(again != folder)
        #expect(FileManager.default.contents(atPath: folder.appending(path: "rime_ice.userdb.txt").path(percentEncoded: false))
                == Data("# first\n".utf8))
        #expect(staging.pendingNames(installationID: "scribe-id") == ["rime_ice", "wubi86", "rime_ice"])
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
        var staging = staging()
        let folder = try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt")),
                                        "b": try Self.write("# b\n", to: root.appending(path: "work/b.userdb.txt"))], now: stagedAt)
        let posted = stagedAt.addingTimeInterval(10)

        // No backups of its own yet.
        #expect(staging.removeIfMerged(installationID: "scribe-id", since: posted) == .init(pending: ["a", "b"]))

        // A backup from before Sync was posted does not count, nor does
        // another installation's.
        try Self.write("# a\n", to: backup("a"), modified: posted.addingTimeInterval(-5))
        try Self.write("# b\n", to: backup("b"), modified: posted.addingTimeInterval(5))
        #expect(staging.pendingNames(installationID: "other-id", since: posted) == ["a", "b"])
        #expect(staging.removeIfMerged(installationID: "scribe-id", since: posted) == .init(merged: ["b"], pending: ["a"]))
        #expect(itemExists(folder.appending(path: "a.userdb.txt")))
        #expect(!itemExists(folder.appending(path: "b.userdb.txt")))

        try Self.write("# a\n", to: backup("a"), modified: posted.addingTimeInterval(6))
        let progress = staging.removeIfMerged(installationID: "scribe-id", since: posted)
        #expect(progress == .init(merged: ["a"]))
        #expect(progress.isMerged)
        #expect(!itemExists(folder))
        #expect(!itemExists(try #require(staging.manifest)))
        #expect(itemExists(backup("a")))
        // Nothing staged is nothing to wait for.
        #expect(staging.removeIfMerged(installationID: "scribe-id", since: posted).isMerged)
    }

    @Test func leftoverStagingGoesOnceItsSyncRunsAfterIt() throws {
        let stagedAt = Date(timeIntervalSinceNow: -3600)
        var staging = staging()
        let folder = try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))], now: stagedAt)

        try Self.write("# a\n", to: backup("a"), modified: stagedAt.addingTimeInterval(-0.5))
        #expect(!staging.removeIfMerged(installationID: "scribe-id").isMerged)

        try Self.write("# a\n", to: backup("a"), modified: stagedAt.addingTimeInterval(1))
        #expect(staging.removeIfMerged(installationID: "scribe-id").isMerged)
        #expect(!itemExists(folder))
    }

    /// Two machines sharing a sync directory stage the same dictionary:
    /// neither replaces the other's snapshot, and each waits for its own.
    @Test func twoInstallationsNeverReplaceEachOther() throws {
        try FileManager.default.createDirectory(at: root.appending(path: "Other"), withIntermediateDirectories: true)
        var mine = staging()
        var theirs = staging("Other")
        let stagedAt = Date(timeIntervalSinceNow: -60)
        let myFolder = try mine.stage(["pinyin": try Self.write("# 呢\n", to: root.appending(path: "work/mine.txt"))], now: stagedAt)
        let theirFolder = try theirs.stage(["pinyin": try Self.write("# 泥\n", to: root.appending(path: "work/theirs.txt"))], now: stagedAt)

        #expect(myFolder != theirFolder)
        #expect(FileManager.default.contents(atPath: myFolder.appending(path: "pinyin.userdb.txt").path(percentEncoded: false))
                == Data("# 呢\n".utf8))
        try Self.write("# merged\n", to: backup("pinyin", of: "other-id"), modified: stagedAt.addingTimeInterval(5))
        #expect(theirs.removeIfMerged(installationID: "other-id").isMerged)
        #expect(mine.removeIfMerged(installationID: "scribe-id") == .init(pending: ["pinyin"]))
        #expect(itemExists(myFolder.appending(path: "pinyin.userdb.txt")))
    }

    /// Snapshots that arrive from another machine keep old times; a backup
    /// newer than those times proves nothing, so only what this
    /// installation staged and listed may go.
    @Test func neverRemovesWhatItDidNotStage() throws {
        let old = Date(timeIntervalSinceNow: -3600)
        let arrived = try Self.write("# from elsewhere\n", to: root.appending(path: "sync/squirrel-import/a.userdb.txt"), modified: old)
        try Self.write("# a\n", to: backup("a"))
        #expect(staging().removeIfMerged(installationID: "scribe-id").isMerged)
        #expect(itemExists(arrived))
    }

    /// One staged and then changed or removed by someone else is no longer
    /// this installation's: neither removed nor reported merged.
    @Test func aChangedOrMissingSnapshotIsLostNotMerged() throws {
        let stagedAt = Date(timeIntervalSinceNow: -60)
        var staging = staging()
        let folder = try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt")),
                                        "b": try Self.write("# b\n", to: root.appending(path: "work/b.userdb.txt"))], now: stagedAt)
        let changed = try Self.write("# changed\n", to: folder.appending(path: "a.userdb.txt"))
        try FileManager.default.removeItem(at: folder.appending(path: "b.userdb.txt"))
        let progress = staging.removeIfMerged(installationID: "scribe-id")
        #expect(progress == .init(lost: ["a", "b"]))
        #expect(!progress.isMerged)
        #expect(itemExists(changed))
        #expect(!itemExists(try #require(staging.manifest)))
    }

    /// The import source is read only: a snapshot that is a link is staged
    /// as the file it points to, which keeps its time.
    @Test func stagesWhatALinkPointsTo() throws {
        let target = try Self.write("# a\n", to: root.appending(path: "source/a.userdb.txt"), modified: Date(timeIntervalSince1970: 1_700_000_000))
        let link = root.appending(path: "source/link.userdb.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        var staging = staging()
        let folder = try staging.stage(["a": link])
        let staged = folder.appending(path: "a.userdb.txt").path(percentEncoded: false)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: staged)) == nil)
        #expect(FileManager.default.contents(atPath: staged) == Data("# a\n".utf8))
        let attributes = try FileManager.default.attributesOfItem(atPath: target.path(percentEncoded: false))
        #expect((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 == 1_700_000_000)
        #expect(staging.pendingNames(installationID: "scribe-id") == ["a"])
    }

    @Test func refusesASnapshotThatIsNotAFile() throws {
        let folder = try Self.write("x\n", to: root.appending(path: "source/a.userdb.txt/keep.txt")).deletingLastPathComponent()
        var staging = staging()
        #expect(throws: UserWordsStaging.Failure.notAFile(folder)) {
            try staging.stage(["a": folder])
        }
        // The new folder it made is gone again.
        #expect(try names(in: staging.syncDirectory).isEmpty)
    }

    /// Folders named like the files it removes are never removed.
    @Test func neverRemovesAFolderNamedLikeItsFiles() throws {
        let stagedAt = Date(timeIntervalSinceNow: -60)
        var staging = staging()
        let folder = try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))], now: stagedAt)
        let finder = try Self.write("keep\n", to: folder.appending(path: ".DS_Store/keep.txt"))
        try Self.write("# a\n", to: backup("a"))
        #expect(staging.removeIfMerged(installationID: "scribe-id").isMerged)
        #expect(itemExists(finder))

        let manifest = try #require(staging.manifest)
        let inside = try Self.write("keep\n", to: manifest.appending(path: "keep.txt"))
        #expect(throws: UserWordsStaging.Failure.unreadableManifest(manifest)) {
            try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))])
        }
        #expect(staging.removeIfMerged(installationID: "scribe-id") == .init(unreadable: true))
        #expect(itemExists(inside))
    }

    /// A manifest edited by hand never makes it touch another folder.
    @Test func ignoresRecordsNamingAnythingElse() throws {
        let staging = staging()
        let unrelated = try Self.write("", to: root.appending(path: "sync/unrelated/.DS_Store"))
        let records = [
            UserWordsStaging.Staged(folder: "unrelated", name: "a", digest: "x", stagedAt: .now),
            UserWordsStaging.Staged(folder: UserWordsStaging.folderPrefix + "not-a-uuid", name: "b", digest: "x", stagedAt: .now),
            UserWordsStaging.Staged(folder: UserWordsStaging.folderPrefix + UUID().uuidString.lowercased(), name: "../c", digest: "x", stagedAt: .now),
        ]
        try JSONEncoder().encode(records).write(to: try #require(staging.manifest))
        #expect(staging.removeIfMerged(installationID: "scribe-id") == .init(lost: ["a", "b", "../c"]))
        #expect(itemExists(unrelated))
    }

    @Test func removesAFolderHoldingOnlyFindersFile() throws {
        let stagedAt = Date(timeIntervalSinceNow: -60)
        var staging = staging()
        let folder = try staging.stage(["a": try Self.write("# a\n", to: root.appending(path: "work/a.userdb.txt"))], now: stagedAt)
        try Self.write("", to: folder.appending(path: ".DS_Store"))
        try Self.write("# a\n", to: backup("a"))
        #expect(staging.removeIfMerged(installationID: "scribe-id").isMerged)
        #expect(!itemExists(folder))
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
