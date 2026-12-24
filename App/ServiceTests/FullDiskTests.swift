import Foundation
import RimeKit
import ScribeUI
import Testing

// The disk is only said to be full; what librime does to the words on one
// that is was tried by hand (docs/recovery.md).
extension RecoveryTests {
    /// Too little for librime to open the user dictionaries.
    static let nothing: Int64 = 1_000_000
    /// Enough to type, too little to compile a dictionary.
    static let little: Int64 = 50_000_000

    @Test func aFullDiskKeepsLibrimeFromStartingUntilThereIsRoom() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        a.adapter.deactivate(client: a.text)
        fixture.engine.stop()
        fixture.free = Self.nothing

        fixture.service.startEngine(deploying: true)
        await fixture.settle()
        #expect(!fixture.engine.isRunning)
        #expect(fixture.told == [.diskFull(.stopped)])
        #expect(fixture.panel.messages.isEmpty)

        // The next client sees it once; keys go to the client and cost no check.
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.panel.messages.count == 1)
        let checks = fixture.diskChecks
        fixture.type("nihao", into: a)
        await fixture.settle()
        #expect(fixture.diskChecks == checks)
        #expect(a.text.commits.isEmpty)
        #expect(a.text.marked.text.isEmpty)
        a.adapter.deactivate(client: a.text)
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.panel.messages.count == 1)
        #expect(fixture.told == [.diskFull(.stopped)])

        fixture.free = .max
        a.adapter.deactivate(client: a.text)
        fixture.activate(a)
        #expect(fixture.engine.isRunning)
        await fixture.settle()
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "　")
        #expect(!fixture.told.dropFirst().contains(.diskFull(.stopped)))
    }

    /// The settings of the last deploy still apply.
    @Test func withRoomToRunOnlyTheDeployWaits() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        fixture.engine.stop()
        fixture.free = Self.little
        fixture.service.startEngine(deploying: true)
        #expect(fixture.engine.isRunning)
        #expect(!fixture.engine.isInMaintenance)
        #expect(fixture.told == [.diskFull(.deploy)])
        #expect(fixture.status.isEnabled)

        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "　")
        a.adapter.deactivate(client: a.text)
        #expect(fixture.told == [.diskFull(.deploy)])

        fixture.free = .max
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.deploy), .start, .success])
    }

    @Test func aRedeployOnAFullDiskKeepsTheSessions() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        fixture.free = Self.nothing

        fixture.service.request(.reload)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.deploy)])
        #expect(fixture.engine.sessionExists(a.id))
        fixture.type("i", into: a)
        #expect(fixture.engine.input(in: a.id) == "ni")
        #expect(a.text.commits.isEmpty)

        // It happens by itself later, once.
        fixture.free = .max
        a.adapter.deactivate(client: a.text)
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.deploy), .start, .success])
        fixture.told = []
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.told.isEmpty)
    }

    /// librime writes the snapshots of a sync over the old ones, and opens
    /// the user dictionaries again afterwards.
    @Test func aSyncOnAFullDiskWaits() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.free = Self.little
        fixture.service.request(.sync)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.sync)])
        #expect(fixture.engine.sessionExists(a.id))

        fixture.free = .max
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.sync), .start, .success])
    }

    @Test func aFrontendReloadOnAFullDiskWaits() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        try fixture.write("patch:\n  chord_duration: 0.25\n", to: "scribe.custom.yaml")
        fixture.free = Self.nothing
        fixture.service.request(.reloadFrontend)
        #expect(fixture.told == [.diskFull(.deploy)])
        #expect(a.adapter.configuration.chordDuration != 0.25)
        fixture.free = .max
        fixture.activate(a)
        #expect(a.adapter.configuration.chordDuration == 0.25)
    }

    /// With no session left librime closes the user dictionaries; opening one
    /// again on a disk that filled up since would lose it.
    @Test func theFirstSessionNeedsRoomToo() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let adapter = fixture.service.makeAdapter()
        let text = RecordingClient(bundleIdentifier: "example.Editor")
        fixture.free = Self.nothing
        adapter.activate(capsLockOn: false, client: text)
        #expect(adapter.sessionID == nil)
        #expect(!fixture.engine.isRunning)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.stopped)])
        #expect(fixture.panel.messages.count == 1)

        fixture.free = .max
        adapter.activate(capsLockOn: false, client: text)
        #expect(fixture.engine.isRunning)
        adapter.close()
    }

    /// It starts with the schema used last, whose dictionary may not be open.
    @Test func anotherWindowNeedsRoomToo() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        fixture.free = Self.nothing
        fixture.type("i", into: a)
        #expect(fixture.engine.input(in: a.id) == "ni")

        let adapter = fixture.service.makeAdapter()
        let text = RecordingClient(bundleIdentifier: "example.Other")
        adapter.activate(capsLockOn: false, client: text)
        #expect(adapter.sessionID == nil)
        #expect(!fixture.engine.isRunning)
        // What was typed is not lost with the session.
        #expect(a.text.commits == ["ni"])
        #expect(a.text.marked.text.isEmpty)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.stopped)])
        #expect(fixture.panel.messages.count == 1)

        fixture.free = .max
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "　")
        adapter.close()
    }

    /// The window that is typed in may be the one that has lost its session,
    /// as after a sync.
    @Test func aNewSessionForTheActiveWindowNeedsRoomToo() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        let b = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(b)
        fixture.activate(a)
        fixture.engine.destroySession(a.id)
        fixture.free = Self.nothing
        fixture.type("n", into: a)
        #expect(!fixture.engine.isRunning)
        #expect(a.text.commits.isEmpty)
        #expect(fixture.told == [.diskFull(.stopped)])
    }

    /// F4 and Rime's own key bindings can switch to a schema whose user
    /// dictionary is not open. Typing goes on with the one that is.
    @Test(arguments: SchemaSwitch.allCases)
    func aFullDiskKeepsTheSchema(by way: SchemaSwitch) async throws {
        let fixture = try SessionFixture(variants: ["scribe_keys": { schema in
            schema.replacingOccurrences(of: "name: Scribe Test", with: "name: Scribe Keys")
                .replacingOccurrences(of: "    - speller\n", with: "    - key_binder\n    - speller\n") + """

            key_binder:
              bindings:
                - { when: always, accept: "Control+Shift+1", select: scribe_inline }

            """
        }])
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write("""
            patch:
              switcher: { caption: menu, hotkeys: [F4] }
              schema_list: [{schema: scribe_inline}, {schema: scribe_keys}]
            """, to: "default.custom.yaml")
        fixture.service.request(.reload)
        await fixture.settle()
        fixture.told = []
        let a = try fixture.makeClient(schema: "scribe_keys")
        fixture.activate(a)
        await fixture.settle()
        fixture.panel.messages = []
        fixture.type("n", into: a)
        fixture.free = Self.nothing

        way.perform(in: fixture, a)
        #expect(a.adapter.currentSchemaID == "scribe_keys")
        #expect(fixture.engine.isRunning)
        await fixture.settle()
        #expect(fixture.told == [.diskFull(.schema)])
        #expect(fixture.panel.messages == [DeployMessage.diskFull(.schema).summary(Bundle.main.localized)])
        // The menu is closed, and nothing went to the client.
        #expect(a.text.commits.isEmpty)
        #expect(fixture.engine.input(in: a.id) == "n")
        fixture.type("i ", into: a)
        #expect(a.text.commits == ["你"])
        #expect(fixture.told == [.diskFull(.schema)])

        fixture.free = .max
        way.perform(in: fixture, a)
        #expect(a.adapter.currentSchemaID == "scribe_inline")
        #expect(a.text.commits == ["你"])
        #expect(fixture.told == [.diskFull(.schema)])
    }

    enum SchemaSwitch: CaseIterable {
        case menuDigit, menuSpace, menuClick, keyBinding

        @MainActor func perform(in fixture: SessionFixture, _ client: SessionFixture.Client) {
            if self == .keyBinding {
                #expect(fixture.press(0x12, "!", [.control, .shift], in: client) || fixture.press(0x12, "1", [.control, .shift], in: client))
                return
            }
            #expect(fixture.press(0x76, in: client))
            #expect(client.adapter.currentSchemaID == ".default")
            let candidates = fixture.engine.context(in: client.id).menu?.candidates ?? []
            let index = candidates.firstIndex { $0.text == "Scribe Test" } ?? 0
            switch self {
            case .menuDigit:
                #expect(fixture.press(0x13, "\(index + 1)", in: client))
            case .menuSpace:
                for _ in 0..<index { #expect(fixture.press(0x7d, in: client)) }
                #expect(fixture.press(0x31, " ", in: client))
            case .menuClick:
                client.adapter.candidatePanel(CandidatePanel(), didSelectCandidateAt: index)
            case .keyBinding:
                break
            }
        }
    }

    /// Not 部署出错, which would send the user to look for a mistake.
    @Test func aDeployTheDiskStoppedIsTriedAgain() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        try fixture.write("patch:\n  translator/dictionary: missing\n", to: "scribe_test.custom.yaml")
        fixture.service.request(.reload)
        fixture.free = Self.little
        await fixture.settle()
        #expect(fixture.told == [.start, .diskFull(.deploy)])

        try FileManager.default.removeItem(at: fixture.user.appending(path: "scribe_test.custom.yaml"))
        fixture.free = .max
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.told == [.start, .diskFull(.deploy), .start, .success])
    }

    /// librime announces that it could not repair a user dictionary like a
    /// failed deploy. Nobody asked for one, and the words may well be gone.
    @Test func aFailedRepairIsNoPostponedDeploy() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.free = Self.little
        fixture.engine.notificationHandler?(RimeNotification(sessionID: RimeSessionID(rawValue: 0, generation: 0), type: "deploy", value: "failure"))
        #expect(fixture.told == [.failure])
        fixture.free = .max
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.told == [.failure])
    }

    /// librime announces a failed sync like a failed deploy.
    @Test func aSyncTheDiskStoppedIsTriedAgain() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        // Nothing can be written where a file is in the way of the folder.
        try fixture.write("", to: "blocked")
        try fixture.write("installation_id: test\nsync_dir: '\(fixture.user.path)/blocked'\n", to: "installation.yaml")
        fixture.service.request(.sync)
        fixture.free = Self.little
        await fixture.settle()
        #expect(fixture.told == [.start, .diskFull(.sync)])

        try fixture.write("installation_id: test\n", to: "installation.yaml")
        fixture.free = .max
        fixture.activate(a)
        await fixture.settle()
        #expect(fixture.told == [.start, .diskFull(.sync), .start, .success])
        #expect(FileManager.default.fileExists(atPath: fixture.user.appending(path: "sync/test").path))
    }

    /// A compile leaves an empty file when the disk fills up, and librime
    /// then fails in every deploy and session.
    @Test(arguments: ["launch", "reload"])
    func emptyCompiledFilesAreBuiltAgain(task: String) async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        fixture.engine.stop()
        let table = fixture.user.appending(path: "build/scribe_test.table.bin")
        #expect(FileManager.default.fileExists(atPath: table.path))
        try Data().write(to: table)

        if task == "launch" {
            fixture.service.startEngine(deploying: true)
        } else {
            fixture.service.request(.reload)
        }
        await fixture.settle()

        #expect(fixture.told == [.start, .success])
        #expect(try Data(contentsOf: table).isEmpty == false)
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(fixture.panel.snapshot?.entries.isEmpty == false)
    }

    // MARK: A cancelled logout

    /// Whether or not a key was typed first, which starts librime too.
    @Test(arguments: [false, true])
    func syncingAfterACancelledLogoutWorks(typedFirst: Bool) async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.service.finalizeForPowerOff()
        #expect(!fixture.engine.isRunning)
        if typedFirst { fixture.type("n", into: a) }

        fixture.service.request(.sync)
        await fixture.settle()

        #expect(fixture.engine.isRunning)
        #expect(fixture.told == [.start, .success])
        let sync = fixture.user.appending(path: "sync")
        #expect((try? FileManager.default.contentsOfDirectory(atPath: sync.path))?.isEmpty == false)
    }

    /// Whatever waits behind a deploy would start librime again, and the Mac
    /// may end Scribe in the middle of it.
    @Test(arguments: [MaintenanceQueue.Task.reload, .sync])
    func whatWaitsBehindADeployDoesNotStartLibrimeDuringALogout(task: MaintenanceQueue.Task) async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.service.request(.reload)
        fixture.service.request(task)
        fixture.service.finalizeForPowerOff()
        await fixture.settle()
        #expect(!fixture.engine.isRunning)
        #expect(fixture.told == [.start, .success])

        // It goes on once the logout turns out to be cancelled.
        fixture.type("n", into: a)
        await fixture.wait { fixture.told.count == 4 }
        #expect(fixture.told == [.start, .success, .start, .success])
        fixture.type("n", into: a)
        #expect(fixture.panel.visible)
    }

    /// The other task then goes first, which needs librime.
    @Test func aRedeployAfterACancelledLogoutDoesNotSkipWhatWaits() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        fixture.service.request(.reload)
        fixture.service.request(.sync)
        fixture.service.finalizeForPowerOff()
        await fixture.settle()
        fixture.service.request(.reload)
        await fixture.wait { fixture.told.count == 6 }
        #expect(!fixture.told.contains(.syncFailure))
        #expect(fixture.told.filter { $0 == .success }.count == 3)
    }

    /// The deploy ends while librime is closed for a logout that is then
    /// cancelled. Its themes and settings still apply, and so does the
    /// system's appearance.
    @Test func aDeployThatEndsDuringACancelledLogoutIsApplied() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_dark")
        fixture.activate(a)
        try fixture.write("patch:\n  chord_duration: 0.25\n", to: "scribe.custom.yaml")
        fixture.service.request(.reload)
        fixture.service.finalizeForPowerOff()
        await fixture.settle()
        #expect(!fixture.engine.isRunning)
        fixture.dark = true
        fixture.service.systemAppearanceChanged()

        fixture.type("n", into: a)
        #expect(fixture.engine.isRunning)
        #expect(a.adapter.configuration.chordDuration == 0.25)
        let b = try fixture.makeClient(schema: "scribe_dark")
        fixture.activate(b)
        fixture.type("n", into: b)
        #expect(!b.adapter.configuration.presentation.inlinePreedit)
        #expect(b.text.marked.text == "　")
        fixture.dark = false
        fixture.service.systemAppearanceChanged()
        #expect(b.text.marked.text == "n")
    }

    /// Nothing needs librime between the two, so the second finds it closed.
    @Test func twoCancelledLogoutsInARowStillStartItAgain() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.service.finalizeForPowerOff()
        fixture.service.finalizeForPowerOff()
        fixture.service.request(.sync)
        await fixture.settle()
        #expect(fixture.told == [.start, .success])
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "　")
    }

    @Test func aCancelledLogoutOnAFullDiskStartsLater() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.service.finalizeForPowerOff()
        fixture.free = Self.nothing
        fixture.type("nih", into: a)
        #expect(!fixture.engine.isRunning)
        #expect(fixture.told == [.diskFull(.stopped)])
        fixture.free = .max
        fixture.activate(a)
        #expect(fixture.engine.isRunning)
    }

    /// After the startup guard librime is off on purpose.
    @Test func aSyncWithoutLibrimeSaysSo() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        fixture.engine.stop()
        fixture.service.request(.sync)
        #expect(!fixture.engine.isRunning)
        #expect(fixture.told == [.syncFailure])
    }
}
