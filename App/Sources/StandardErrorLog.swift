import Darwin
import Foundation

/// Keeps the input method's standard error in the log directory.
///
/// The system sends an input method's standard error to /dev/null, but that
/// is where librime-lua and other plugins report their errors, such as a Lua
/// script a schema names that is missing: they log with a copy of glog of
/// their own, which writes only there. librime's own errors appear here too.
///
/// The file is capped. Once it passes `limit` bytes it becomes
/// stderr.old.log, replacing the one before, and a new file starts, so the
/// two never take much more than twice the limit.
struct StandardErrorLog {
    static let fileName = "stderr.log"
    static let oldFileName = "stderr.old.log"
    static let defaultLimit = 1 << 20

    let file: URL
    let oldFile: URL
    let limit: Int
    /// The descriptor that writes to the file; tests pass one of their own.
    let descriptor: Int32

    init(directory: URL, limit: Int = Self.defaultLimit, descriptor: Int32 = STDERR_FILENO) {
        file = directory.appending(path: Self.fileName)
        oldFile = directory.appending(path: Self.oldFileName)
        self.limit = limit
        self.descriptor = descriptor
    }

    /// Points the descriptor at the file, starting a new file first if the
    /// current one is over the limit. Returns false, leaving the descriptor
    /// as it was, if the file cannot be opened.
    @discardableResult
    func attach() -> Bool {
        let path = file.path(percentEncoded: false)
        var info = stat()
        if stat(path, &info) == 0, info.st_size > limit {
            startNewFile()
        }
        return open()
    }

    /// Starts a new file once the one the descriptor writes to is over the
    /// limit. Cheap enough to call now and then from a timer.
    func trim() {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size > limit else { return }
        startNewFile()
        open()
    }

    private func startNewFile() {
        // Replaces the previous old file; with nothing to move, open makes a new one.
        _ = rename(file.path(percentEncoded: false), oldFile.path(percentEncoded: false))
    }

    @discardableResult
    private func open() -> Bool {
        let opened = Darwin.open(file.path(percentEncoded: false), O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard opened >= 0 else { return false }
        defer { close(opened) }
        return dup2(opened, descriptor) >= 0
    }
}
