import AppKit
import Foundation
import Testing

@MainActor
@Test func menuOffersTheMaintenanceCommandsInOrder() {
    let menu = InputMenu.make(target: NSObject())
    #expect(menu.items.map(\.title) == ["Deploy", "Sync user data", "Settings…", "Logs…", "User folder…", "Help…"])
    #expect(menu.items.map(\.action) == [
        InputMenu.Command.deploy.action, InputMenu.Command.sync.action, InputMenu.Command.openSettings.action,
        InputMenu.Command.openLogs.action, InputMenu.Command.openUserFolder.action, InputMenu.Command.openHelp.action,
    ])
    #expect(InputMenu.Command.openSettings.action == Selector(("openSettings:")))
    // As in Squirrel: Control-Option-` deploys.
    #expect(menu.items[0].keyEquivalent == "`")
    #expect(menu.items[0].keyEquivalentModifierMask == [.control, .option])
}

@MainActor
@Test func onlyBuildsThatUpdateThemselvesOfferToCheckForUpdates() {
    #expect(InputMenu.make(target: NSObject(), offersUpdates: false).items.count == 6)
    let menu = InputMenu.make(target: NSObject(), offersUpdates: true)
    #expect(menu.items.count == 7)
    #expect(menu.items[6].title == "Check for updates…")
    #expect(menu.items[6].action == InputMenu.Command.checkForUpdates.action)
    #expect(menu.items[6].action == Selector(("checkForUpdates:")))
}

/// Every string the app shows is translated into English, Simplified and
/// Traditional Chinese.
@Test func everyLanguageHasEveryString() throws {
    let resources = URL(filePath: #filePath)
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // App
        .appending(path: "Resources", directoryHint: .isDirectory)
    var keysByLanguage: [String: Set<String>] = [:]
    for language in ["en", "zh-Hans", "zh-Hant"] {
        let file = resources.appending(path: "\(language).lproj/Localizable.strings")
        let strings = try #require(NSDictionary(contentsOf: file) as? [String: String], "\(language)")
        keysByLanguage[language] = Set(strings.keys)
        #expect(strings.values.allSatisfy { !$0.isEmpty }, "\(language)")
    }
    #expect(keysByLanguage["en"] == keysByLanguage["zh-Hans"])
    #expect(keysByLanguage["en"] == keysByLanguage["zh-Hant"])
    for command in InputMenu.Command.allCases {
        #expect(keysByLanguage["en"]?.contains(command.title) == true, "\(command.title)")
    }
    #expect(keysByLanguage["en"]?.contains(LaunchGuard.warningKey) == true)
    for message in DeployMessageTests.everyMessage {
        #expect(keysByLanguage["en"]?.contains(message.key) == true, "\(message.key)")
    }
    #expect(keysByLanguage["en"]?.contains("update_available") == true)
}

@Suite struct LaunchGuardTests {
    let file = FileManager.default.temporaryDirectory.appending(path: "scribe-launch-test-\(UUID().uuidString)")

    @Test func firstLaunchIsFine() {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(!LaunchGuard(file: file).isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000)))
    }

    @Test func relaunchWithinTwoSecondsIsAProblem() {
        defer { try? FileManager.default.removeItem(at: file) }
        let guard_ = LaunchGuard(file: file)
        _ = guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000))
        #expect(guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1001.5)))
    }

    @Test func relaunchLaterIsFine() {
        defer { try? FileManager.default.removeItem(at: file) }
        let guard_ = LaunchGuard(file: file)
        _ = guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000))
        #expect(!guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1003)))
    }

    /// The system starts an input method again at once when an update or
    /// `--quit` quits it; that is not a crash.
    @Test func aRelaunchAfterACleanQuitIsFine() {
        defer { try? FileManager.default.removeItem(at: file) }
        let guard_ = LaunchGuard(file: file)
        _ = guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000))
        guard_.recordCleanQuit()
        #expect(!guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000.3)))
    }

    @Test func aCleanQuitCountsOnlyForItsOwnLaunch() {
        defer { try? FileManager.default.removeItem(at: file) }
        let guard_ = LaunchGuard(file: file)
        _ = guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000))
        guard_.recordCleanQuit()
        #expect(!guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000.5)))
        // This launch crashes before it quits.
        #expect(guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1001)))
    }

    /// Up to 0.2.2 the file held only the launch time.
    @Test func aRecordFromAnOlderVersionCountsAsNotQuitCleanly() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(Double(1000)).write(to: file)
        let guard_ = LaunchGuard(file: file)
        #expect(guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1001)))
        guard_.recordCleanQuit()
        #expect(!guard_.isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1001.5)))
    }

    @Test func aCleanQuitWithoutALaunchWritesNothing() {
        defer { try? FileManager.default.removeItem(at: file) }
        LaunchGuard(file: file).recordCleanQuit()
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test func aDamagedRecordIsIgnored() throws {
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("not a date".utf8).write(to: file)
        #expect(!LaunchGuard(file: file).isRelaunchTooSoon(now: Date(timeIntervalSince1970: 1000)))
    }
}
