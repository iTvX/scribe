import Foundation
import ScribeConfig
import Testing

@MainActor @Suite("settings update handoff", .serialized)
struct SettingsHandoffTests {
    @Test(arguments: ["-", "12x", "12.3.4", "NaN", "", "999"])
    func incompleteNumbersStayAsDrafts(_ text: String) {
        #expect(LooksField.field("appearance/font/size")?.read(text) == .problem("「候选字号」要填 1 到 200 之间的数字"))
    }

    @Test func roundTripRetainsEveryDraftWithoutSaving() throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 9
        old.defaults.schemaItems[0].node = ["schema": "scribe_test", "case": .null]
        old.defaults.hotkeys = ["Control+Shift+j"]
        old.defaults.setSwitchKey("Shift_L", to: "commit_code")
        old.looks.selectDarkTheme("aqua")
        old.looks.set("appearance/candidate_format", "[candidate]")
        old.looks.setField("appearance/font/face", text: "Helvetica, ")
        old.looks.setField("appearance/font/size", text: "-")
        old.looks.reset("appearance/status_message")
        old.session.selection = .looks
        old.session.recipe = "iDvel/rime-ice:others/recipes/full"
        old.importer.source = f.root.appending(path: "另一个目录")
        old.importer.restoreFailure("保留这条导入结果")
        let draft = old.draft
        let decoded = try JSONDecoder().decode(SettingsDraft.self, from: JSONEncoder().encode(draft))
        #expect(decoded == draft)
        let new = f.models()
        try new.restore(decoded)
        #expect(new.draft == draft)
        #expect(new.looks.hasInvalidFields)
        #expect(new.looks.fieldDrafts["appearance/font/face"]?.text == "Helvetica, ")
        #expect(new.looks.preview == old.looks.preview)
        #expect(try Data(contentsOf: f.user.appending(path: "scribe.custom.yaml")) == f.originalLooks)
        #expect(!FileManager.default.fileExists(atPath: f.user.appending(path: "default.custom.yaml").path))
        new.looks.save()
        #expect(new.looks.status?.isError == true)
        #expect(new.looks.hasEdits)
    }

    @Test func diskChangesStillConflictAndCleanPagesStayFresh() throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 9
        old.looks.set("appearance/status_message", "short")
        let draft = old.draft
        let externalDefaults = "patch:\n  switcher/hotkeys: [Control+F8]\n"
        let externalLooks = String(decoding: f.originalLooks, as: UTF8.self) + "  appearance/alpha: 0.8\n"
        try externalDefaults.write(to: f.user.appending(path: "default.custom.yaml"), atomically: true, encoding: .utf8)
        try externalLooks.write(to: f.user.appending(path: "scribe.custom.yaml"), atomically: true, encoding: .utf8)
        let new = f.models()
        try new.restore(draft)
        #expect(new.defaults.hotkeys == ["Control+F8"])
        #expect(new.defaults.pageSize == 9)
        new.defaults.save(.schemas)
        new.looks.save()
        #expect(new.defaults.statuses[.schemas]?.isError == true)
        #expect(new.looks.status?.isError == true)
        #expect(new.defaults.pageSize == 9)
        #expect(try String(contentsOf: f.user.appending(path: "default.custom.yaml"), encoding: .utf8) == externalDefaults)
        #expect(try String(contentsOf: f.user.appending(path: "scribe.custom.yaml"), encoding: .utf8) == externalLooks)
    }

    /// 撤销修改 on one page after a conflict must not bring back the other
    /// page's stale values, nor let that page save over the other program.
    @Test func revertingOnePageNeverRevivesOrOverwritesTheOther() throws {
        let f = try Fixture()
        let file = f.user.appending(path: "default.custom.yaml")
        let external = "patch:\n  switcher/hotkeys: [F5]\n"

        let clean = f.models().defaults
        clean.pageSize = 9
        try external.write(to: file, atomically: true, encoding: .utf8)
        clean.save(.schemas)
        #expect(clean.statuses[.schemas]?.isError == true)
        clean.revert(.schemas)
        #expect(clean.hotkeys == ["F5"])
        #expect(!clean.hasEdits(.shortcuts))
        #expect(!clean.hasEdits(.schemas))

        try FileManager.default.removeItem(at: file)
        let edited = f.models().defaults
        edited.pageSize = 9
        #expect(edited.addHotkey("F6") == nil)
        try external.write(to: file, atomically: true, encoding: .utf8)
        edited.save(.schemas)
        edited.revert(.schemas)
        #expect(edited.hasEdits(.shortcuts))
        #expect(edited.hotkeys.last == "F6")
        edited.save(.shortcuts)
        #expect(edited.statuses[.shortcuts]?.isError == true)
        #expect(try String(contentsOf: file, encoding: .utf8) == external)
        edited.revert(.shortcuts)
        #expect(edited.hotkeys == ["F5"])
    }

    /// 撤销修改 and 重新读取 read the files again, which can fail: on a full
    /// disk, or for a link that leads back to its own folder. Edits that were
    /// not taken back stay, in the window and in its draft.
    @Test func editsStayWhenTheFilesCannotBeRead() throws {
        let f = try Fixture()
        let first = f.models()
        let left = f.coordinator(first, FakeRuntime(pid: 100))
        left.start(scheduled: false)
        first.defaults.pageSize = 9
        #expect(first.defaults.addHotkey("F6") == nil)
        first.looks.set("appearance/status_message", "short")
        #expect(left.prepareToQuit())

        let m = f.models()
        let coordinator = f.coordinator(m, FakeRuntime(pid: 200, build: "2"))
        #expect(coordinator.start(scheduled: false))
        let loop = f.user.appending(path: "loop")
        try FileManager.default.createSymbolicLink(at: loop, withDestinationURL: f.user)
        m.defaults.revert(.schemas)
        m.defaults.reload()
        m.looks.reload()
        coordinator.tick()
        #expect(m.defaults.readOnlyReason != nil && m.looks.readOnlyReason != nil)
        #expect(m.defaults.pageSize == 5 && !m.defaults.hasEdits(.schemas))
        #expect(m.defaults.hotkeys.last == "F6" && m.defaults.hasEdits(.shortcuts))
        #expect(m.looks.row("appearance/status_message").value == "short" && m.looks.hasEdits)
        let draft = try #require(try f.store.records().first?.draft)
        #expect(draft.defaults?.schemas == nil && draft.defaults?.shortcuts?.hotkeys.last == "F6" && draft.looks != nil)
        // Nothing is saved over files that were not read.
        m.defaults.save(.shortcuts)
        m.looks.save()
        let file = f.user.appending(path: "default.custom.yaml")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: f.user.appending(path: "scribe.custom.yaml")) == f.originalLooks)

        try FileManager.default.removeItem(at: loop)
        m.defaults.reload()
        m.looks.reload()
        #expect(m.defaults.readOnlyReason == nil && m.looks.readOnlyReason == nil)
        m.defaults.save(.shortcuts)
        m.looks.save()
        #expect(m.defaults.statuses[.shortcuts]?.isError == false && m.looks.status?.isError == false)
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.contains("F6") && !saved.contains("page_size"))
        coordinator.tick()
        #expect(try f.store.records().isEmpty)
    }

    /// A page's base outlives a quit and an update as part of the draft, so
    /// a restored page still refuses to save over keys changed on disk.
    @Test func editBasesSurviveAQuitAndAnUpdate() throws {
        let f = try Fixture()
        let file = f.user.appending(path: "default.custom.yaml")
        let external = "patch:\n  switcher/hotkeys: [F5]\n"
        func contents() throws -> String { try String(contentsOf: file, encoding: .utf8) }

        // The conflict found before quitting.
        let old = f.models()
        old.defaults.pageSize = 9
        #expect(old.defaults.addHotkey("F6") == nil)
        try external.write(to: file, atomically: true, encoding: .utf8)
        old.defaults.save(.schemas)
        old.defaults.revert(.schemas)
        let new = f.models()
        try new.restore(old.draft)
        new.defaults.save(.shortcuts)
        #expect(new.defaults.statuses[.shortcuts]?.isError == true)
        #expect(try contents() == external)

        // The file changed while no window was open.
        try FileManager.default.removeItem(at: file)
        let before = f.models()
        before.defaults.pageSize = 9
        #expect(before.defaults.addHotkey("F6") == nil)
        let draft = before.draft
        try external.write(to: file, atomically: true, encoding: .utf8)
        let after = f.models()
        try after.restore(draft)
        after.defaults.save(.schemas)
        #expect(after.defaults.statuses[.schemas]?.isError == true)
        after.defaults.revert(.schemas)
        #expect(after.defaults.hasEdits(.shortcuts))
        after.defaults.save(.shortcuts)
        #expect(after.defaults.statuses[.shortcuts]?.isError == true)
        #expect(try contents() == external)

        // A draft from before 0.2.8 has no bases: after the file changed, a
        // page saves only once its edits are given up.
        var legacy = draft
        legacy.defaults?.schemasBase = nil
        legacy.defaults?.shortcutsBase = nil
        legacy.defaults?.hasBases = nil
        let restored = f.models()
        try restored.restore(legacy)
        restored.defaults.revert(.schemas)
        restored.defaults.save(.shortcuts)
        #expect(restored.defaults.statuses[.shortcuts]?.isError == true)
        #expect(try contents() == external)
        restored.defaults.revert(.shortcuts)
        #expect(restored.defaults.hotkeys == ["F5"])
        #expect(restored.defaults.addHotkey("F6") == nil)
        restored.defaults.save(.shortcuts)
        #expect(restored.defaults.statuses[.shortcuts]?.isError == false)
        #expect(try contents().contains("F6"))
    }

    /// Staged words count as merged only once each of them was found
    /// merged: a manifest that went missing meanwhile makes them lost.
    @Test func stagedWordsAreMergedOnlyWhenEachWasSeenMerged() {
        let expected: Set = ["a", "b"]
        var confirmed: Set<String> = []
        #expect(ImportModel.syncState(after: .init(pending: ["a", "b"]), expected: expected, confirmed: &confirmed) == nil)
        #expect(ImportModel.syncState(after: .init(merged: ["a"], pending: ["b"]), expected: expected, confirmed: &confirmed) == nil)
        #expect(ImportModel.syncState(after: .init(merged: ["b"]), expected: expected, confirmed: &confirmed) == .merged)

        var none: Set<String> = []
        #expect(ImportModel.syncState(after: .init(), expected: expected, confirmed: &none) == .lost)
        var some: Set<String> = []
        #expect(ImportModel.syncState(after: .init(merged: ["a"], lost: ["b"]), expected: expected, confirmed: &some) == .lost)
        var unreadable: Set<String> = []
        #expect(ImportModel.syncState(after: .init(unreadable: true), expected: expected, confirmed: &unreadable) == .lost)
    }

    /// Importing replaces the configuration the pages' edits apply to, so
    /// with unsaved edits it asks first, even into an empty directory.
    @Test func importWithUnsavedEditsAsksFirst() throws {
        let f = try Fixture()
        let m = f.models()
        let importer = m.importer
        importer.destination = f.root.appending(path: "empty-destination")
        importer.hasUnsavedEdits = { m.defaults.hasEdits(.schemas) || m.looks.hasEdits }
        m.defaults.pageSize = 9
        importer.requestImport()
        #expect(importer.isConfirmingBackup)
        #expect(importer.confirmationDropsEdits)
        #expect(!importer.isWorking)
    }

    @Test func readyReceiverMustAcknowledgeBeforeOldQuits() async throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 8
        old.session.selection = .shortcuts
        let oldRuntime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, oldRuntime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(oldRuntime.launched.first)
        #expect(old.session.isFrozen)
        #expect(oldRuntime.quitCount == 0)
        #expect(source.prepareToQuit() == false)
        let new = f.models()
        let newRuntime = FakeRuntime(pid: 200, build: "2")
        oldRuntime.living.append(newRuntime.process)
        newRuntime.living.append(oldRuntime.process)
        let receiver = f.coordinator(new, newRuntime)
        #expect(receiver.start(token: token, scheduled: false))
        #expect(new.session.isFrozen)
        #expect(new.defaults.pageSize == 8)
        source.tick()
        #expect(oldRuntime.quitCount == 1)
        #expect(try f.store.read(token).phase == .committed)
        receiver.tick()
        #expect(!new.session.isFrozen)
        #expect(new.session.selection == .shortcuts)
        receiver.tick(); receiver.tick()
        #expect(newRuntime.launched.isEmpty)
        #expect(oldRuntime.launched.count == 1)
    }

    @Test func timeoutCancelsLateReceiverAndKeepsSourceEditable() async throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 7
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        source.tick(now: .now.addingTimeInterval(31))
        #expect(try f.store.read(token).phase == .cancelled)
        #expect(!old.session.isFrozen)
        #expect(old.defaults.pageSize == 7)
        #expect(runtime.quitCount == 0)
        let late = f.models()
        let lateRuntime = FakeRuntime(pid: 200, build: "2")
        let receiver = f.coordinator(late, lateRuntime)
        receiver.start(token: token, scheduled: false)
        #expect(lateRuntime.quitCount == 1)
        old.defaults.pageSize = 10
        #expect(source.prepareToQuit())
        #expect(try f.store.read(token).draft.defaults?.schemas?.pageSize == 10)
    }

    @Test func launchFailureKeepsDraftAndRetryCanSucceed() async throws {
        let f = try Fixture()
        let old = f.models()
        old.looks.setField("appearance/candidate_format", text: "[candidate] ")
        let runtime = FakeRuntime(pid: 100)
        runtime.launchError = true
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        for _ in 0..<4 { await Task.yield() }
        #expect(!old.session.isFrozen)
        #expect(old.session.notice?.offersRetry == true)
        #expect(old.looks.fieldDrafts["appearance/candidate_format"]?.text == "[candidate] ")
        source.tick(); source.tick()
        #expect(runtime.launched.count == 1)
        runtime.launchError = false
        source.retry(); source.tick()
        await Task.yield()
        #expect(runtime.launched.count == 2)
        #expect(runtime.quitCount == 0)
    }

    @Test func acknowledgementWinsOverTimeout() async throws {
        let f = try Fixture()
        let old = f.models()
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        let process = SettingsProcess(pid: 200, launchedAt: 1)
        runtime.living.append(process)
        try f.store.transition(token, from: .waiting, to: .ready, receiver: process)
        source.tick(now: .now.addingTimeInterval(60))
        #expect(runtime.quitCount == 1)
        #expect(try f.store.read(token).phase == .committed)
    }

    /// A handoff record that disappears must not freeze either window for
    /// good: past the deadline the old window takes its edits back, and the
    /// new one gives up while the old one lives.
    @Test func unreadableRecordUnfreezesAfterTheDeadline() async throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 7
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)

        let new = f.models()
        let newRuntime = FakeRuntime(pid: 200, build: "2")
        newRuntime.living.append(runtime.process)
        let receiver = f.coordinator(new, newRuntime)
        receiver.start(token: token, scheduled: false)
        #expect(new.session.isFrozen)

        try f.store.remove(token)
        source.tick(now: .now.addingTimeInterval(5))
        #expect(old.session.isFrozen)
        source.tick(now: .now.addingTimeInterval(200))
        #expect(!old.session.isFrozen)
        #expect(old.defaults.pageSize == 7)
        #expect(runtime.quitCount == 0)

        receiver.tick(now: .now.addingTimeInterval(200))
        #expect(newRuntime.quitCount == 1)
        #expect(source.prepareToQuit())
    }

    /// The old window gave the handoff up, took its edits back, changed them
    /// and quit: the new window must not bring back the copy it was handed,
    /// even once the record reads again, but the draft the old one left.
    @Test func aReceiverNeverRevivesEditsTheSenderTookBack() async throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 7
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        let new = f.models()
        let newRuntime = FakeRuntime(pid: 200, build: "2")
        newRuntime.living.append(runtime.process)
        let receiver = f.coordinator(new, newRuntime)
        receiver.start(token: token, scheduled: false)

        let record = f.root.appending(path: "handoff/\(token.uuidString).json")
        let aside = f.root.appending(path: "aside.json")
        try FileManager.default.moveItem(at: record, to: aside)
        source.tick(now: .now.addingTimeInterval(31))
        #expect(!old.session.isFrozen)
        old.defaults.pageSize = 9
        #expect(source.prepareToQuit())
        newRuntime.living.removeAll { $0 == runtime.process }
        try FileManager.default.moveItem(at: aside, to: record)

        receiver.tick(now: .now.addingTimeInterval(41))
        #expect(newRuntime.quitCount == 0)
        #expect(!new.session.isFrozen)
        #expect(new.defaults.pageSize == 9)
        #expect(throws: (any Error).self) { try f.store.read(token) }
    }

    /// A handoff the sender gave up is not a draft: a later launch neither
    /// restores the edits it carried nor keeps it.
    @Test func anAbandonedHandoffIsNeverRestoredLater() async throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 7
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        let newRuntime = FakeRuntime(pid: 200, build: "2")
        newRuntime.living.append(runtime.process)
        let receiver = f.coordinator(f.models(), newRuntime)
        receiver.start(token: token, scheduled: false)

        let record = f.root.appending(path: "handoff/\(token.uuidString).json")
        let aside = f.root.appending(path: "aside.json")
        try FileManager.default.moveItem(at: record, to: aside)
        source.tick(now: .now.addingTimeInterval(31))
        try FileManager.default.moveItem(at: aside, to: record)
        receiver.tick()
        #expect(newRuntime.quitCount == 1)
        old.defaults.revert(.schemas)
        #expect(source.prepareToQuit())

        let later = f.models()
        let next = f.coordinator(later, FakeRuntime(pid: 300, build: "2"))
        #expect(!next.start(scheduled: false))
        #expect(!later.defaults.hasEdits(.schemas))
        #expect(later.defaults.pageSize != 7)
        #expect(throws: (any Error).self) { try f.store.read(token) }
    }

    /// The old window could not mark the handoff given up, then left newer
    /// edits and went: the new window takes those, not the copy it holds.
    @Test func aReceiverPrefersNewerEditsWithoutTheMark() async throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 7
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        let new = f.models()
        let newRuntime = FakeRuntime(pid: 200, build: "2")
        newRuntime.living.append(runtime.process)
        let receiver = f.coordinator(new, newRuntime)
        receiver.start(token: token, scheduled: false)

        let record = f.root.appending(path: "handoff/\(token.uuidString).json")
        let aside = f.root.appending(path: "aside.json")
        try FileManager.default.moveItem(at: record, to: aside)
        source.tick(now: .now.addingTimeInterval(31))
        try FileManager.default.removeItem(at: f.root.appending(path: "handoff/abandoned-\(token.uuidString).json"))
        old.defaults.pageSize = 9
        #expect(source.prepareToQuit())
        newRuntime.living.removeAll { $0 == runtime.process }
        try FileManager.default.moveItem(at: aside, to: record)

        receiver.tick()
        #expect(newRuntime.quitCount == 0)
        #expect(!new.session.isFrozen)
        #expect(new.defaults.pageSize == 9)
    }

    /// A sender that never decides, such as an older build that cannot read
    /// the record, does not keep the new window frozen past the deadline.
    @Test func aReceiverPastTheDeadlineQuitsWhileTheSenderLives() async throws {
        let f = try Fixture()
        let old = f.models()
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        let newRuntime = FakeRuntime(pid: 200, build: "2")
        newRuntime.living.append(runtime.process)
        let receiver = f.coordinator(f.models(), newRuntime)
        receiver.start(token: token, scheduled: false)
        receiver.tick(now: .now.addingTimeInterval(20))
        #expect(newRuntime.quitCount == 0)
        receiver.tick(now: .now.addingTimeInterval(40))
        #expect(newRuntime.quitCount == 1)
    }

    /// If the old window is gone, the new one keeps the edits it restored.
    @Test func unreadableRecordWithTheSourceGoneKeepsTheEdits() async throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 7
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)

        let new = f.models()
        let newRuntime = FakeRuntime(pid: 200, build: "2")
        let receiver = f.coordinator(new, newRuntime)
        receiver.start(token: token, scheduled: false)
        try f.store.remove(token)
        receiver.tick(now: .now.addingTimeInterval(200))
        #expect(newRuntime.quitCount == 0)
        #expect(!new.session.isFrozen)
        #expect(new.defaults.pageSize == 7)
    }

    /// A handoff has the edits that its window restored at the start. If both
    /// windows are killed on the way, they come back once, not twice.
    @Test func aHandoffReplacesTheDraftOfItsWindow() async throws {
        let f = try Fixture()
        let first = f.models()
        let left = f.coordinator(first, FakeRuntime(pid: 100))
        left.start(scheduled: false)
        first.defaults.pageSize = 9
        #expect(left.prepareToQuit())

        let old = f.models()
        let runtime = FakeRuntime(pid: 200)
        let source = f.coordinator(old, runtime)
        #expect(source.start(scheduled: false))
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        #expect(try f.store.records().map(\.token) == [token])

        let next = f.models()
        let last = f.coordinator(next, FakeRuntime(pid: 300, build: "2"))
        #expect(last.start(scheduled: false))
        #expect(next.defaults.pageSize == 9)
        next.defaults.revert(.schemas)
        last.tick()
        #expect(try f.store.records().isEmpty)
    }

    @Test func deadReceiverDoesNotTakeSourceDown() async throws {
        let f = try Fixture()
        let old = f.models()
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        source.tick(); source.tick()
        await Task.yield()
        let token = try #require(runtime.launched.first)
        try f.store.transition(token, from: .waiting, to: .ready, receiver: .init(pid: 200, launchedAt: 1))
        source.tick()
        #expect(runtime.quitCount == 0)
        #expect(!old.session.isFrozen)
        #expect(try f.store.read(token).phase == .cancelled)
    }

    @Test func receiverCanFinishAfterSourceCrashesFollowingAcknowledgement() throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 8
        let record = SettingsHandoff(source: .init(pid: 100, launchedAt: 1), targetBuild: "2", draft: old.draft)
        try f.store.create(record)
        let new = f.models()
        let runtime = FakeRuntime(pid: 200, build: "2")
        let receiver = f.coordinator(new, runtime)
        receiver.start(token: record.token, scheduled: false)
        #expect(new.session.isFrozen)
        receiver.tick()
        #expect(!new.session.isFrozen)
        #expect(new.defaults.pageSize == 8)
        #expect(try f.store.read(record.token).phase == .committed)
    }

    @Test func recoverySurvivesReceiverCrashAndRetiresAfterSave() throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 9
        var record = SettingsHandoff(source: .init(pid: 100, launchedAt: 1), targetBuild: "2", draft: old.draft)
        record.phase = .committed
        record.receiver = .init(pid: 200, launchedAt: 1)
        try f.store.create(record)
        let new = f.models()
        let runtime = FakeRuntime(pid: 300, build: "2")
        let receiver = f.coordinator(new, runtime)
        #expect(receiver.start(scheduled: false))
        #expect(new.defaults.pageSize == 9)
        new.defaults.save(.schemas)
        #expect(new.defaults.statuses[.schemas]?.isError == false)
        receiver.tick()
        #expect(try f.store.records().isEmpty)
    }

    @Test func quittingWithUnsavedEditsRestoresThemOnNextLaunch() throws {
        let f = try Fixture()
        let old = f.models()
        let oldRuntime = FakeRuntime(pid: 100)
        let first = f.coordinator(old, oldRuntime)
        first.start(scheduled: false)
        old.defaults.pageSize = 9
        old.looks.set("appearance/status_message", "short")
        old.session.selection = .looks
        old.importer.restoreFailure("上次导入失败")
        old.session.legacyPIDs = [42]
        #expect(first.prepareToQuit())
        #expect(try f.store.records().count == 1)
        old.defaults.pageSize = 8 // A quit that did not happen, then another.
        #expect(first.prepareToQuit())
        old.defaults.pageSize = 9
        #expect(first.prepareToQuit())
        #expect(try f.store.records().count == 1)
        #expect(try Data(contentsOf: f.user.appending(path: "scribe.custom.yaml")) == f.originalLooks)

        let new = f.models()
        let runtime = FakeRuntime(pid: 200)
        let second = f.coordinator(new, runtime)
        #expect(second.start(scheduled: false))
        #expect(new.defaults.pageSize == 9)
        #expect(new.looks.hasEdits)
        #expect(new.session.selection == .looks)
        #expect(new.session.notice == .restoredEdits)
        #expect(new.importer.failureMessage == nil)
        #expect(new.session.legacyPIDs.isEmpty)
        #expect(!new.session.isFrozen)

        // Quitting again keeps the same draft instead of piling up copies.
        new.defaults.pageSize = 7
        #expect(second.prepareToQuit())
        let records = try f.store.records()
        #expect(records.count == 1)
        #expect(records.first?.draft.defaults?.schemas?.pageSize == 7)

        let third = f.models()
        let reopened = f.coordinator(third, FakeRuntime(pid: 300))
        #expect(reopened.start(scheduled: false))
        #expect(third.defaults.pageSize == 7)
        third.defaults.revert(.schemas)
        third.looks.revert()
        reopened.tick()
        #expect(try f.store.records().isEmpty)
        #expect(third.session.notice == nil)
    }

    @Test func quittingWithoutPageEditsKeepsNothing() throws {
        let f = try Fixture()
        let models = f.models()
        let coordinator = f.coordinator(models, FakeRuntime(pid: 100))
        coordinator.start(scheduled: false)
        models.session.recipe = "iDvel/rime-ice:others/recipes/full"
        models.importer.restoreFailure("上次导入失败")
        #expect(coordinator.prepareToQuit())
        #expect(try f.store.records().isEmpty)
        let next = f.models()
        #expect(!f.coordinator(next, FakeRuntime(pid: 200)).start(scheduled: false))
        #expect(next.session.notice == nil)
    }

    @Test func draftsUntouchedForAWeekAreDropped() throws {
        let f = try Fixture()
        let old = f.models()
        old.defaults.pageSize = 9
        let now = Date.now
        let stale = SettingsHandoff(source: .init(pid: 100, launchedAt: 1), targetBuild: "1",
                                    createdAt: now.addingTimeInterval(-8 * 24 * 60 * 60), phase: .cancelled, draft: old.draft)
        try f.store.create(stale)
        let new = f.models()
        #expect(!f.coordinator(new, FakeRuntime(pid: 200)).start(scheduled: false, now: now))
        #expect(new.defaults.pageSize != 9)
        #expect(try f.store.records().isEmpty)

        let recent = SettingsHandoff(source: .init(pid: 100, launchedAt: 1), targetBuild: "1",
                                     createdAt: now.addingTimeInterval(-6 * 24 * 60 * 60), phase: .cancelled, draft: old.draft)
        try f.store.create(recent)
        let later = f.models()
        #expect(f.coordinator(later, FakeRuntime(pid: 300)).start(scheduled: false, now: now))
        #expect(later.defaults.pageSize == 9)
    }

    @Test func defersDuringCompositionRecordingAndImportConfirmation() async throws {
        let f = try Fixture()
        let old = f.models()
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        runtime.interactionBlocked = true
        source.tick(); source.tick()
        runtime.interactionBlocked = false
        old.session.isRecordingShortcut = true
        source.tick()
        old.session.isRecordingShortcut = false
        old.importer.isConfirmingBackup = true
        source.tick()
        old.importer.isConfirmingBackup = false
        runtime.canFlush = false
        source.tick()
        #expect(runtime.launched.isEmpty)
        #expect(!old.session.isFrozen)
        runtime.canFlush = true
        source.tick()
        await Task.yield()
        #expect(runtime.launched.count == 1)
    }

    @Test func importAndItsReportFinishBeforeSwitching() async throws {
        let f = try Fixture()
        let old = f.models()
        old.importer.source = try #require(f.directories.shared)
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        old.importer.startImport()
        #expect(old.importer.isWorking)
        #expect(old.importer.isReplacingConfiguration)
        source.tick(); source.tick()
        #expect(runtime.launched.isEmpty)
        for _ in 0..<500 {
            if !old.importer.isWorking { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!old.importer.isWorking)
        #expect(!old.importer.isReplacingConfiguration)
        #expect(old.importer.handoffBlocked) // The finished report is still visible.
        source.tick()
        #expect(runtime.launched.isEmpty)
        old.importer.reset()
        source.tick()
        await Task.yield()
        #expect(runtime.launched.count == 1)
    }

    @Test func incompatibleBuildWrongDirectoryAndBrokenStoreNeverQuitSource() async throws {
        let f = try Fixture()
        let old = f.models()
        let runtime = FakeRuntime(pid: 100)
        let source = f.coordinator(old, runtime)
        source.start(scheduled: false)
        runtime.installed?.protocolVersion = 2
        source.tick(); source.tick()
        #expect(runtime.launched.isEmpty)
        runtime.installed?.protocolVersion = 1
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.store.root.path)
        source.tick(); source.tick()
        await Task.yield()
        #expect(runtime.launched.isEmpty)
        #expect(runtime.quitCount == 0)
        #expect(!old.session.isFrozen)
        var wrong = old.draft
        wrong.userDirectory = f.root
        #expect(throws: SettingsHandoffError.self) { try old.restore(wrong) }
    }

    @Test func receiptTransitionsPermissionsAndCorruption() throws {
        let f = try Fixture()
        let record = SettingsHandoff(source: .init(pid: 100, launchedAt: 1), targetBuild: "2", draft: f.models().draft)
        try f.store.create(record)
        let path = f.store.root.appending(path: record.token.uuidString + ".json")
        #expect(try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.attributesOfItem(atPath: f.store.root.path)[.posixPermissions] as? Int == 0o700)
        #expect(try f.store.transition(record.token, from: .waiting, to: .cancelled))
        #expect(try !f.store.transition(record.token, from: .waiting, to: .ready))
        #expect(try !f.store.claim(record, by: .init(pid: 200, launchedAt: 1)))
        try Data("broken".utf8).write(to: path)
        #expect(throws: (any Error).self) { try f.store.read(record.token) }
        var unsupported = record
        unsupported.format = 2
        try f.store.create(unsupported)
        #expect(throws: SettingsHandoffError.self) { try f.store.read(record.token) }
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: f.user.appending(path: "scribe.custom.yaml"))
        #expect(throws: (any Error).self) { try f.store.read(record.token) }
    }

    @Test func legacyBridgePreservesOldProcessesAndDoesNotOpenWhenClosed() {
        let old = SettingsInstallationBridge.Running(process: .init(pid: 10, launchedAt: 1), build: nil)
        let current = SettingsInstallationBridge.Running(process: .init(pid: 20, launchedAt: 1), build: "2")
        let cooperative = SettingsInstallationBridge.Running(process: .init(pid: 30, launchedAt: 1), build: "1")
        #expect(SettingsInstallationBridge.legacyToOpen([], currentBuild: "2").isEmpty)
        #expect(SettingsInstallationBridge.legacyToOpen([old], currentBuild: "2") == [10])
        #expect(SettingsInstallationBridge.legacyToOpen([old, current], currentBuild: "2").isEmpty)
        #expect(SettingsInstallationBridge.legacyToOpen([cooperative], currentBuild: "2").isEmpty)
        #expect(SettingsInstallationBridge.legacyToOpen([old, cooperative], currentBuild: "2").isEmpty)
    }

    @Test func repeatedInstallerJobsCoalesce() throws {
        let f = try Fixture()
        let now = Date.now
        #expect(try f.store.claimLegacyLaunch(build: "2", now: now))
        #expect(try !f.store.claimLegacyLaunch(build: "2", now: now.addingTimeInterval(1)))
        #expect(try f.store.claimLegacyLaunch(build: "2", now: now.addingTimeInterval(31)))
        #expect(try f.store.claimLegacyLaunch(build: "3", now: now.addingTimeInterval(32)))
    }

    @Test func leasesRejectReusedPIDsAndManifestReadsNewBytes() throws {
        let f = try Fixture()
        let process = SettingsProcess(pid: 100, launchedAt: 1)
        try f.store.register(.init(process: process, build: "1"))
        #expect(try f.store.lease(for: process)?.build == "1")
        #expect(try f.store.lease(for: .init(pid: 100, launchedAt: 2)) == nil)
        f.store.unregister(process)
        #expect(try f.store.lease(for: process) == nil)
        let app = f.root.appending(path: "test.app")
        let macOS = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appending(path: "Settings")
        try Data("test".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        var info: [String: Any] = ["CFBundleVersion": "1", "CFBundleIdentifier": "test", "CFBundleExecutable": "Settings", "ScribeSettingsHandoffVersion": 1]
        let plist = app.appending(path: "Contents/Info.plist")
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)
        #expect(SettingsManifest.read(at: app)?.build == "1")
        info["CFBundleVersion"] = "2"
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)
        #expect(SettingsManifest.read(at: app)?.build == "2")
    }
}

@MainActor final class FakeRuntime: SettingsUpdateRuntime {
    var process: SettingsProcess
    var loadedBuild: String
    let identifier = "test.settings"
    var installed: SettingsManifest? = .init(build: "2", identifier: "test.settings", protocolVersion: 1)
    var interactionBlocked = false
    var canFlush = true
    var living: [SettingsProcess]
    /// The windows of a version without handoff that are open.
    var legacy: [Int32] = []
    var launched: [UUID] = []
    var launchError = false
    var quitCount = 0
    init(pid: Int32, build: String = "1") {
        process = .init(pid: pid, launchedAt: 1)
        loadedBuild = build
        living = [process]
    }
    func isAlive(_ process: SettingsProcess) -> Bool { living.contains(process) }
    func flushEditing() -> Bool { canFlush }
    func launch(token: UUID) async throws {
        launched.append(token)
        if launchError { throw SettingsHandoffError.launchFailed }
    }
    func quit() { quitCount += 1 }
    func isLegacyOpen(_ pid: Int32) -> Bool { legacy.contains(pid) }
    func showLegacy(_ pids: [Int32]) {}
}

@MainActor final class Fixture {
    let root = FileManager.default.temporaryDirectory.appending(path: "scribe-handoff-\(UUID().uuidString).noindex")
    let user: URL
    let store: SettingsHandoffStore
    let directories: SettingsDirectories
    let preferences: UserDefaults
    let originalLooks: Data

    init() throws {
        let repo = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let shared = root.appending(path: "shared")
        user = root.appending(path: "user")
        store = SettingsHandoffStore(root: root.appending(path: "handoff"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repo.appending(path: "Tests/Fixtures/rime"), to: shared)
        try Data(contentsOf: repo.appending(path: "SharedSupport/scribe.yaml")).write(to: shared.appending(path: "scribe.yaml"))
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        originalLooks = Data("patch:\n  appearance/theme: native\n  appearance/status_message: long\n".utf8)
        try originalLooks.write(to: user.appending(path: "scribe.custom.yaml"))
        preferences = try testPreferences(in: root)
        preferences.set(user.path, forKey: "ScribeUserDirectory")
        preferences.set(shared.path, forKey: "ScribeSharedDirectory")
        directories = SettingsDirectories(defaults: preferences)
    }
    deinit {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.root.path)
        try? FileManager.default.removeItem(at: root)
    }

    /// 0o755 makes the store unusable, 0o500 one that can only be read.
    func setStore(_ permissions: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: store.root.path)
    }

    @MainActor struct Models {
        let defaults: DefaultsModel
        let looks: LooksModel
        let importer: ImportModel
        let session: SettingsSession
        var draft: SettingsDraft { .init(defaults: defaults, looks: looks, importer: importer, session: session) }
        func restore(_ draft: SettingsDraft) throws { try draft.restore(defaults: defaults, looks: looks, importer: importer, session: session) }
    }
    func models() -> Models {
        let defaults = DefaultsModel(directories: directories)
        let looks = LooksModel(directories: directories)
        defaults.load()
        looks.load(activeSchema: nil, schemaName: nil)
        return Models(defaults: defaults, looks: looks, importer: ImportModel(directories: directories, defaults: preferences), session: SettingsSession())
    }
    func coordinator(_ models: Models, _ runtime: FakeRuntime) -> SettingsUpdateCoordinator {
        .init(runtime: runtime, store: store, session: models.session, defaults: models.defaults, looks: models.looks, importer: models.importer)
    }
}
