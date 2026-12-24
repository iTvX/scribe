import Foundation
import Testing

@MainActor
@Suite struct ClientEngineTests {
    /// Makes an app with these files and this Info.plist.
    func app(_ files: [String], info: [String: Any] = [:]) throws -> URL {
        let app = FileManager.default.temporaryDirectory.appending(path: "scribe-engine-\(UUID()).app")
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))
        for file in files {
            let url = contents.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        return app
    }

    func engine(_ files: [String], info: [String: Any] = [:]) throws -> ClientEngine {
        let app = try app(files, info: info)
        defer { try? FileManager.default.removeItem(at: app) }
        return ClientEngine(appAt: app)
    }

    static func schemes(_ names: String...) -> [String: Any] {
        ["CFBundleURLTypes": [["CFBundleURLName": "Files"], ["CFBundleURLSchemes": names]]]
    }

    /// Each app may name Chromium's framework as it likes.
    @Test(arguments: ["Electron Framework", "Codex Framework", "Chromium Embedded Framework"])
    func anAppWithChromiumInsideIsFound(framework: String) throws {
        let files = ["Frameworks/Squirrel.framework/Squirrel", "Frameworks/\(framework).framework/Resources/resources.pak"]
        #expect(try engine(files) == .chromiumApp)
        #expect(try engine(files, info: Self.schemes("vscode")) == .chromiumApp)
    }

    @Test func aBrowserOpensWebPages() throws {
        let files = ["Frameworks/Google Chrome Framework.framework/Resources/resources.pak"]
        #expect(try engine(files, info: Self.schemes("http", "https")) == .chromiumBrowser)
    }

    @Test func aWebAppBelongsToItsBrowser() throws {
        #expect(try engine(["MacOS/app_mode_loader"], info: ["CrAppModeShortcutID": "abc"]) == .chromiumBrowser)
    }

    @Test func otherAppsAreJustApps() throws {
        #expect(try engine([]) == .other)
        // Safari opens web pages too.
        #expect(try engine([], info: Self.schemes("http")) == .other)
        // Flutter also brings ICU's data, and Qt its own build of Chromium.
        #expect(try engine([
            "Frameworks/FlutterMacOS.framework/Resources/icudtl.dat",
            "Frameworks/QtWebEngineCore.framework/Resources/qtwebengine_resources.pak",
        ]) == .other)
        #expect(ClientEngine(appAt: URL(filePath: "/nowhere.app")) == .other)
    }

    /// Looking there could make macOS ask the user for permission.
    @Test func foldersThatNeedPermissionAreLeftAlone() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for path in ["Documents/My.app", "Downloads/My.app", "Library/Mobile Documents/My.app"] {
            #expect(!ClientEngines.mayRead(home.appending(path: path)))
        }
        #expect(!ClientEngines.mayRead(URL(filePath: "/Volumes/Disk/My.app")))
        #expect(ClientEngines.mayRead(home.appending(path: "Applications/My.app")))
        #expect(ClientEngines.mayRead(URL(filePath: "/Applications/My.app")))
    }

    @Test func anAppThatDoesNotRunIsNothingSpecial() {
        #expect(ClientEngines().engine(of: "io.github.itvx.scribe.no-such-app") == .other)
    }

    static let chromium = ["Frameworks/Electron Framework.framework/Resources/resources.pak"]

    @Test func anAppIsLookedAtOnce() throws {
        let app = try app(Self.chromium)
        defer { try? FileManager.default.removeItem(at: app) }
        var looks = 0
        let engines = ClientEngines { bundleID in
            #expect(bundleID == "example.app")
            looks += 1
            return [app]
        }
        #expect(engines.engine(of: "example.app") == .chromiumApp)
        #expect(engines.engine(of: "example.app") == .chromiumApp)
        #expect(looks == 1)
    }

    /// First opened from its disk image, and later from Applications.
    @Test func aCopyThatMayNotBeReadSaysNothingAboutTheNext() throws {
        let installed = try app(Self.chromium)
        defer { try? FileManager.default.removeItem(at: installed) }
        var running = [URL(filePath: "/Volumes/no-such-disk/My.app")]
        let engines = ClientEngines { _ in running }
        #expect(engines.engine(of: "example.app") == .other)
        running = []
        #expect(engines.engine(of: "example.app") == .other)
        running = [installed]
        #expect(engines.engine(of: "example.app") == .chromiumApp)
    }

    @Test func oneCopyWithChromiumIsEnough() throws {
        let old = try app([]), new = try app(Self.chromium)
        defer {
            try? FileManager.default.removeItem(at: old)
            try? FileManager.default.removeItem(at: new)
        }
        #expect(ClientEngines { _ in [old, new] }.engine(of: "example.app") == .chromiumApp)
    }
}
