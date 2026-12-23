import Darwin
import Foundation

/// Whether the disk with the user folder has room for librime to work.
///
/// librime must not be left to find out by itself. LevelDB writes when it
/// opens a user dictionary, and when it cannot, librime takes the dictionary
/// for damaged and replaces it with an empty one. A dictionary compiled on a
/// full disk ends as an empty file that librime can never load again.
struct DiskSpace {
    /// What librime is about to do.
    enum Need: CaseIterable {
        /// Run: open the user dictionaries and write what is learned.
        /// LevelDB writes up to 4 MB at a time and merges files of 2 MB.
        case run
        /// Deploy, or sync: compile dictionaries, or write every learned
        /// word out as text. All of rime-ice compiles to about 70 MB, and a
        /// compile with 50 MB fails; this leaves room for larger dictionaries.
        case deploy

        var bytes: Int64 {
            switch self {
            case .run: 16_000_000
            case .deploy: 200_000_000
            }
        }
    }

    /// With this much reported free nothing more is checked. Below it the
    /// number says too little: APFS counts space it no longer hands out as
    /// free (33 MB on a full 200 GB volume) and leaves out what it can purge.
    static let plenty: Int64 = 1_000_000_000

    /// The free space the file system reports, or nil.
    var reported: (URL) -> Int64? = { Self.reportedFree(in: $0) }
    /// Whether the disk really gives this many bytes to a file in the folder.
    var canAllocate: (Int64, URL) -> Bool = { Self.canAllocate($0, in: $1) }

    /// False only when the disk itself refused the space: an answer that is
    /// missing or makes no sense never keeps the input method from working.
    func hasRoom(for need: Need, in directory: URL) -> Bool {
        if let free = reported(directory), free >= Self.plenty { return true }
        return canAllocate(need.bytes, directory)
    }

    static func reportedFree(in directory: URL) -> Int64? {
        var status = statfs()
        guard statfs(directory.path(percentEncoded: false), &status) == 0 else { return nil }
        let (free, overflow) = Int64(clamping: status.f_bavail).multipliedReportingOverflow(by: Int64(status.f_bsize))
        return overflow ? nil : free
    }

    /// Reserves the space for a hidden file and gives it back at once. This
    /// takes no time and writes no data, unlike filling the file.
    static func canAllocate(_ bytes: Int64, in directory: URL) -> Bool {
        let folder = open(directory.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { return true }
        defer { close(folder) }
        var before = stat()
        let hasTimes = fstat(folder, &before) == 0
        // Always the same name: a full disk can refuse to delete it, and the
        // next check then uses it again.
        let name = ".scribe-space-check"
        let file = openat(folder, name, O_RDWR | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return !isFull(errno) }
        var request = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0,
                               fst_length: off_t(bytes), fst_bytesalloc: 0)
        // A file system that cannot reserve space is not a full one.
        let isRefused = fcntl(file, F_PREALLOCATE, &request) != 0 && isFull(errno)
        ftruncate(file, 0)
        unlinkat(folder, name, 0)
        close(file)
        if hasTimes {
            // librime deploys again when the user folder looks changed.
            futimens(folder, [before.st_atimespec, before.st_mtimespec])
        }
        return !isRefused
    }

    private static func isFull(_ error: Int32) -> Bool {
        error == ENOSPC || error == EDQUOT
    }
}
