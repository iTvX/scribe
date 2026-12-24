import Foundation
import ScribeConfig
import Testing

/// What happens to the pages when the app comes back to the front.
@MainActor @Suite(.serialized) struct SettingsReloaderTests {
    let fixture: LooksFixture
    let defaults: DefaultsModel
    let looks: LooksModel

    init() throws {
        fixture = try LooksFixture(files: [
            "default.custom.yaml": "patch:\n  menu/page_size: 6\n",
            "scribe.custom.yaml": "patch:\n  appearance/font/size: 20\n",
            "user.yaml": "var:\n  previously_selected_schema: luna_pinyin\n",
        ])
        defaults = DefaultsModel(directories: fixture.directories)
        defaults.load()
        looks = fixture.model(schema: defaults.activeSchema, name: "朙月拼音")
    }

    private func write(_ text: String, to name: String) throws {
        let file = fixture.user.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func activate(busy: Bool = false) {
        SettingsReloader(defaults: defaults, looks: looks) { busy }.reloadIfChanged()
    }

    private var size: String { looks.row("appearance/font/size").value }

    @Test func showsWhatAnotherProgramWrote() throws {
        activate()
        #expect(!defaults.isOutdated && !looks.isOutdated)
        try write("patch:\n  menu/page_size: 9\n", to: "default.custom.yaml")
        try write("patch:\n  appearance/font/size: 24\n", to: "scribe.custom.yaml")
        #expect(defaults.isOutdated && looks.isOutdated)
        activate(busy: true)
        #expect(defaults.pageSize == 6 && size == "20")
        activate()
        #expect(defaults.pageSize == 9 && size == "24")
        #expect(!defaults.isOutdated && !looks.isOutdated)
    }

    @Test(arguments: ["squirrel.custom.yaml", "squirrel.yaml", "scribe.yaml", "build/luna_pinyin.schema.yaml"])
    func looksDependOn(_ name: String) throws {
        try write("a: 1\n", to: name)
        #expect(looks.isOutdated)
    }

    @Test(arguments: ["default.yaml", "new.schema.yaml", "luna_pinyin.custom.yaml", "build/default.yaml"])
    func schemasDependOn(_ name: String) throws {
        defaults.addSchema("luna_pinyin")
        defaults.save(.schemas)
        #expect(!defaults.isOutdated)
        try write("a: 1\n", to: name)
        #expect(defaults.isOutdated)
    }

    @Test func unsavedEditsStay() throws {
        looks.setField("appearance/font/size", text: "30")
        defaults.hotkeys.append("F5")
        try write("patch:\n  menu/page_size: 9\n", to: "default.custom.yaml")
        try write("patch:\n  appearance/font/size: 24\n", to: "scribe.custom.yaml")
        activate()
        #expect(size == "30" && looks.hasEdits)
        // 输入方案 saves to the same file as 快捷键, which has the edit.
        #expect(defaults.pageSize == 6 && defaults.hasEdits(.shortcuts))
        // A save finds the change itself.
        looks.save()
        #expect(looks.status?.isError == true)
        looks.revert()
        defaults.revert(.shortcuts)
        #expect(size == "24" && defaults.pageSize == 9)
    }

    /// A file that is still being written can have no list there, or none
    /// yet. The page shows no schemas then, which is no edit: 保存 leaves the
    /// key alone, and the schemas are shown once the file has them.
    @Test(arguments: ["", " luna_pinyin", " {schema: luna_pinyin}", " []"])
    func aMissingSchemaListIsNoEdit(_ list: String) throws {
        try write("patch:\n  schema_list:\(list)\n", to: "default.custom.yaml")
        activate()
        #expect(defaults.schemaItems.isEmpty && !defaults.hasEdits(.schemas))
        defaults.pageSize = 9
        defaults.save(.schemas)
        #expect(defaults.statuses[.schemas]?.isError == false)
        #expect(try fixture.text("default.custom.yaml") == "patch:\n  schema_list:\(list)\n  menu/page_size: 9\n")
        try write("patch:\n  schema_list:\n    - schema: luna_pinyin\n", to: "default.custom.yaml")
        activate()
        #expect(defaults.schemaItems.map(\.schemaID) == ["luna_pinyin"] && !defaults.hasEdits(.schemas))
    }

    @Test func theLastSaveIsStillSaidAndRowsStayTheSame() throws {
        looks.setField("appearance/font/size", text: "30")
        looks.save()
        defaults.pageSize = 7
        defaults.save(.schemas)
        let said = (try #require(looks.status), try #require(defaults.statuses[.schemas]))
        let rows = defaults.schemaItems.map(\.id)
        try write("config_version: '2'\n", to: "default.yaml")
        try write("x: 1\n", to: "scribe.yaml")
        activate()
        #expect(!looks.isOutdated && !defaults.isOutdated)
        #expect(looks.status == said.0 && defaults.statuses[.schemas] == said.1)
        if !defaults.schemaItems.isEmpty { #expect(defaults.schemaItems.map(\.id) == rows) }
    }

    /// The active schema's style applies on 外观.
    @Test func followsTheActiveSchema() throws {
        try write("var:\n  previously_selected_schema: other\n", to: "user.yaml")
        activate()
        #expect(defaults.activeSchema == "other" && looks.schemaID == "other")
        #expect(!defaults.isOutdated)
    }

    @Test func aFixedFileMakesThePageEditableAgain() throws {
        try write("patch:\n\ta: 1\n", to: "scribe.custom.yaml")
        activate()
        #expect(looks.readOnlyReason != nil)
        try write("patch:\n  appearance/font/size: 25\n", to: "scribe.custom.yaml")
        activate()
        #expect(looks.readOnlyReason == nil && size == "25")
    }
}
