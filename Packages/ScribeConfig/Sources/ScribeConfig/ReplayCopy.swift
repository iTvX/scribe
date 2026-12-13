import Foundation

/// A copy of a user directory that a replay can deploy into without
/// touching the original: `Scribe --replay FILE` without USER_DIR.
public enum ReplayCopy {
    public enum Failure: Error, Equatable {
        /// The copy would land inside the directory it copies, or around it.
        case overlaps
    }

    /// Copies `source`'s entries into the new directory `destination`,
    /// leaving out the user dictionaries (`*.userdb`), which the running
    /// input method keeps open. A link, the user directory itself included,
    /// is copied as what it points to, so deploying in the copy never writes
    /// through it into the original; a link to nothing is left out.
    public static func make(of source: URL, at destination: URL) throws {
        let fileManager = FileManager.default
        let root = source.resolvingSymlinksInPath().standardizedFileURL
        // The destination does not exist yet; resolve the folder it goes in.
        let target = destination.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath()
            .appending(path: destination.standardizedFileURL.lastPathComponent, directoryHint: .isDirectory)
        guard !contains(root, target), !contains(target, root) else { throw Failure.overlaps }
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        for name in try fileManager.contentsOfDirectory(atPath: root.path(percentEncoded: false)) where !name.hasSuffix(".userdb") {
            let item = root.appending(path: name).resolvingSymlinksInPath()
            guard fileManager.fileExists(atPath: item.path(percentEncoded: false)) else { continue }
            try fileManager.copyItem(at: item, to: target.appending(path: name))
        }
    }

    private static func contains(_ directory: URL, _ other: URL) -> Bool {
        let parent = directory.pathComponents
        return other.pathComponents.starts(with: parent)
    }
}
