import Foundation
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
}
