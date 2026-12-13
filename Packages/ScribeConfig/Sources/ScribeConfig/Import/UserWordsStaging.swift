import CryptoKit
import Foundation

/// Snapshots waiting in `<sync dir>/squirrel-import/` for Scribe's next sync.
///
/// librime's sync merges `<sync dir>/*/<name>.userdb.txt` into each user
/// dictionary that exists, then backs the dictionary up to
/// `<sync dir>/<installation ID>/<name>.userdb.txt`. The sync directory is
/// often shared between machines, and files in it arrive late and keep old
/// times, so a snapshot's own time proves nothing. The installation that
/// stages snapshots lists them, with their digests and when it staged them,
/// in a manifest in its own user directory. Only that installation removes
/// them, each once its own backup is newer than the staging, which means its
/// sync ran with the snapshot in place, and only while the snapshot is still
/// the file it wrote. Nothing else in the folder is ever touched.
public struct UserWordsStaging: Equatable, Sendable {
    /// Also the installation ID of the export that writes the snapshots.
    public static let folderName = "squirrel-import"
    /// The manifest's name in the staging installation's user directory.
    public static let manifestName = ".scribe-staged-user-words.json"

    public enum Failure: Error, Equatable {
        /// The staging folder is a link, or a snapshot's name is taken by
        /// something other than a file: it is not Scribe's to write in.
        case notScribes(URL)
    }

    /// A snapshot this installation staged.
    struct Staged: Codable, Equatable {
        var name: String
        var digest: String
        var stagedAt: Date
    }

    public var syncDirectory: URL
    /// The manifest of what this installation staged; nil stages nothing
    /// that it can later remove.
    public var manifest: URL?

    public var folder: URL {
        syncDirectory.appending(path: Self.folderName, directoryHint: .isDirectory)
    }

    public init(syncDirectory: URL, manifest: URL? = nil) {
        self.syncDirectory = syncDirectory
        self.manifest = manifest
    }

    /// The staging of the Scribe user directory `userDirectory`, in the
    /// `sync_dir` its installation.yaml names or in `<userDirectory>/sync`,
    /// with its manifest in `userDirectory`.
    public init(userDirectory: URL) {
        let installation = Self.installationFile(in: userDirectory)
        if let custom = installation?.syncDirectory, custom.hasPrefix("/") {
            syncDirectory = URL(filePath: custom, directoryHint: .isDirectory)
        } else {
            syncDirectory = userDirectory.appending(path: "sync", directoryHint: .isDirectory)
        }
        manifest = userDirectory.appending(path: Self.manifestName, directoryHint: .notDirectory)
    }

    /// The installation ID in `userDirectory`'s installation.yaml.
    public static func installationID(in userDirectory: URL) -> String? {
        installationFile(in: userDirectory)?.installationID
    }

    /// Copies each snapshot in as `<name>.userdb.txt`, replacing one staged
    /// before, and lists it in the manifest. Returns the folder.
    @discardableResult
    public func stage(_ snapshots: [String: URL], now: Date = .now) throws -> URL {
        let fileManager = FileManager.default
        guard !Self.isLink(folder) else { throw Failure.notScribes(folder) }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var records = Dictionary(readManifest().map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        for (name, snapshot) in snapshots.sorted(by: { $0.key < $1.key }) {
            let staged = file(named: name)
            if Self.exists(staged) {
                guard Self.isFile(staged) else { throw Failure.notScribes(staged) }
                try fileManager.removeItem(at: staged)
            }
            try fileManager.copyItem(at: snapshot, to: staged)
            try fileManager.setAttributes([.modificationDate: now], ofItemAtPath: staged.path(percentEncoded: false))
            records[name] = Staged(name: name, digest: try Self.digest(of: staged), stagedAt: now)
        }
        try writeManifest(records.values.sorted { $0.name < $1.name })
        return folder
    }

    /// Names this installation staged and its sync has not merged yet: no
    /// backup of its own newer than the staging, or than `since`.
    public func pendingNames(installationID: String, since: Date? = nil) -> [String] {
        ownStaged().filter { !isMerged($0, installationID: installationID, since: since) }.map(\.name)
    }

    /// Removes the snapshots this installation staged once its sync merged
    /// them, then the folder if nothing else is in it. Returns whether none
    /// of its snapshots is left to wait for.
    @discardableResult
    public func removeIfMerged(installationID: String, since: Date? = nil) -> Bool {
        let fileManager = FileManager.default
        var remaining: [Staged] = []
        for record in ownStaged() {
            if isMerged(record, installationID: installationID, since: since) {
                try? fileManager.removeItem(at: file(named: record.name))
            } else {
                remaining.append(record)
            }
        }
        try? writeManifest(remaining)
        if remaining.isEmpty {
            removeFolderIfEmpty()
        }
        return remaining.isEmpty
    }

    /// The manifest's snapshots still in place as written: a file, not a
    /// link, with the digest staged. One that is gone or changed is no
    /// longer this installation's to remove.
    func ownStaged() -> [Staged] {
        guard !Self.isLink(folder) else { return [] }
        return readManifest().filter { record in
            let staged = file(named: record.name)
            return Self.isFile(staged) && (try? Self.digest(of: staged)) == record.digest
        }
    }

    private func isMerged(_ record: Staged, installationID: String, since: Date?) -> Bool {
        let backup = syncDirectory.appending(path: installationID, directoryHint: .isDirectory)
            .appending(path: "\(record.name).userdb.txt")
        guard let merged = Self.modificationDate(of: backup) else { return false }
        return merged > max(record.stagedAt, since ?? record.stagedAt)
    }

    private func file(named name: String) -> URL {
        folder.appending(path: "\(name).userdb.txt", directoryHint: .notDirectory)
    }

    /// Without recursing: only an empty folder goes, or one holding only
    /// Finder's .DS_Store.
    private func removeFolderIfEmpty() {
        let path = folder.path(percentEncoded: false)
        guard !Self.isLink(folder), let entries = try? FileManager.default.contentsOfDirectory(atPath: path) else { return }
        if entries == [".DS_Store"] {
            try? FileManager.default.removeItem(at: folder.appending(path: ".DS_Store"))
        } else if !entries.isEmpty {
            return
        }
        rmdir(path)
    }

    private func readManifest() -> [Staged] {
        guard let manifest, let data = try? Data(contentsOf: manifest) else { return [] }
        // Dates keep their fractions of a second: a backup in the same
        // second as the staging but before it must not count.
        return (try? JSONDecoder().decode([Staged].self, from: data)) ?? []
    }

    private func writeManifest(_ records: [Staged]) throws {
        guard let manifest else { return }
        guard !records.isEmpty else {
            if Self.exists(manifest) { try FileManager.default.removeItem(at: manifest) }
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
    private static func type(of url: URL) -> FileAttributeType? {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
    }

    private static func exists(_ url: URL) -> Bool { type(of: url) != nil }
    private static func isLink(_ url: URL) -> Bool { type(of: url) == .typeSymbolicLink }
    private static func isFile(_ url: URL) -> Bool { type(of: url) == .typeRegular }

    private static func digest(of url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
    }
}
