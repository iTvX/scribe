import Foundation
import Testing

/// A custom file librime cannot parse has no effect, so the pages show what
/// applies without it. They must say so and not let anyone save over it.
@MainActor @Suite(.serialized) struct SyntaxErrorTests {
    @Test func pagesWhoseFilesAreBrokenAreReadOnly() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "scribe-syntax-\(UUID().uuidString).noindex")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shared = root.appending(path: "shared")
        let user = root.appending(path: "user")
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repo.appending(path: "Tests/Fixtures/rime"), to: shared)
        try Data(contentsOf: repo.appending(path: "SharedSupport/scribe.yaml")).write(to: shared.appending(path: "scribe.yaml"))
        let suite = "scribe.syntax.tests.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        preferences.set(user.path, forKey: "ScribeUserDirectory")
        preferences.set(shared.path, forKey: "ScribeSharedDirectory")
        let directories = SettingsDirectories(defaults: preferences)
        try #require(!directories.isLive)

        func write(_ text: String, to name: String) throws {
            try Data(text.utf8).write(to: user.appending(path: name))
        }
        let defaults = DefaultsModel(directories: directories)
        let looks = LooksModel(directories: directories)
        func load() {
            defaults.load()
            looks.load(activeSchema: nil, schemaName: nil)
        }

        load()
        #expect(defaults.readOnlyReason == nil)
        #expect(looks.readOnlyReason == nil)

        let broken = "patch:\n  menu/page_size: 8\n    style: 1\n"
        try write(broken, to: "default.custom.yaml")
        try write("patch:\n\tstyle/font_point: 20\n", to: "squirrel.custom.yaml")
        load()
        #expect(defaults.readOnlyReason?.hasPrefix("default.custom.yaml 有语法错误，整个文件没有生效") == true)
        #expect(looks.readOnlyReason?.hasPrefix("squirrel.custom.yaml 第 2 行用了 Tab 缩进，整个文件没有生效") == true)
        for reason in [defaults.readOnlyReason, looks.readOnlyReason] { #expect(reason?.contains("「重新读取」") == true) }
        // 打开文件 opens the broken file, whichever it is.
        #expect(defaults.readOnlyFile?.lastPathComponent == "default.custom.yaml")
        #expect(looks.readOnlyFile?.lastPathComponent == "squirrel.custom.yaml")
        defaults.pageSize = 9
        defaults.save(.schemas)
        #expect(try String(contentsOf: user.appending(path: "default.custom.yaml"), encoding: .utf8) == broken)

        try write(broken, to: "scribe.custom.yaml")
        load()
        #expect(looks.readOnlyReason?.hasPrefix("scribe.custom.yaml 有语法错误，整个文件没有生效") == true)

        // Fixed in an editor, then 重新读取: editable again.
        try write("patch:\n  menu/page_size: 8\n", to: "default.custom.yaml")
        try write("patch:\n  appearance/layout: linear\n", to: "scribe.custom.yaml")
        try write("patch:\n  style/font_point: 20\n", to: "squirrel.custom.yaml")
        defaults.reload()
        looks.reload()
        #expect(defaults.readOnlyReason == nil && defaults.readOnlyFile == nil)
        #expect(looks.readOnlyReason == nil && looks.readOnlyFile == nil)
        #expect(looks.row("appearance/font/size").value == "20")
    }
}
