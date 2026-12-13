import CryptoKit
import Darwin
import Foundation

/// Snapshots waiting in the sync directory for Scribe's next sync.
///
/// librime's sync merges `<sync dir>/*/<name>.userdb.txt` into each user
/// dictionary that exists, then backs the dictionary up to
/// `<sync dir>/<installation ID>/<name>.userdb.txt`. The sync directory is
/// often shared between machines, so each staging writes a folder of its own,
/// `squirrel-import-<UUID>`, which nobody else writes in, and lists what it
/// staged, with digests and when, in a manifest in its own user directory.
/// Files there arrive late and keep old times, so a snapshot's own time
/// proves nothing: only the installation that staged a snapshot removes it,
/// once its own backup is newer than the staging, which means its sync ran
/// with the snapshot in place, and only while the snapshot is still the file
/// it wrote. Nothing else in the sync directory is ever touched.
public struct UserWordsStaging: Equatable, Sendable {
    /// Each staging's folder is this and a UUID.
    public static let folderPrefix = "squirrel-import-"
    /// The manifest's name in the staging installation's user directory.
    public static let manifestName = ".scribe-staged-user-words.json"

    public enum Failure: Error, Equatable {
        /// A snapshot to stage is not a file.
        case notAFile(URL)
        /// The manifest is there but cannot be read: staging more would
        /// lose track of what it lists.
        case unreadableManifest(URL)
    }

    /// A snapshot this installation staged.
    struct Staged: Codable, Equatable {
        var folder: String
        var name: String
        var digest: String
        var stagedAt: Date
    }

    /// What a check found, by dictionary name.
    public struct Progress: Equatable, Sendable {
        /// Merged by this installation's sync, and removed.
        public var merged: [String] = []
        /// Staged and not merged yet.
        public var pending: [String] = []
        /// Gone or changed before any sign of a merge: not this
        /// installation's any more, so neither merged nor waited for.
        public var lost: [String] = []
        /// The manifest could not be read: nothing is known or touched.
        public var unreadable = false

        public var isMerged: Bool { pending.isEmpty && lost.isEmpty && !unreadable }

        public init(merged: [String] = [], pending: [String] = [], lost: [String] = [], unreadable: Bool = false) {
            self.merged = merged
            self.pending = pending
            self.lost = lost
            self.unreadable = unreadable
        }
    }

    public var syncDirectory: URL
    /// The manifest of what this installation staged; nil stages nothing
    /// that it can later remove.
    public var manifest: URL?
    /// Where the last `stage` put the snapshots, or the sync directory.
    public private(set) var folder: URL

    public init(syncDirectory: URL, manifest: URL? = nil) {
        self.syncDirectory = syncDirectory
        self.manifest = manifest
        folder = syncDirectory
    }

    /// The staging of the Scribe user directory `userDirectory`, in the
    /// `sync_dir` its installation.yaml names or in `<userDirectory>/sync`,
    /// with its manifest in `userDirectory`.
    public init(userDirectory: URL) {
        let installation = Self.installationFile(in: userDirectory)
        let syncDirectory: URL
        if let custom = installation?.syncDirectory, custom.hasPrefix("/") {
            syncDirectory = URL(filePath: custom, directoryHint: .isDirectory)
        } else {
            syncDirectory = userDirectory.appending(path: "sync", directoryHint: .isDirectory)
        }
        self.init(syncDirectory: syncDirectory,
                  manifest: userDirectory.appending(path: Self.manifestName, directoryHint: .notDirectory))
    }

    /// The installation ID in `userDirectory`'s installation.yaml.
    public static func installationID(in userDirectory: URL) -> String? {
        installationFile(in: userDirectory)?.installationID
    }

    /// Copies each snapshot, or the file it links to, into a new folder of
    /// this staging's own as `<name>.userdb.txt`, and lists it in the
    /// manifest. Returns the folder.
    @discardableResult
    public mutating func stage(_ snapshots: [String: URL], now: Date = .now) throws -> URL {
        let fileManager = FileManager.default
        guard var records = readManifest() else { throw Failure.unreadableManifest(manifest ?? syncDirectory) }
        let name = Self.folderPrefix + UUID().uuidString.lowercased()
        let folder = syncDirectory.appending(path: name, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: syncDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            for (dictionary, snapshot) in snapshots.sorted(by: { $0.key < $1.key }) {
                let source = snapshot.resolvingSymlinksInPath()
                guard Self.isFile(source) else { throw Failure.notAFile(snapshot) }
                let staged = folder.appending(path: "\(dictionary).userdb.txt", directoryHint: .notDirectory)
                try fileManager.copyItem(at: source, to: staged)
                records.append(Staged(folder: name, name: dictionary, digest: try Self.digest(of: staged), stagedAt: now))
            }
            try writeManifest(records)
        } catch {
            // Just made, with a name nobody else uses: nothing but this
            // staging's copies is in it.
            try? fileManager.removeItem(at: folder)
            throw error
        }
        self.folder = folder
        return folder
    }

    /// Names this installation staged and its sync has not merged yet: no
    /// backup of its own newer than the staging, or than `since`.
    public func pendingNames(installationID: String, since: Date? = nil) -> [String] {
        (readManifest() ?? []).filter { Self.isValid($0) && isOwn($0) && !isMerged($0, installationID: installationID, since: since) }.map(\.name)
    }

    /// Removes the snapshots this installation staged once its sync merged
    /// them, then each of its folders that is left empty.
    @discardableResult
    public func removeIfMerged(installationID: String, since: Date? = nil) -> Progress {
        guard let records = readManifest() else { return Progress(unreadable: true) }
        var progress = Progress()
        var remaining: [Staged] = []
        for record in records {
            if !Self.isValid(record) || !isOwn(record) {
                progress.lost.append(record.name)
            } else if isMerged(record, installationID: installationID, since: since), Self.removeFile(file(of: record)) {
                progress.merged.append(record.name)
            } else {
                progress.pending.append(record.name)
                remaining.append(record)
            }
        }
        try? writeManifest(remaining)
        // Only folders a staging can have made: a manifest edited by hand
        // never names another folder for removal.
        for folder in Set(records.filter(Self.isValid).map(\.folder)) where !remaining.contains(where: { $0.folder == folder }) {
            Self.removeFolderIfEmpty(syncDirectory.appending(path: folder, directoryHint: .isDirectory))
        }
        return progress
    }

    /// Whether a record names what `stage` writes: a folder named
    /// `squirrel-import-<UUID>` and a dictionary name that is one plain
    /// path component.
    static func isValid(_ record: Staged) -> Bool {
        let id = record.folder.dropFirst(folderPrefix.count)
        return record.folder.hasPrefix(folderPrefix) && UUID(uuidString: String(id)) != nil
            && !record.name.isEmpty && !record.name.contains("/") && record.name != "." && record.name != ".."
    }

    /// Whether the snapshot is in place as staged: a file, not a link, in
    /// a folder of the staging's that is not a link, with the digest staged.
    private func isOwn(_ record: Staged) -> Bool {
        let staged = file(of: record)
        return !Self.isLink(staged.deletingLastPathComponent()) && Self.isFile(staged)
            && (try? Self.digest(of: staged)) == record.digest
    }

    private func isMerged(_ record: Staged, installationID: String, since: Date?) -> Bool {
        let backup = syncDirectory.appending(path: installationID, directoryHint: .isDirectory)
            .appending(path: "\(record.name).userdb.txt")
        guard let merged = Self.modificationDate(of: backup) else { return false }
        return merged > max(record.stagedAt, since ?? record.stagedAt)
    }

    private func file(of record: Staged) -> URL {
        syncDirectory.appending(path: record.folder, directoryHint: .isDirectory)
            .appending(path: "\(record.name).userdb.txt", directoryHint: .notDirectory)
    }

    /// Nil when the manifest is there but cannot be read; none is empty.
    private func readManifest() -> [Staged]? {
        guard let manifest, Self.type(of: manifest) != nil else { return [] }
        guard Self.isFile(manifest), let data = try? Data(contentsOf: manifest) else { return nil }
        // Dates keep their fractions of a second: a backup in the same
        // second as the staging but before it must not count.
        return try? JSONDecoder().decode([Staged].self, from: data)
    }

    private func writeManifest(_ records: [Staged]) throws {
        guard let manifest else { return }
        guard !records.isEmpty else {
            _ = Self.removeFile(manifest)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(records).write(to: manifest, options: .atomic)
    }

    private static func installationFile(in userDirectory: URL) -> InstallationFile? {
        (try? String(contentsOf: userDirectory.appending(path: "installation.yaml"), encoding: .utf8))
            .map(InstallationFile.init(parsing:))
    }

    /// The item itself, not what a link points to: without a trailing "/",
    /// which would make the system follow a link.
    private static func path(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func type(of url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: path(url)))?[.type] as? FileAttributeType
    }

    private static func isLink(_ url: URL) -> Bool { type(of: url) == .typeSymbolicLink }
    private static func isFile(_ url: URL) -> Bool { type(of: url) == .typeRegular }

    /// Removes a file, never a folder or what a link points to.
    private static func removeFile(_ url: URL) -> Bool {
        isFile(url) && unlink(path(url)) == 0
    }

    /// Without recursing: only an empty folder goes, or one holding only
    /// Finder's .DS_Store file.
    private static func removeFolderIfEmpty(_ folder: URL) {
        guard type(of: folder) == .typeDirectory,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: path(folder)) else { return }
        if entries == [".DS_Store"] {
            guard removeFile(folder.appending(path: ".DS_Store", directoryHint: .notDirectory)) else { return }
        } else if !entries.isEmpty {
            return
        }
        rmdir(path(folder))
    }

    private static func digest(of url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
    }
}
