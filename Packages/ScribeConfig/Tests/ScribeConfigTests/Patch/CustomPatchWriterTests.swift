import Foundation
import RimeKit
@testable import ScribeConfig
import Testing

/// Saves through real librime. Everything that runs the engine happens in
/// one synchronous main-actor test, which leaves it stopped.
@MainActor
@Suite("custom patch writer", .serialized)
struct CustomPatchWriterTests {
    static let shared = FakeRimeDirectory.fixture.deletingLastPathComponent().appending(path: "rime", directoryHint: .isDirectory)

    static let defaultCustom = """
        # 中书测试：手写的 default.custom.yaml
        patch:
          # 方案
          schema_list:
          - schema: scribe_test
          # - schema: luna_pinyin
          menu: {page_size: 5}
          schema_list/+:
            - schema: scribe_test
          switcher/hotkeys:
            - F4
        # 结尾的注释

        """

    @Test func savesOnlyWhatLibrimeConfirms() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let user = root.appending(path: "Scribe", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        let file = user.appending(path: "default.custom.yaml")
        try Data(Self.defaultCustom.utf8).write(to: file)
        let engine = LibrimeEngine.shared
        #expect(!engine.isRunning)
        defer { engine.stop() }

        // What librime makes of the file now: schema_list/+ appends a duplicate.
        let before = try RimeDefaults.load(userDirectory: user, sharedDirectory: Self.shared)
        #expect(before.schemaIDs == ["scribe_test", "scribe_test"])
        #expect(before.pageSize == 5)
        #expect(before.switcherHotkeys == ["F4"])
        #expect(before.switchKey.isEmpty)
        #expect(before.customText == Self.defaultCustom)
        #expect(!engine.isRunning)

        // Set four keys; schema_list/+ is superseded, menu: {page_size: 5} stays.
        let writer = CustomPatchWriter(userDirectory: user, sharedDirectory: Self.shared)
        let result = try writer.save("default", changes: [
            .set("schema_list", [["schema": "scribe_test"]]),
            .set("menu/page_size", 8),
            .set("switcher/hotkeys", ["Control+grave", "F4"]),
            .set("ascii_composer/switch_key", ["Shift_L": "commit_code", "Caps_Lock": "clear"]),
        ], expectedOriginal: before.customText)
        #expect(result.supersededKeys == ["schema_list/+"])
        #expect(result.file.path(percentEncoded: false) == CustomPatchWriter.resolvedFile(file).path(percentEncoded: false))
        let saved = """
            # 中书测试：手写的 default.custom.yaml
            patch:
              # 方案
              schema_list:
                - schema: scribe_test
              # - schema: luna_pinyin
              menu: {page_size: 5}
              switcher/hotkeys:
                - Control+grave
                - F4
              menu/page_size: 8
              ascii_composer/switch_key:
                Caps_Lock: clear
                Shift_L: commit_code
            # 结尾的注释

            """
        #expect(try String(contentsOf: file, encoding: .utf8) == saved)
        let after = try RimeDefaults.load(userDirectory: user, sharedDirectory: Self.shared)
        #expect(after.schemaIDs == ["scribe_test"])
        #expect(after.pageSize == 8)
        #expect(after.switcherHotkeys == ["Control+grave", "F4"])
        #expect(after.switchKey == ["Shift_L": "commit_code", "Caps_Lock": "clear"])
        #expect(!engine.isRunning)
        let leftovers = try fileManager.contentsOfDirectory(atPath: user.path(percentEncoded: false))
        #expect(leftovers == ["default.custom.yaml"])

        // A file that changed since the page loaded it is left alone.
        #expect(throws: PatchSaveError.changedOnDisk) {
            try writer.save("default", changes: [.set("menu/page_size", 9)], expectedOriginal: Self.defaultCustom)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == saved)

        // A value librime cannot apply is rejected before anything is written:
        // patching inside a list fails, so default.yaml does not build at all.
        let conflict = saved.replacingOccurrences(of: "menu: {page_size: 5}", with: "menu: [oops]")
        try Data(conflict.utf8).write(to: file)
        #expect(throws: PatchSaveError.notEffective(key: "menu/page_size", expected: "9", actual: nil)) {
            try writer.save("default", changes: [.set("menu/page_size", 9)], expectedOriginal: conflict)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == conflict)

        // Text that only differs in Unicode normalization is a different file.
        try Data("# caf\u{E9}\n".utf8 + Array(saved.utf8)).write(to: file)
        #expect(throws: PatchSaveError.changedOnDisk) {
            try writer.save("default", changes: [.set("menu/page_size", 9)], expectedOriginal: "# cafe\u{301}\n" + saved)
        }
        #expect(fileManager.contents(atPath: file.path(percentEncoded: false)) == Data("# caf\u{E9}\n".utf8 + Array(saved.utf8)))

        // A file that is not valid UTF-8, such as a GBK comment, is refused
        // and left byte for byte as it was.
        let gbk = Data([0x23, 0x20, 0xB2, 0xE2, 0xCA, 0xD4, 0x0A]) + Data(saved.utf8)
        try gbk.write(to: file)
        let notUTF8 = try RimeDefaults.load(userDirectory: user, sharedDirectory: Self.shared)
        #expect(notUTF8.editProblem == .notUTF8)
        #expect(notUTF8.pageSize == 8)
        #expect(throws: PatchSaveError.notUTF8) {
            try writer.save("default", changes: [.set("menu/page_size", 9)], expectedOriginal: notUTF8.customText)
        }
        #expect(fileManager.contents(atPath: file.path(percentEncoded: false)) == gbk)
        try Data(saved.utf8).write(to: file)

        // A layout the editor refuses.
        let flow = "patch: {menu/page_size: 5}\n"
        try Data(flow.utf8).write(to: file)
        #expect(try RimeDefaults.load(userDirectory: user, sharedDirectory: Self.shared).editProblem
                == .unsupportedLayout(line: 1, reason: .flowPatch))
        #expect(throws: PatchSaveError.unsupportedLayout(line: 1, reason: .flowPatch)) {
            try writer.save("default", changes: [.set("menu/page_size", 9)], expectedOriginal: flow)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == flow)

        // The checks need the engine to themselves.
        engine.start(RimeConfiguration(sharedDataDirectory: Self.shared, userDataDirectory: user, minimumLogLevel: 2))
        #expect(throws: PatchSaveError.engineBusy) {
            try writer.save("default", changes: [.set("menu/page_size", 9)], expectedOriginal: flow)
        }
        engine.stop()

        // A symbolic link: the target changes and the link stays a link.
        let dotfiles = user.appending(path: "dotfiles", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let target = dotfiles.appending(path: "default.custom.yaml")
        try Data(Self.defaultCustom.utf8).write(to: target)
        try fileManager.removeItem(at: file)
        try fileManager.createSymbolicLink(atPath: file.path(percentEncoded: false), withDestinationPath: "dotfiles/default.custom.yaml")
        let linked = try writer.save("default", changes: [.set("menu/page_size", 7)], expectedOriginal: Self.defaultCustom)
        #expect(try fileManager.destinationOfSymbolicLink(atPath: file.path(percentEncoded: false)) == "dotfiles/default.custom.yaml")
        #expect(linked.file.path(percentEncoded: false) == CustomPatchWriter.resolvedFile(target).path(percentEncoded: false))
        #expect(try String(contentsOf: target, encoding: .utf8).contains("  menu/page_size: 7\n"))
        #expect(try RimeDefaults.load(userDirectory: user, sharedDirectory: Self.shared).pageSize == 7)

        // A user directory with no custom file gets a new one.
        try fileManager.removeItem(at: file)
        let created = try writer.save("default", changes: [.set("menu/page_size", 6)], expectedOriginal: nil)
        #expect(created.supersededKeys.isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == "patch:\n  menu/page_size: 6\n")
        #expect(!engine.isRunning)
    }

    @Test func savesAConversionNextToExistingEntries() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: root) }
        let shared = root.appending(path: "shared", directoryHint: .isDirectory)
        let user = root.appending(path: "Scribe", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: shared, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        try fileManager.copyItem(at: ConfigFixtures.squirrelYAML, to: shared.appending(path: "squirrel.yaml"))
        try fileManager.copyItem(at: ConfigFixtures.scribeYAML, to: shared.appending(path: "scribe.yaml"))
        let squirrelCustom = user.appending(path: "squirrel.custom.yaml")
        try fileManager.copyItem(at: ConfigFixtures.directory.appending(path: "max-sample/squirrel.custom.yaml"), to: squirrelCustom)
        let squirrelBytes = fileManager.contents(atPath: squirrelCustom.path(percentEncoded: false))
        let file = user.appending(path: "scribe.custom.yaml")
        let original = """
            # 中书测试：已有几项的 scribe.custom.yaml
            patch:
              # 自己写的字体
              appearance/font:
                face: Avenir
              themes/mine:
                name: 我的主题
                light:
                  background: "#FFFFFF"
              appearance/theme: mine  # 先用自己的
            # 结尾的注释

            """
        try Data(original.utf8).write(to: file)
        let engine = LibrimeEngine.shared
        defer { engine.stop() }

        let settings = try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil)
        let conversion = try #require(settings.conversion)
        #expect(!conversion.isEmpty)
        // Nothing scribe.yaml already sets is converted.
        for entry in conversion.entries {
            #expect(settings.scribe.node(at: entry.key) == nil, "\(entry.key)")
        }
        #expect(!conversion.entries.contains { ["appearance/theme", "appearance/font/face", "themes/mine"].contains($0.key) })

        let writer = CustomPatchWriter(userDirectory: user, sharedDirectory: shared)
        _ = try writer.save("scribe", changes: conversion.entries.map { .set($0.key, $0.value) },
                            expectedOriginal: settings.customText)
        let saved = try String(contentsOf: file, encoding: .utf8)
        // Taking the new entries out again gives back the file byte for byte.
        var editor = try CustomPatchEditor(text: saved)
        for entry in conversion.entries {
            let removed = editor.remove(entry.key)
            #expect(removed, "\(entry.key)")
        }
        #expect(editor.text == original)

        let converted = try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil)
        #expect(converted.conversion?.isEmpty == true)
        #expect(converted.appearance() == settings.appearance())
        #expect(converted.loadedValue(at: "appearance/font/face") == "Avenir")
        #expect(converted.loadedValue(at: "appearance/theme") == "mine")
        #expect(fileManager.contents(atPath: squirrelCustom.path(percentEncoded: false)) == squirrelBytes)
        #expect(try names(in: user) == ["scribe.custom.yaml", "squirrel.custom.yaml"])
        #expect(!engine.isRunning)
    }

    @Test func savesAppearanceToScribeCustom() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: root) }
        let (shared, user) = try AppearanceSettingsTests.makeDirectories(in: root)
        let file = user.appending(path: "scribe.custom.yaml")
        try Data("""
            # 中书测试：手写的 scribe.custom.yaml
            patch:
              # 外观
              appearance/theme: native
              appearance/font/size: 14  # 字号
            # 结尾的注释

            """.utf8).write(to: file)
        let engine = LibrimeEngine.shared
        defer { engine.stop() }

        let loaded = try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil)
        let writer = CustomPatchWriter(userDirectory: user, sharedDirectory: shared)
        let result = try writer.save("scribe", changes: [
            .set("appearance/theme", "lost_temple"),
            .set("appearance/dark_theme", "mojave_dark"),
            .set("appearance/font/size", "18"),
            .set("appearance/layout", "linear"),
        ], expectedOriginal: loaded.customText)
        #expect(result.supersededKeys.isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == """
            # 中书测试：手写的 scribe.custom.yaml
            patch:
              # 外观
              appearance/theme: lost_temple
              appearance/font/size: 18  # 字号
              appearance/dark_theme: mojave_dark
              appearance/layout: linear
            # 结尾的注释

            """)
        let saved = try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil)
        #expect(saved.appearance().light.colorSchemeID == "lost_temple")
        #expect(saved.appearance().dark?.colorSchemeID == "mojave_dark")
        #expect(saved.loadedValue(at: "appearance/font/size") == "18")
        #expect(saved.loadedValue(at: "appearance/layout") == "linear")
        #expect(saved.provenance(of: "appearance/layout") == .ownEntry)

        // 恢复默认 removes the entry; Squirrel's value applies again.
        _ = try writer.save("scribe", changes: [.remove("appearance/font/size")], expectedOriginal: saved.customText)
        #expect(try String(contentsOf: file, encoding: .utf8).contains("appearance/font/size") == false)
        let reset = try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil)
        #expect(reset.provenance(of: "appearance/font/size") == .squirrelOrDefault)
        #expect(reset.loadedValue(at: "appearance/font/size") == loaded.squirrel.node(at: "style/font_point"))
        #expect(!engine.isRunning)
    }
}

@MainActor
@Suite("schema catalog", .serialized)
struct SchemaCatalogTests {
    @Test func scansUserAndSharedSchemas() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let user = root.appending(path: "Scribe", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: user.appending(path: "build"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        func write(_ text: String, _ path: String) throws {
            try Data(text.utf8).write(to: user.appending(path: path))
        }
        try write("schema:\n  schema_id: scribe_test\n  name: 用户版\n  author: 中书\n", "scribe_test.schema.yaml")
        try write("schema:\n  schema_id: rime_ice\n  name: 雾凇拼音\n  author:\n    - Dvel\n    - 雾凇\n  description: |\n    测试\n", "rime_ice.schema.yaml")
        try write("schema:\n  name: 没有 ID\n", "broken.schema.yaml")
        try write("not: [a schema\n", "unreadable.schema.yaml")
        try write("var:\n  previously_selected_schema: rime_ice\n", "user.yaml")
        try write("schema:\n  schema_id: rime_ice\nmenu:\n  page_size: 7\nascii_composer:\n  switch_key:\n    Shift_L: commit_code\n",
                  "build/rime_ice.schema.yaml")
        try write("schema:\n  schema_id: scribe_test\n", "build/scribe_test.schema.yaml")

        let schemas = SchemaCatalog.scan(userDirectory: user, sharedDirectory: CustomPatchWriterTests.shared)
        #expect(schemas == [
            SchemaInfo(id: "rime_ice", name: "雾凇拼音", authors: ["Dvel", "雾凇"], description: "测试\n", isInUserDirectory: true),
            SchemaInfo(id: "scribe_test", name: "用户版", authors: ["中书"], description: nil, isInUserDirectory: true),
        ])
        let sharedOnly = SchemaCatalog.scan(userDirectory: root.appending(path: "missing"), sharedDirectory: CustomPatchWriterTests.shared)
        #expect(sharedOnly == [SchemaInfo(id: "scribe_test", name: "Scribe Test", authors: [], description: nil, isInUserDirectory: false)])

        #expect(SchemaCatalog.activeSchema(userDirectory: user) == "rime_ice")
        #expect(SchemaCatalog.activeSchema(userDirectory: root) == nil)
        #expect(SchemaCatalog.overrides(for: ["scribe_test", "rime_ice", "luna_pinyin"], userDirectory: user) == [
            SchemaOverride(schemaID: "rime_ice", pageSize: 7, switchKey: ["Shift_L": "commit_code"]),
        ])
        #expect(!LibrimeEngine.shared.isRunning)
    }

    /// librime writes default.yaml's page size into every schema it deploys.
    @Test func onlySchemasWithTheirOwnPageSizeOverrideIt() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let (shared, user) = (root.appending(path: "shared"), root.appending(path: "Scribe"))
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        try fileManager.copyItem(at: CustomPatchWriterTests.shared, to: shared)
        // scribe_test sets 5, which is also what default.yaml has.
        let source = try ConfigFixtures.text(shared.appending(path: "scribe_test.schema.yaml"))
        #expect(source.contains("menu:\n  page_size: 5\n"))
        let plain = source.replacing("menu:\n  page_size: 5\n", with: "")
        let ids = ["scribe_test", "plain", "patched"]
        for id in ["plain", "patched"] {
            try Data(plain.replacing("schema_id: scribe_test", with: "schema_id: \(id)").utf8)
                .write(to: user.appending(path: "\(id).schema.yaml"))
        }
        try Data("patch:\n  \"menu/page_size\": 7\n".utf8).write(to: user.appending(path: "patched.custom.yaml"))
        let list = ids.map { "    - schema: \($0)\n" }.joined()
        try Data("patch:\n  schema_list:\n\(list)".utf8).write(to: user.appending(path: "default.custom.yaml"))

        let engine = LibrimeEngine.shared
        engine.start(RimeConfiguration(sharedDataDirectory: shared, userDataDirectory: user, minimumLogLevel: 2))
        #expect(engine.deploy())
        engine.stop()
        #expect(try ConfigFixtures.text(user.appending(path: "build/plain.schema.yaml")).contains("page_size: 5"))
        let overrides = SchemaCatalog.overrides(for: ids, userDirectory: user, sharedDirectory: shared)
        #expect(overrides.map(\.schemaID) == ids)
        #expect(overrides.map(\.pageSize) == [5, nil, 7])
    }

    /// A schema taken off the list keeps its old build, with the page size of
    /// then. Back on the list, that is not its own before the next deploy.
    @Test func aBuildFromBeforeThePageSizeChangedIsNoOverride() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "ScribeConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let (shared, user) = (root.appending(path: "shared"), root.appending(path: "Scribe"))
        defer { try? fileManager.removeItem(at: root) }
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        try fileManager.copyItem(at: CustomPatchWriterTests.shared, to: shared)
        let source = try ConfigFixtures.text(shared.appending(path: "scribe_test.schema.yaml"))
        try Data(source.replacing("menu:\n  page_size: 5\n", with: "").replacing("schema_id: scribe_test", with: "schema_id: plain").utf8)
            .write(to: user.appending(path: "plain.schema.yaml"))
        let custom = user.appending(path: "default.custom.yaml")
        // librime compares whole seconds, so each version of the file is a minute newer.
        for (minute, text) in ["{schema_list: [{schema: plain}]}", "{schema_list: [{schema: scribe_test}], menu/page_size: 9}"].enumerated() {
            try Data("patch: \(text)\n".utf8).write(to: custom)
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(minute) * 60)
            try fileManager.setAttributes([.modificationDate: date], ofItemAtPath: custom.path(percentEncoded: false))
            let engine = LibrimeEngine.shared
            engine.start(RimeConfiguration(sharedDataDirectory: shared, userDataDirectory: user, minimumLogLevel: 2))
            #expect(engine.deploy())
            engine.stop()
        }
        #expect(try ConfigFixtures.text(user.appending(path: "build/default.yaml")).contains("page_size: 9"))
        #expect(try ConfigFixtures.text(user.appending(path: "build/plain.schema.yaml")).contains("page_size: 5"))
        let overrides = SchemaCatalog.overrides(for: ["scribe_test", "plain"], userDirectory: user, sharedDirectory: shared)
        #expect(overrides.filter { $0.pageSize != nil }.map(\.schemaID) == ["scribe_test"])
    }
}
