import ScribeConfig
import Testing

@MainActor struct SaveBarTests {
    @Test func newEditsReplaceTheLastSuccessButNotAnError() {
        func message(_ status: SaveStatus?, readOnly: String? = nil, hasEdits: Bool) -> SaveBar.Message {
            SaveBar(status: status, readOnlyReason: readOnly, hasEdits: hasEdits, revert: {}, save: {}).message
        }
        let saved = SaveStatus(message: "已保存", isError: false)
        let failed = SaveStatus(message: "没有保存", isError: true)
        #expect(message(saved, hasEdits: false) == .outcome(saved))
        #expect(message(saved, hasEdits: true) == .unsaved)
        #expect(message(failed, hasEdits: true) == .outcome(failed))
        #expect(message(nil, hasEdits: true) == .unsaved)
        #expect(message(nil, hasEdits: false) == .idle)
        #expect(message(nil, readOnly: "只读", hasEdits: false) == .readOnly("只读"))
        // It explains why the last save, or these edits, cannot be followed by another.
        #expect(message(saved, readOnly: "只读", hasEdits: false) == .readOnly("只读"))
        #expect(message(failed, readOnly: "只读", hasEdits: true) == .readOnly("只读"))
    }

    /// On the real pages, which use the same bar.
    @Test func aSaveThenAnotherEditSaysUnsaved() throws {
        let fixture = try LooksFixture()
        let model = DefaultsModel(directories: fixture.directories)
        model.load()
        for size in [7, 8] {
            model.pageSize = size
            #expect(SaveBar(model: model, page: .schemas).message == .unsaved)
            model.save(.schemas)
            #expect(model.statuses[.schemas]?.isError == false)
            #expect(SaveBar(model: model, page: .schemas).message == model.statuses[.schemas].map { .outcome($0) })
        }
        model.hotkeys = ["F4"]
        #expect(SaveBar(model: model, page: .shortcuts).message == .unsaved)
        // The other page has nothing new.
        #expect(SaveBar(model: model, page: .schemas).message == model.statuses[.schemas].map { .outcome($0) })
    }
}
