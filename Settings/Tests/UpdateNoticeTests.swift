import Foundation
import Testing

/// What the banner says and for how long: every message has an end. Ticks
/// with a later `now` stand in for the time that passes.
@MainActor @Suite("update banner", .serialized)
struct UpdateNoticeTests {
    private static let switched = "已切换到新版设置。"

    private let start = Date.now
    private func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// An old window that hands over, and the new one that shows its edits:
    /// both are frozen until the next tick of each.
    @MainActor private struct Handoff {
        let old: Fixture.Models, new: Fixture.Models
        let oldRuntime = FakeRuntime(pid: 100), newRuntime = FakeRuntime(pid: 200, build: "2")
        let source: SettingsUpdateCoordinator, receiver: SettingsUpdateCoordinator
        let token: UUID

        init(_ f: Fixture, edit: (Fixture.Models) -> Void = { _ in }) async throws {
            old = f.models()
            edit(old)
            oldRuntime.legacy = old.session.legacyPIDs
            newRuntime.legacy = old.session.legacyPIDs
            source = f.coordinator(old, oldRuntime)
            source.start(scheduled: false)
            source.tick(); source.tick()
            await Task.yield()
            token = try #require(oldRuntime.launched.first)
            new = f.models()
            oldRuntime.living.append(newRuntime.process)
            newRuntime.living.append(oldRuntime.process)
            receiver = f.coordinator(new, newRuntime)
            #expect(receiver.start(token: token, scheduled: false))
        }
    }

    /// A draft that a window left when it was closed.
    private func leaveDraft(_ f: Fixture, edit: (Fixture.Models) -> Void = { $0.defaults.pageSize = 9 }) {
        let models = f.models()
        edit(models)
        let window = f.coordinator(models, runtime(100))
        window.start(scheduled: false)
        #expect(window.prepareToQuit())
    }

    /// Without a new version to switch to.
    private func runtime(_ pid: Int32) -> FakeRuntime {
        let runtime = FakeRuntime(pid: pid)
        runtime.installed = nil
        return runtime
    }

    // MARK: - A switch that is done

    @Test func aSwitchWithoutEditsIsSaidForAMoment() async throws {
        let f = try Fixture()
        let h = try await Handoff(f)
        #expect(h.old.session.notice == .switching)
        #expect(h.new.session.notice == .switching)
        h.source.tick()
        for seconds in [0.0, 1, 2, 3] {
            h.receiver.tick(now: after(seconds))
            #expect(!h.new.session.isFrozen)
            #expect(h.new.session.notice?.text == Self.switched, "after \(seconds) s")
        }
        h.receiver.tick(now: after(10))
        #expect(h.new.session.notice == nil)
    }

    @Test(arguments: [true, false])
    func editsTakenOverAreSaidUntilNoneIsUnsaved(bySaving: Bool) async throws {
        let f = try Fixture()
        let h = try await Handoff(f) {
            $0.defaults.pageSize = 8
            $0.looks.set("appearance/status_message", "short")
            // Nobody can save or revert these, so the message must not wait for them.
            $0.session.recipe = "iDvel/rime-ice:others/recipes/full"
            $0.importer.restoreFailure("上次导入失败")
        }
        #expect(h.new.session.notice == .receiving)
        h.source.tick()
        h.receiver.tick(now: start)
        #expect(h.new.session.notice?.text == "已切换到新版设置，未保存的修改已保留。")
        h.receiver.tick(now: after(3600))
        #expect(h.new.session.notice == .keptEdits)
        if bySaving { h.new.defaults.save(.schemas) } else { h.new.defaults.revert(.schemas) }
        h.receiver.tick(now: after(3601))
        #expect(h.new.session.notice == .keptEdits)
        if bySaving { h.new.looks.save() } else { h.new.looks.revert() }
        h.receiver.tick(now: after(3602))
        #expect(h.new.session.notice == nil)
        #expect(h.new.session.recipe == "iDvel/rime-ice:others/recipes/full")
    }

    /// The new window goes on without the old one's last word.
    @Test(arguments: [true, false])
    func theSameIsSaidWhereTheOldWindowCrashed(withEdits: Bool) async throws {
        let f = try Fixture()
        let h = try await Handoff(f) { if withEdits { $0.defaults.pageSize = 8 } }
        h.newRuntime.living.removeAll { $0 == h.oldRuntime.process }
        h.receiver.tick(now: start)
        #expect(!h.new.session.isFrozen)
        #expect(h.new.session.notice?.text == (withEdits ? UpdateNotice.keptEdits.text : Self.switched))
        h.receiver.tick(now: after(10))
        #expect(h.new.session.notice == (withEdits ? .keptEdits : nil))
        h.new.defaults.revert(.schemas)
        h.receiver.tick(now: after(11))
        #expect(h.new.session.notice == nil)
    }

    @Test(arguments: [true, false])
    func editsTheOldWindowTookBackAreSaidForAMoment(withEdits: Bool) async throws {
        let f = try Fixture()
        let h = try await Handoff(f) { if withEdits { $0.defaults.pageSize = 8 } }
        let record = f.root.appending(path: "handoff/\(h.token.uuidString).json")
        try FileManager.default.moveItem(at: record, to: f.root.appending(path: "aside.json"))
        h.source.tick(now: after(40))
        h.old.defaults.revert(.schemas)
        #expect(h.source.prepareToQuit())
        h.newRuntime.living.removeAll { $0 == h.oldRuntime.process }
        h.receiver.tick(now: after(41))
        #expect(!h.new.session.isFrozen && !h.new.defaults.hasEdits(.schemas))
        #expect(!h.new.session.says(.newVersion))
        let message = withEdits ? "旧窗口已经收回未保存的修改，这里显示的是文件里现在的设置。" : Self.switched
        #expect(h.new.session.notice?.text == message)
        h.receiver.tick(now: after(44))
        #expect(h.new.session.notice?.text == message)
        h.receiver.tick(now: after(56))
        #expect(h.new.session.notice == nil)
    }

    // MARK: - A draft that could not be restored

    @Test func aFailedRestoreStaysUntilItIsTriedAgain() throws {
        let f = try Fixture()
        leaveDraft(f)
        try f.setStore(0o755)
        let new = f.models()
        let runtime = runtime(200)
        let window = f.coordinator(new, runtime)
        #expect(!window.start(scheduled: false))
        #expect(!new.session.isFrozen)
        #expect(new.session.notice == .notRestored)
        window.tick(); window.tick(now: after(3600))
        #expect(new.session.notice == .notRestored)
        window.retry()
        #expect(new.session.notice == .notRestored)

        // Nothing changes under the user's hands when the store works again.
        try f.setStore(0o700)
        window.tick()
        #expect(new.session.notice == .notRestored)
        #expect(new.defaults.pageSize != 9)

        // Nor does the draft take the place of newer edits, or disturb an import.
        #expect(new.defaults.addHotkey("F5") == nil)
        window.retry()
        #expect(new.session.notice == .restoreBlocked)
        #expect(new.defaults.hotkeys.last == "F5")
        new.defaults.revert(.shortcuts)
        new.importer.isConfirmingBackup = true
        window.tick()
        window.retry()
        #expect(new.session.notice == .restoreBlocked)
        #expect(new.defaults.pageSize != 9)
        new.importer.isConfirmingBackup = false

        let picked = f.root.appending(path: "picked", directoryHint: .isDirectory)
        new.session.recipe = "iDvel/rime-ice:others/recipes/full"
        new.importer.source = picked
        window.retry()
        #expect(new.defaults.pageSize == 9)
        #expect(new.session.recipe == "iDvel/rime-ice:others/recipes/full")
        #expect(new.importer.source == picked)
        #expect(new.session.notice == .restoredEdits)
        // Claimed, so that no second window restores it.
        #expect(try f.store.records().map(\.source) == [runtime.process])
        window.tick(now: after(3600))
        #expect(new.session.notice == .restoredEdits)
        new.session.recipe = ""
        new.defaults.save(.schemas)
        window.tick()
        #expect(new.session.notice == nil)
        #expect(try f.store.records().isEmpty)
    }

    @Test func aFailedRestoreIsOverWhenThereIsNoDraft() throws {
        let f = try Fixture()
        leaveDraft(f) { _ in }
        try f.setStore(0o755)
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        window.tick()
        #expect(new.session.notice == .notRestored)
        try f.setStore(0o700)
        window.tick()
        #expect(new.session.notice == nil)
        // The installer would take a window without a lease for an old one.
        #expect(try f.store.lease(for: .init(pid: 200, launchedAt: 1)) != nil)
    }

    /// The banner said that the draft is kept, and the window stayed open
    /// until the draft was more than a week old.
    @Test func aDraftThatCouldNotBeRestoredIsNotDropped() throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 9
        let day: TimeInterval = 24 * 60 * 60
        try f.store.create(SettingsHandoff(source: .init(pid: 100, launchedAt: 1), targetBuild: "1", createdAt: after(-7.5 * day),
                                           phase: .cancelled, draft: old.draft))
        try f.setStore(0o755)
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false, now: after(-day))
        try f.setStore(0o700)
        window.tick()
        #expect(new.session.notice == .notRestored)
        window.retry()
        #expect(new.session.notice == .restoredEdits)
        #expect(new.defaults.pageSize == 9)
    }

    /// What cannot be claimed is not shown either, since a second window could
    /// restore the same edits.
    @Test func aDraftThatCannotBeClaimedIsNotShown() throws {
        let f = try Fixture()
        leaveDraft(f)
        try f.setStore(0o500)
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        for _ in 0..<2 {
            #expect(new.session.notice == .notRestored)
            #expect(new.defaults.pageSize != 9)
            window.retry()
        }
        try f.setStore(0o700)
        window.retry()
        #expect(new.session.notice == .restoredEdits)
        #expect(new.defaults.pageSize == 9)
    }

    /// 重试 also reads the configuration again: a draft needs one to go with.
    @Test func aRestoreWithoutAConfigurationIsTriedAgain() throws {
        let f = try Fixture()
        leaveDraft(f)
        let loop = f.user.appending(path: "loop")
        try FileManager.default.createSymbolicLink(at: loop, withDestinationURL: f.user)
        let new = f.models()
        try #require(new.defaults.loaded == nil)
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        window.retry()
        #expect(new.session.notice == .notRestored)
        try FileManager.default.removeItem(at: loop)
        window.retry()
        #expect(new.session.notice == .restoredEdits)
        #expect(new.defaults.pageSize == 9)
    }

    /// Edits made meanwhile had a backup of their own. Reverted, they must not
    /// come back either.
    @Test func aRestoredDraftReplacesTheBackupOfRevertedEdits() throws {
        let f = try Fixture()
        leaveDraft(f)
        try f.setStore(0o755)
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        #expect(new.defaults.addHotkey("F5") == nil)
        #expect(!window.prepareToQuit())
        try f.setStore(0o700)
        window.tick()
        #expect(try f.store.records().count == 2)
        #expect(new.session.notice == .notRestored)
        new.defaults.revert(.shortcuts)
        window.retry()
        #expect(new.session.notice == .restoredEdits)
        #expect(try f.store.records().map { $0.draft.defaults?.schemas?.pageSize } == [9])
    }

    /// The banner asks to save here first, which changes the file the draft
    /// was made from.
    @Test func aDraftCanBeSavedAfterSavingHereFirst() throws {
        let f = try Fixture()
        leaveDraft(f) {
            $0.defaults.pageSize = 9
            $0.looks.set("appearance/status_message", "short")
        }
        try f.setStore(0o500)
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        #expect(new.session.notice == .notRestored)
        #expect(new.defaults.addHotkey("F5") == nil)
        new.looks.set("appearance/corner_radius", "9")
        try f.setStore(0o700)
        window.retry()
        #expect(new.session.notice == .restoreBlocked)
        new.defaults.save(.shortcuts)
        new.looks.save()
        window.retry()
        #expect(new.session.notice == .restoredEdits)
        new.defaults.save(.schemas)
        #expect(!new.defaults.hasEdits(.schemas))
        // 外观 only compares the whole file, and undoes nothing saved here.
        new.looks.save()
        #expect(new.looks.hasEdits && new.looks.status?.isError == true)
        let saved = f.models()
        #expect(saved.defaults.pageSize == 9 && saved.defaults.hotkeys.last == "F5")
        #expect(saved.looks.row("appearance/corner_radius").value == "9")
    }

    /// The file has the values of the draft by now, so there is nothing to
    /// save, and the next edit begins from them.
    @Test(arguments: [true, false]) func aDraftThatWasSavedElsewhereIsNoEdit(isRetried: Bool) throws {
        let f = try Fixture()
        leaveDraft(f)
        let saving = f.models()
        saving.defaults.pageSize = 9
        if isRetried { try f.setStore(0o500) } else { saving.defaults.save(.schemas) }
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        if isRetried {
            #expect(new.session.notice == .notRestored)
            new.defaults.pageSize = 9
            new.defaults.save(.schemas)
            try f.setStore(0o700)
            window.retry()
        }
        #expect(new.session.notice == nil && !new.defaults.hasEdits(.schemas))
        new.defaults.pageSize = 7
        new.defaults.save(.schemas)
        #expect(!new.defaults.hasEdits(.schemas) && f.models().defaults.pageSize == 7)
    }

    /// Two edits of a theme that sets both values are one entry, its copy.
    @Test func aRestoredDraftDoesNotUndoWhatWasSavedHereFirst() throws {
        let f = try Fixture()
        try Data(contentsOf: LooksFixture.repository.appending(path: "Tests/Fixtures/config/max-sample/scribe.custom.yaml"))
            .write(to: f.user.appending(path: "scribe.custom.yaml"))
        try Data(contentsOf: LooksFixture.repository.appending(path: "SharedSupport/squirrel.yaml"))
            .write(to: #require(f.directories.shared).appending(path: "squirrel.yaml"))
        leaveDraft(f) { $0.looks.set("appearance/font/size", "17") }
        try f.setStore(0o500)
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        #expect(new.session.notice == .notRestored)
        new.looks.set("appearance/corner_radius", "9")
        new.looks.save()
        try f.setStore(0o700)
        window.retry()
        #expect(new.session.notice == .restoredEdits)
        new.looks.save()
        #expect(new.looks.hasEdits && new.looks.status?.isError == true)
        #expect(f.models().looks.row("appearance/corner_radius").value == "9")
    }

    /// There is nothing to check, save or revert.
    @Test func aRecipeIsRestoredWithoutAMessage() throws {
        let f = try Fixture()
        let old = f.models()
        old.session.recipe = "iDvel/rime-ice:others/recipes/full"
        try f.store.create(SettingsHandoff(source: .init(pid: 100, launchedAt: 1), targetBuild: "2", draft: old.draft))
        let new = f.models()
        #expect(f.coordinator(new, runtime(200)).start(scheduled: false))
        #expect(new.session.recipe == "iDvel/rime-ice:others/recipes/full")
        #expect(new.session.notice == nil)
    }

    // MARK: - Unsaved edits without a backup

    @Test func aFailingBackupIsSaidWhileItFails() throws {
        let f = try Fixture()
        leaveDraft(f)
        let new = f.models()
        let runtime = runtime(200)
        let window = f.coordinator(new, runtime)
        window.start(scheduled: false)
        try f.setStore(0o500)
        new.defaults.pageSize = 7
        for seconds in [0.0, 1, 3600] {
            window.tick(now: after(seconds))
            #expect(new.session.notice == .noBackup)
        }
        #expect(!window.prepareToQuit())
        window.tick()
        #expect(new.session.notice == .noBackup)
        try f.setStore(0o700)
        window.tick()
        // What still holds is there again.
        #expect(new.session.notice == .restoredEdits)
        #expect(try f.store.records().map { $0.draft.defaults?.schemas?.pageSize } == [7])

        try f.setStore(0o500)
        new.defaults.pageSize = 8
        window.tick()
        #expect(new.session.notice == .noBackup)
        new.defaults.save(.schemas)
        window.tick()
        #expect(new.session.notice == nil)
        // As the message said: once they are saved, the window closes.
        #expect(window.prepareToQuit())
    }

    @Test(arguments: [true, false])
    func aRefusedQuitIsSaidWhileItWouldBeRefused(untilSaved: Bool) throws {
        let f = try Fixture()
        let models = f.models()
        let window = f.coordinator(models, runtime(200))
        window.start(scheduled: false)
        models.defaults.pageSize = 9
        try f.setStore(0o755)
        #expect(!window.prepareToQuit())
        for seconds in [0.0, 1, 3600] {
            window.tick(now: after(seconds))
            #expect(models.session.notice == .noBackup)
        }
        if untilSaved { models.defaults.save(.schemas) } else { try f.setStore(0o700) }
        window.tick()
        #expect(models.session.notice == nil)
        #expect(window.prepareToQuit())
        try f.setStore(0o700)
        #expect(try f.store.records().map { $0.draft.defaults?.schemas?.pageSize } == (untilSaved ? [] : [9]))
    }

    /// PRIVACY.md lets the user delete the folder, and the window may be open.
    @Test(arguments: [true, false])
    func aLostBackupIsWrittenAgain(isDeleted: Bool) throws {
        let f = try Fixture()
        leaveDraft(f)
        let new = f.models()
        let window = f.coordinator(new, runtime(200))
        window.start(scheduled: false)
        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: f.store.root.path).filter { UUID(uuidString: String($0.dropLast(5))) != nil }
        }
        func lose() throws {
            if isDeleted { return try FileManager.default.removeItem(at: f.store.root) }
            try Data("damaged".utf8).write(to: f.store.root.appending(path: #require(files().first)))
        }
        try lose()
        new.defaults.pageSize = 7
        window.tick()
        #expect(new.session.notice == .restoredEdits)
        #expect(try f.store.records().map { $0.draft.defaults?.schemas?.pageSize } == [7])
        #expect(try files().count == 1)
        try lose()
        new.defaults.revert(.schemas)
        window.tick()
        #expect(new.session.notice == nil)
        #expect(window.prepareToQuit())
        #expect(try isDeleted || files().isEmpty)
    }

    // MARK: - A new version

    @Test func aSwitchWaitsForTheBackup() throws {
        let f = try Fixture()
        leaveDraft(f)
        let new = f.models()
        let window = f.coordinator(new, FakeRuntime(pid: 200))
        window.start(scheduled: false)
        try f.setStore(0o500)
        new.defaults.pageSize = 7
        window.tick(); window.tick(); window.tick()
        #expect(new.session.notice == .noBackup)
        #expect(!new.session.isFrozen)
        try f.setStore(0o700)
        window.tick()
        #expect(new.session.notice == .switching)
    }

    @Test func waitingEndsWithTheNewVersion() throws {
        let f = try Fixture()
        leaveDraft(f)
        let new = f.models()
        let runtime = FakeRuntime(pid: 200)
        runtime.interactionBlocked = true
        let window = f.coordinator(new, runtime)
        window.start(scheduled: false)
        window.tick(); window.tick(); window.tick(now: after(3600))
        #expect(new.session.notice == .waiting)
        runtime.installed?.build = "1"
        window.tick()
        #expect(new.session.notice == .restoredEdits)
        #expect(runtime.launched.isEmpty)
    }

    @Test func aFailedSwitchIsSaidWhileThatVersionIsThere() async throws {
        let f = try Fixture()
        let models = f.models()
        let runtime = FakeRuntime(pid: 100)
        runtime.launchError = true
        let window = f.coordinator(models, runtime)
        window.start(scheduled: false)
        window.tick(); window.tick()
        for _ in 0..<4 { await Task.yield() }
        for seconds in [0.0, 1, 3600] {
            window.tick(now: after(seconds))
            #expect(models.session.notice == .notReceived)
        }

        // 重试 switches at once, or says what it waits for.
        runtime.launchError = false
        window.retry()
        #expect(models.session.notice == .switching)
        await Task.yield()
        #expect(runtime.launched.count == 2)
        window.tick(now: after(100))
        #expect(models.session.notice == .notReceived)
        runtime.interactionBlocked = true
        window.retry()
        #expect(models.session.notice == .waiting)
        runtime.interactionBlocked = false
        window.tick()
        window.tick(now: after(200))
        #expect(models.session.notice == .notReceived)

        // Gone. Installed once more, it gets another chance by itself.
        runtime.installed = nil
        window.tick()
        #expect(models.session.notice == nil)
        runtime.installed = .init(build: "2", identifier: "test.settings", protocolVersion: 1)
        window.tick(); window.tick()
        #expect(models.session.notice == .switching)
    }

    @Test func editsThatCannotBeStagedAreTriedAgain() throws {
        let f = try Fixture()
        let models = f.models()
        let window = f.coordinator(models, FakeRuntime(pid: 100))
        window.start(scheduled: false)
        models.defaults.pageSize = 9
        try f.setStore(0o755)
        window.tick(); window.tick(); window.tick()
        window.retry()
        #expect(models.session.notice == .notStaged)
        #expect(!models.session.isFrozen)
        try f.setStore(0o700)
        window.retry()
        #expect(models.session.notice == .switching)
        #expect(try f.store.records().map { $0.draft.defaults?.schemas?.pageSize } == [9])
    }

    @Test func anUnclearSwitchIsSaidWhileItIsUnclear() async throws {
        let f = try Fixture()
        let h = try await Handoff(f)
        // Not received yet, as if the new window took its time.
        var record = try f.store.read(h.token)
        record.phase = .waiting
        try f.store.create(record)
        try f.setStore(0o755)
        h.source.tick(now: after(2))
        #expect(h.old.session.notice == .unconfirmed)
        try f.setStore(0o700)
        h.source.tick(now: after(3))
        #expect(h.old.session.notice == .switching)
        #expect(h.old.session.isFrozen)

        // The installer reports in the middle of it, which does what 重试
        // does. The version still counts as one that failed.
        h.source.retry()
        try f.setStore(0o755)
        h.source.tick(now: after(60))
        try f.setStore(0o700)
        h.source.tick(); h.source.tick()
        await Task.yield()
        #expect(h.old.session.notice == .notConfirmed)
        #expect(h.oldRuntime.launched.count == 1)
    }

    /// The disk fills up after the handoff began: the record can be read, but
    /// neither window can write in it.
    @Test(arguments: [true, false])
    func aFullDiskDoesNotKeepTheWindowFrozen(withEdits: Bool) async throws {
        let f = try Fixture()
        let old = f.models()
        if withEdits { old.defaults.pageSize = 9 }
        let window = f.coordinator(old, FakeRuntime(pid: 100))
        window.start(scheduled: false)
        window.tick(); window.tick()
        await Task.yield()
        #expect(old.session.isFrozen)
        try f.setStore(0o500)
        window.tick(now: after(40))
        #expect(!old.session.isFrozen)
        #expect(old.defaults.hasEdits(.schemas) == withEdits)
        // With room again, only a backup of the edits is left.
        try f.setStore(0o700)
        window.tick(now: after(41))
        let drafts = try f.store.records().filter { !f.store.isAbandoned($0.token) }
        #expect(drafts.map { $0.draft.defaults?.schemas?.pageSize } == (withEdits ? [9] : []))
        // And without edits it closes on a full disk too.
        try f.setStore(withEdits ? 0o700 : 0o500)
        #expect(window.prepareToQuit())
    }

    /// The old window takes its edits back while it cannot say so. What it
    /// saves or undoes then does not come back with the handoff's record.
    @Test(arguments: ["saved", "undone", "undone at the last moment", "kept"])
    func editsTakenBackOnAFullDiskAreADraftOnlyIfTheyAreKept(_ then: String) async throws {
        let f = try Fixture()
        let h = try await Handoff(f) { $0.defaults.pageSize = 9 }
        try f.setStore(0o500)
        h.source.tick(now: after(1))
        #expect(h.old.session.isFrozen)
        h.source.tick(now: after(31))
        #expect(!h.old.session.isFrozen && h.old.session.notice == .notConfirmed)
        h.receiver.tick(now: after(36))
        #expect(h.newRuntime.quitCount == 1)
        h.oldRuntime.living.removeAll { $0 == h.newRuntime.process }
        h.oldRuntime.installed = nil
        try f.setStore(0o700)
        if then != "undone at the last moment" { h.source.tick(now: after(40)) }
        if then == "saved" { h.old.defaults.save(.schemas) }
        if then.hasPrefix("undone") { h.old.defaults.revert(.schemas) }
        #expect(h.source.prepareToQuit())
        let next = f.models()
        f.coordinator(next, runtime(300)).start(scheduled: false)
        #expect(next.session.notice == (then == "kept" ? .restoredEdits : nil))
        #expect(next.defaults.hasEdits(.schemas) == (then == "kept"))
    }

    /// Only the record cannot be written. Saying that it is no draft leaves
    /// the edits without a copy, should the Mac go down then.
    @Test func editsTakenBackHaveAnotherCopyFirst() async throws {
        let f = try Fixture()
        let h = try await Handoff(f) { $0.defaults.pageSize = 9 }
        let record = f.store.root.appending(path: "\(h.token.uuidString).json").path
        #expect(chflags(record, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(record, 0) }
        h.source.tick(now: after(31))
        #expect(!h.old.session.isFrozen && f.store.isAbandoned(h.token))
        chflags(record, 0)
        let next = f.models()
        #expect(f.coordinator(next, runtime(300)).start(scheduled: false))
        #expect(next.defaults.pageSize == 9 && next.session.notice == .restoredEdits)
    }

    /// The end of an earlier message takes nothing from a newer one.
    @Test func aSecondUpdateRightAfterTheFirst() async throws {
        let f = try Fixture()
        let h = try await Handoff(f)
        h.source.tick()
        h.receiver.tick(now: start)
        h.newRuntime.installed?.build = "3"
        h.newRuntime.launchError = true
        h.receiver.tick(now: after(1))
        #expect(h.new.session.notice?.text == Self.switched)
        h.receiver.tick(now: after(2))
        #expect(h.new.session.notice == .switching)
        h.receiver.tick(now: after(10))
        #expect(h.new.session.notice == .switching)
        for _ in 0..<4 { await Task.yield() }
        h.receiver.tick(now: after(11))
        #expect(h.new.session.notice == .notReceived)
        h.newRuntime.installed?.build = "2"
        h.receiver.tick(now: after(12))
        #expect(h.new.session.notice == nil)
    }

    // MARK: - An old window

    @Test func anOldWindowIsSaidWhileItIsOpen() throws {
        let f = try Fixture()
        leaveDraft(f)
        let new = f.models()
        new.session.legacyPIDs = [42, 43]
        let runtime = runtime(200)
        runtime.legacy = [42, 43]
        let window = f.coordinator(new, runtime)
        window.start(scheduled: false)
        window.tick()
        #expect(new.session.notice == .restoredEdits)
        #expect(new.session.legacyPIDs == [42, 43])
        new.defaults.revert(.schemas)
        runtime.legacy = [43]
        window.tick(now: after(3600))
        #expect(new.session.notice == .oldWindow)
        #expect(new.session.legacyPIDs == [43])
        runtime.legacy = []
        window.tick()
        #expect(new.session.notice == nil)
        #expect(new.session.legacyPIDs.isEmpty)
    }

    @Test func anOldWindowIsStillSaidAfterAnUpdate() async throws {
        let f = try Fixture()
        let h = try await Handoff(f) { $0.session.legacyPIDs = [42] }
        h.source.tick()
        h.receiver.tick(now: start)
        #expect(h.new.session.notice?.text == Self.switched)
        h.receiver.tick(now: after(10))
        #expect(h.new.session.notice == .oldWindow)
        h.newRuntime.legacy = []
        h.receiver.tick(now: after(11))
        #expect(h.new.session.notice == nil)
    }
}
