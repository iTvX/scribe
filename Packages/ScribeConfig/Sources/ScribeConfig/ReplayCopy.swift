import Foundation

/// A copy of a user directory that a replay can deploy into without
/// touching the original: `Scribe --replay FILE` without USER_DIR.
public enum ReplayCopy {
    public enum Failure: Error, Equatable {
        /// The copy would land inside the directory it copies, or around it.
        case overlaps
    }

    /// Copies `source` into the new directory `destination`, leaving out the
    /// user dictionaries (`*.userdb`), which the running input method keeps
    /// open. At every depth a link, the user directory itself included, is
    /// copied as what it points to, so deploying in the copy never writes
    /// through it into the original. A link to nothing, a link back into a
    /// folder being copied, one to a folder around the copy, and anything
    /// but files and folders are left out.
    public static func make(of source: URL, at destination: URL) throws {
        let root = source.resolvingSymlinksInPath().standardizedFileURL
        // The destination does not exist yet; resolve the folder it goes in.
        let target = destination.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath()
            .appending(path: destination.standardizedFileURL.lastPathComponent, directoryHint: .isDirectory)
        guard !contains(root, target), !contains(target, root) else { throw Failure.overlaps }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try copyContents(of: root, into: target, copy: target, copying: [key(root)])
    }

    /// `copying` holds the folders on the way down, to stop at a link back.
    private static func copyContents(of directory: URL, into folder: URL, copy: URL, copying: Set<String>) throws {
        let fileManager = FileManager.default
        for name in try fileManager.contentsOfDirectory(atPath: directory.path(percentEncoded: false)) where !name.hasSuffix(".userdb") {
            let item = directory.appending(path: name).resolvingSymlinksInPath().standardizedFileURL
            let path = key(item)
            let type = (try? fileManager.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
            let destination = folder.appending(path: name)
            switch type {
            case .typeRegular:
                try fileManager.copyItem(at: item, to: destination)
            case .typeDirectory where !copying.contains(path) && !contains(item, copy) && !contains(copy, item):
                try fileManager.createDirectory(at: destination, withIntermediateDirectories: false)
                try copyContents(of: item, into: destination, copy: copy, copying: copying.union([path]))
            default:
                continue
            }
        }
    }

    /// The path without a trailing "/", the same for a folder however named.
    private static func key(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    private static func contains(_ directory: URL, _ other: URL) -> Bool {
        other.standardizedFileURL.pathComponents.starts(with: directory.standardizedFileURL.pathComponents)
    }
}
