import Foundation
import RimeKit
import ScribeConfig
import Testing

// librime calls a deploy a success after leaving out every file it cannot
// parse. These run real deploys on such files.
extension RecoveryTests {
    static let broken = "patch:\n  menu/page_size: 8\n    style: 1\n"

    @Test(arguments: ["default", "squirrel", "scribe", "scribe_test"])
    func aBrokenCustomFileIsNamedInsteadOfReportingSuccess(config: String) async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write(Self.broken, to: "\(config).custom.yaml")

        fixture.service.request(.reload)
        await fixture.settle()

        let file = BrokenConfigFile(name: "\(config).custom.yaml")
        #expect(fixture.told == [.start, .ignoredFiles([.init(file: file, isInTrash: false)])])

        // Once it is fixed, the next deploy is a success again.
        try fixture.write("patch:\n  menu/page_size: 8\n", to: "\(config).custom.yaml")
        fixture.told = []
        fixture.service.request(.reload)
        await fixture.settle()
        #expect(fixture.told == [.start, .success])
    }

    @Test func everyBrokenFileIsNamed() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        try fixture.write(Self.broken, to: "scribe_test.custom.yaml")
        try fixture.write("patch:\n\tmenu/page_size: 8\n", to: "default.custom.yaml")
        // Nobody uses this schema, so nobody misses its settings.
        try fixture.write(Self.broken, to: "unused.custom.yaml")

        fixture.service.request(.reload)
        await fixture.settle()

        #expect(fixture.told.last == .ignoredFiles([
            .init(file: BrokenConfigFile(name: "default.custom.yaml", tabLine: 2), isInTrash: false),
            .init(file: BrokenConfigFile(name: "scribe_test.custom.yaml"), isInTrash: false),
        ]))
        // Near the caret too: the notification has no banner.
        #expect(fixture.panel.messages.count == 1)
    }

    /// Those of the schema used last and of dependencies count too, listed or
    /// not: a broken default.custom.yaml can be why they are not.
    @Test func schemasInUseWithoutBeingListedCount() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write("patch:\n  schema_list: [{schema: scribe_test}]\n", to: "default.custom.yaml")
        try fixture.write("patch:\n  schema/dependencies: [scribe_dark]\n", to: "scribe_test.custom.yaml")
        try fixture.write("var: {previously_selected_schema: scribe_inline}\n", to: "user.yaml")
        for schema in ["scribe_dark", "scribe_inline", "unused"] {
            try fixture.write(Self.broken, to: "\(schema).custom.yaml")
        }

        fixture.service.request(.reload)
        await fixture.settle()

        #expect(fixture.told.last == .ignoredFiles(["scribe_inline", "scribe_dark"].map {
            .init(file: BrokenConfigFile(name: "\($0).custom.yaml"), isInTrash: false)
        }))
    }

    /// librime takes a broken default.yaml for an outdated copy of its own
    /// and moves it away.
    @Test(arguments: ["default", "squirrel", "scribe"])
    func aBrokenFileOfTheUsersOwnIsNamedOnceMovedToTheTrash(config: String) async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write("config_version: '9'\n  menu: {page_size: 8}\n", to: "\(config).yaml")

        fixture.service.request(.reload)
        await fixture.settle()

        #expect(!FileManager.default.fileExists(atPath: fixture.user.appending(path: "\(config).yaml").path))
        #expect(fixture.told == [.start, .ignoredFiles([.init(file: BrokenConfigFile(name: "\(config).yaml"), isInTrash: true)])])
        fixture.told = []
        fixture.service.request(.reload)
        await fixture.settle()
        #expect(fixture.told == [.start, .success])
    }

    @Test func aDeployWithUnusualButValidFilesIsASuccess() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write("", to: "default.custom.yaml")
        try fixture.write("# 还没有写\n", to: "squirrel.custom.yaml")
        try fixture.write("\u{FEFF}patch: {status_icon: true}\r\n", to: "scribe.custom.yaml")
        try FileManager.default.createSymbolicLink(
            at: fixture.user.appending(path: "scribe_test.custom.yaml"), withDestinationURL: fixture.user.appending(path: "nowhere"))
        fixture.service.request(.reload)
        await fixture.settle()
        #expect(fixture.told == [.start, .success])
    }

    /// What Scribe Settings asks for after saving 外观 says so as well.
    @Test func aFrontendReloadNamesABrokenFile() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write(Self.broken, to: "squirrel.custom.yaml")
        // Not part of this deploy.
        try fixture.write(Self.broken, to: "default.custom.yaml")
        fixture.service.request(.reloadFrontend)
        await fixture.settle()
        #expect(fixture.told == [.ignoredFiles([.init(file: BrokenConfigFile(name: "squirrel.custom.yaml"), isInTrash: false)])])
    }

    /// A sync ends in the same event as a deploy, and deploys nothing.
    @Test func aSyncDoesNotReportTheDeployBefore() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write(Self.broken, to: "default.custom.yaml")
        fixture.service.request(.reload)
        await fixture.settle()
        fixture.told = []
        fixture.service.request(.sync)
        await fixture.settle()
        #expect(fixture.told == [.start, .success])
    }

    /// An import asks for both, one behind the other. The sync's result
    /// replaces the deploy's, so it must not be 部署完成 either.
    @Test func aSyncRightAfterADeployRepeatsWhatItIgnored() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write(Self.broken, to: "default.custom.yaml")
        let ignored = DeployMessage.ignoredFiles([.init(file: BrokenConfigFile(name: "default.custom.yaml"), isInTrash: false)])

        fixture.service.request(.reload)
        fixture.service.request(.sync)
        await fixture.settle()
        await fixture.settle()
        #expect(fixture.told == [.start, ignored, .start, ignored])

        // A sync by itself says how the sync went.
        fixture.told = []
        fixture.service.request(.sync)
        await fixture.settle()
        #expect(fixture.told == [.start, .success])
    }

    /// 重新部署 chosen twice, or by Scribe Settings during a deploy. The file is
    /// in `trash` once the first has run, and the last message is what stays.
    /// The second can also start before the first one's result is handled.
    @Test(arguments: [false, true])
    func aDeployRightBehindAnotherRepeatsWhatItIgnored(startsEarly: Bool) async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write("config_version: '9'\n  menu: {page_size: 8}\n", to: "default.yaml")
        fixture.service.request(.reload)
        if startsEarly { fixture.engine.joinMaintenance() }
        fixture.service.request(.reload)
        await fixture.wait { fixture.told.count == 4 }
        let ignored = DeployMessage.ignoredFiles([.init(file: BrokenConfigFile(name: "default.yaml"), isInTrash: true)])
        #expect(fixture.told == [.start, ignored, .start, ignored])

        // One that nobody asked for before says how it went itself.
        fixture.told = []
        fixture.service.request(.reload)
        await fixture.settle()
        #expect(fixture.told == [.start, .success])
    }

    /// Saving 外观 between the two parts of an import.
    @Test(arguments: [false, true])
    func aSyncRepeatsWhatTheDeployIgnoredAfterAFrontendReloadToo(frontendIsBroken: Bool) async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        try fixture.write(Self.broken, to: "default.custom.yaml")
        if frontendIsBroken { try fixture.write(Self.broken, to: "scribe.custom.yaml") }
        let ignored = DeployMessage.ignoredFiles((["default"] + (frontendIsBroken ? ["scribe"] : [])).map {
            .init(file: BrokenConfigFile(name: "\($0).custom.yaml"), isInTrash: false)
        })
        fixture.service.request(.reload)
        fixture.service.request(.reloadFrontend)
        fixture.service.request(.sync)
        await fixture.wait { fixture.told.filter { $0 == .start }.count == 2 && !fixture.engine.isInMaintenance }
        #expect(fixture.told == [.start, ignored] + (frontendIsBroken ? [ignored] : []) + [.start, ignored])
    }

    /// The restart in between finds nothing to deploy and says nothing.
    @Test func aSyncAfterARestartForTheIdentityStillNamesTheBrokenFile() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let identity = fixture.service.identity
        defer { identity.store(in: .standard) }
        try fixture.write(Self.broken, to: "default.custom.yaml")
        try fixture.write("patch:\n  compatibility/report_as_squirrel: \(identity == .scribe)\n", to: "scribe.custom.yaml")
        fixture.service.request(.reload)
        fixture.service.request(.sync)
        await fixture.wait { fixture.told.filter { $0 == .start }.count == 2 && !fixture.engine.isInMaintenance }
        #expect(fixture.service.identity != identity)
        let ignored = DeployMessage.ignoredFiles([.init(file: BrokenConfigFile(name: "default.custom.yaml"), isInTrash: false)])
        #expect(fixture.told == [.start, ignored, .start, ignored])
    }

    /// Scribe's own two files are deployed at every start, also when librime
    /// finds nothing to do, as after a file was changed in place with its old
    /// time kept.
    @Test func aStartWithNothingForLibrimeStillNamesABrokenFile() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        // librime left this one alone, and its last build still works.
        try fixture.write(Self.broken, to: "default.custom.yaml")
        try fixture.write(Self.broken, to: "scribe.custom.yaml")
        try fixture.makeEverythingOld()
        fixture.engine.stop()
        fixture.service.startEngine(deploying: true)
        #expect(!fixture.engine.isInMaintenance)
        await fixture.settle()
        #expect(fixture.told == [.ignoredFiles([.init(file: BrokenConfigFile(name: "scribe.custom.yaml"), isInTrash: false)])])

        try fixture.write("patch:\n  chord_duration: 0.2\n", to: "scribe.custom.yaml")
        try fixture.makeEverythingOld()
        fixture.told = []
        fixture.engine.stop()
        fixture.service.startEngine(deploying: true)
        await fixture.settle()
        #expect(fixture.told.isEmpty)
    }

    @Test func aStartWithNothingForLibrimeStillAppliesTheIdentity() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let identity = fixture.service.identity
        defer { identity.store(in: .standard) }
        try fixture.write("patch:\n  compatibility/report_as_squirrel: \(identity == .scribe)\n", to: "scribe.custom.yaml")
        try fixture.makeEverythingOld()
        fixture.engine.stop()
        fixture.service.startEngine(deploying: true)
        await fixture.settle()
        #expect(fixture.service.identity != identity)
        #expect(fixture.service.identity == DistributionIdentity(try #require(ScribeCompatibility.load(from: fixture.engine))))
        #expect(fixture.engine.isRunning)
        #expect(fixture.told.isEmpty)
    }

    /// librime keeps its open configs in a map without a lock, so nothing here
    /// may read one while the next deploy runs; `withConfig` stops a debug
    /// build that does.
    @Test func configsAreReadBeforeAWaitingDeployStarts() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        // The first deploy has something new to apply.
        try fixture.write("patch:\n  chord_duration: 0.25\n", to: "scribe.custom.yaml")
        try FileManager.default.removeItem(at: fixture.user.appending(path: "build"))
        fixture.service.request(.reload)
        fixture.service.request(.reload)
        await fixture.wait { fixture.told.count == 4 }
        #expect(fixture.told == [.start, .success, .start, .success])
        #expect(a.adapter.configuration.chordDuration == 0.25)
    }

    /// A changed report_as_squirrel restarts librime, which deploys again if
    /// it finds changes. The file is in `trash` by then.
    @Test func aRestartRightAfterADeployRepeatsWhatItIgnored() async throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        await fixture.connect()
        let identity = fixture.service.identity
        defer { identity.store(in: .standard) }
        try fixture.write("config_version: '9'\n  menu: {page_size: 8}\n", to: "default.yaml")
        try fixture.write("patch:\n  compatibility/report_as_squirrel: \(identity == .scribe)\n", to: "scribe.custom.yaml")
        // Newer than any deploy, so librime always finds a change.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 3600)],
                                              ofItemAtPath: fixture.user.appending(path: "scribe.custom.yaml").path)
        fixture.service.request(.reload)
        await fixture.settle()
        await fixture.settle()
        let ignored = DeployMessage.ignoredFiles([.init(file: BrokenConfigFile(name: "default.yaml"), isInTrash: true)])
        #expect(fixture.service.identity != identity)
        #expect(fixture.told == [.start, ignored, .start, ignored])
    }
}
