import Darwin
import Foundation

/// librime's compiled files, in `build` in the user folder.
enum BuildFolder {
    /// Deletes the empty `*.bin` files a compile leaves when the disk fills
    /// up, and returns their names. librime builds a missing file again, but
    /// fails on an empty one in every deploy and every session, so Chinese
    /// input would stay off until someone deleted it by hand.
    ///
    /// Only files directly in the folder, and nothing if `build` is a link:
    /// what it leads to may not be librime's.
    @discardableResult
    static func removeEmptyBinaries(in userDirectory: URL) -> [String] {
        let path = userDirectory.appending(path: "build").path(percentEncoded: false)
        let folder = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { return [] }
        defer { close(folder) }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        let removed = names.filter { name in
            guard name.hasSuffix(".bin") else { return false }
            var status = stat()
            return fstatat(folder, name, &status, AT_SYMLINK_NOFOLLOW) == 0
                && status.st_mode & S_IFMT == S_IFREG && status.st_size == 0
                && unlinkat(folder, name, 0) == 0
        }.sorted()
        if !removed.isEmpty {
            Log.app.error("Deleted empty compiled files: \(removed.joined(separator: ", "), privacy: .public)")
        }
        return removed
    }
}
