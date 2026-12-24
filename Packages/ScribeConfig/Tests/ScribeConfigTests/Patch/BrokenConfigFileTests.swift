import Foundation
import RimeKit
@testable import ScribeConfig
import Testing

@MainActor
@Suite("broken config files", .serialized)
struct BrokenConfigFileTests {
    static let broken = "patch:\n  menu/page_size: 8\n    style: 1\n"

    /// Deleted when it goes away.
    private final class Directory {
        let url: URL

        init() throws {
            url = FileManager.default.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        deinit { try? FileManager.default.removeItem(at: url) }
    }

    private let root: Directory
    private var directory: URL { root.url }

    init() throws {
        root = try Directory()
    }

    private func check(_ text: String) throws -> BrokenConfigFile? {
        try Data(text.utf8).write(to: directory.appending(path: "a.custom.yaml"))
        return BrokenConfigFile(named: "a.custom.yaml", in: directory)
    }

    @Test func findsFilesLibrimeCannotParse() throws {
        #expect(try check(Self.broken) == BrokenConfigFile(name: "a.custom.yaml"))
        for fine in ["", "\n", "# 注释\n", "\u{FEFF}patch:\n  a: 1\n", "patch: {a: 1}\n", "patch:\n", "a: &x 1\nb: *x\n"] {
            #expect(try check(fine) == nil, "\(fine)")
        }
    }

    /// Only files librime opens can be broken.
    @Test func whatCannotBeReadIsNotBroken() throws {
        let fileManager = FileManager.default
        let file = directory.appending(path: "a.custom.yaml")
        #expect(BrokenConfigFile(named: "a.custom.yaml", in: directory) == nil)
        try fileManager.createSymbolicLink(at: file, withDestinationURL: directory.appending(path: "nowhere.yaml"))
        #expect(BrokenConfigFile(named: "a.custom.yaml", in: directory) == nil)
        // A link to a broken file is one librime follows.
        try Data(Self.broken.utf8).write(to: directory.appending(path: "nowhere.yaml"))
        #expect(BrokenConfigFile(named: "a.custom.yaml", in: directory) != nil)
        try fileManager.setAttributes([.posixPermissions: 0], ofItemAtPath: directory.appending(path: "nowhere.yaml").path)
        #expect(BrokenConfigFile(named: "a.custom.yaml", in: directory) == nil)
        try fileManager.removeItem(at: file)
        try fileManager.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(BrokenConfigFile(named: "a.custom.yaml", in: directory) == nil)
        // A pipe would never finish reading.
        try fileManager.removeItem(at: file)
        #expect(mkfifo(file.path, 0o600) == 0)
        #expect(BrokenConfigFile(named: "a.custom.yaml", in: directory) == nil)
    }

    @Test func namesTheLineOnlyForATab() throws {
        #expect(try check("# x\npatch:\n\tmenu/page_size: 8\n  b: 1\n")?.tabLine == 3)
        #expect(try check("\u{FEFF}patch:\r\n  a: 1\r\n\tb: 1\r\n")?.tabLine == 3)
        // Broken before the tab.
        #expect(try check("a: b: c\npatch:\n\tx: 1\n") == BrokenConfigFile(name: "a.custom.yaml"))
        #expect(try check(Self.broken)?.tabLine == nil)
    }

    /// The pages show the values without the file, and say so.
    @Test func thePagesBecomeReadOnly() throws {
        let engine = LibrimeEngine.shared
        #expect(!engine.isRunning)
        defer { engine.stop() }
        let user = directory.appending(path: "user")
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        let shared = CustomPatchWriterTests.shared
        func defaults() throws -> RimeDefaults { try RimeDefaults.load(userDirectory: user, sharedDirectory: shared) }
        try Data(Self.broken.utf8).write(to: user.appending(path: "default.custom.yaml"))
        #expect(try defaults().editProblem == .syntaxError(BrokenConfigFile(name: "default.custom.yaml")))
        #expect(try defaults().pageSize == 5)
        try Data("patch:\n\tmenu/page_size: 8\n".utf8).write(to: user.appending(path: "default.custom.yaml"))
        #expect(try defaults().editProblem == .syntaxError(BrokenConfigFile(name: "default.custom.yaml", tabLine: 2)))
        try Data("patch:\n  menu/page_size: 8\n".utf8).write(to: user.appending(path: "default.custom.yaml"))
        #expect(try defaults().editProblem == nil)
        #expect(try defaults().pageSize == 8)
    }

    @Test func theAppearancePageChecksBothFiles() throws {
        let engine = LibrimeEngine.shared
        #expect(!engine.isRunning)
        defer { engine.stop() }
        let (shared, user) = try AppearanceSettingsTests.makeDirectories(in: directory)
        func problem() throws -> PatchSaveError? {
            try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil).editProblem
        }
        #expect(try problem() == nil)
        let squirrel = user.appending(path: "squirrel.custom.yaml")
        try Data(Self.broken.utf8).write(to: squirrel)
        #expect(try problem() == .syntaxError(BrokenConfigFile(name: "squirrel.custom.yaml")))
        try Data(Self.broken.utf8).write(to: user.appending(path: "scribe.custom.yaml"))
        #expect(try problem() == .syntaxError(BrokenConfigFile(name: "scribe.custom.yaml")))
        // The page never writes squirrel.custom.yaml, so its layout does not matter.
        try FileManager.default.removeItem(at: user.appending(path: "scribe.custom.yaml"))
        try Data("patch: {style/font_point: 20}\n".utf8).write(to: squirrel)
        #expect(try problem() == nil)
    }
}
