import Foundation

/// When the files a page shows were last changed and how long they were, to
/// tell whether another program changed one since the page read them.
struct FileStamps: Equatable {
    private struct Stamp: Equatable {
        var seconds: Int
        var nanoseconds: Int
        var size: Int64
    }

    /// By path; a missing file has none.
    private var stamps: [String: Stamp] = [:]

    /// Follows links, as reading does.
    init(of files: [URL]) {
        for file in files {
            let path = file.path(percentEncoded: false)
            var info = stat()
            guard stat(path, &info) == 0 else { continue }
            stamps[path] = Stamp(seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec, size: info.st_size)
        }
    }

    /// The stamps of `files` now, with those already taken as they are.
    func covering(_ files: [URL]) -> FileStamps {
        var result = FileStamps(of: files)
        result.stamps.merge(stamps.filter { result.stamps[$0.key] != nil }) { $1 }
        return result
    }
}
