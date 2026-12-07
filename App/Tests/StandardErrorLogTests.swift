import Darwin
import Foundation
import Testing

/// Uses a descriptor of its own in place of standard error, so test output
/// is left alone.
@Suite struct StandardErrorLogTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "scribe-stderr-\(UUID().uuidString)", directoryHint: .isDirectory)
    let descriptor: Int32

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        descriptor = open("/dev/null", O_WRONLY)
        try #require(descriptor >= 0)
    }

    private func write(_ text: String) {
        _ = text.withCString { Darwin.write(descriptor, $0, strlen($0)) }
    }

    private func contents(_ name: String) -> String? {
        try? String(contentsOf: directory.appending(path: name), encoding: .utf8)
    }

    private func cleanUp() {
        close(descriptor)
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func writesGoToTheFile() {
        defer { cleanUp() }
        let log = StandardErrorLog(directory: directory, limit: 1024, descriptor: descriptor)
        #expect(log.attach())
        write("lua error\n")
        #expect(contents(StandardErrorLog.fileName) == "lua error\n")
    }

    @Test func appendsAcrossLaunches() {
        defer { cleanUp() }
        let log = StandardErrorLog(directory: directory, limit: 1024, descriptor: descriptor)
        log.attach()
        write("first\n")
        log.attach()
        write("second\n")
        #expect(contents(StandardErrorLog.fileName) == "first\nsecond\n")
        #expect(contents(StandardErrorLog.oldFileName) == nil)
    }

    @Test func trimStartsANewFileOnlyPastTheLimit() {
        defer { cleanUp() }
        let log = StandardErrorLog(directory: directory, limit: 8, descriptor: descriptor)
        log.attach()
        write("12345678")
        log.trim()
        #expect(contents(StandardErrorLog.oldFileName) == nil)

        write("9\n")
        log.trim()
        write("next\n")
        #expect(contents(StandardErrorLog.oldFileName) == "123456789\n")
        #expect(contents(StandardErrorLog.fileName) == "next\n")

        // The previous old file gives way to the next one.
        write("more than eight\n")
        log.trim()
        #expect(contents(StandardErrorLog.oldFileName) == "next\nmore than eight\n")
        #expect(contents(StandardErrorLog.fileName) == "")
    }

    @Test func aLaunchStartsANewFileWhenTheLastOneIsTooBig() throws {
        defer { cleanUp() }
        try "from a long session\n".write(to: directory.appending(path: StandardErrorLog.fileName), atomically: true, encoding: .utf8)
        let log = StandardErrorLog(directory: directory, limit: 8, descriptor: descriptor)
        log.attach()
        write("new\n")
        #expect(contents(StandardErrorLog.oldFileName) == "from a long session\n")
        #expect(contents(StandardErrorLog.fileName) == "new\n")
    }

    @Test func aMissingDirectoryLeavesTheDescriptorAlone() {
        defer { cleanUp() }
        let log = StandardErrorLog(directory: directory.appending(path: "missing"), descriptor: descriptor)
        #expect(!log.attach())
        write("still /dev/null\n")
        #expect(contents(StandardErrorLog.fileName) == nil)
    }
}
