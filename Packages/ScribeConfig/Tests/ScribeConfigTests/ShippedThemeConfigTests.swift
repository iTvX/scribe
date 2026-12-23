import Foundation
import RimeKit
@testable import ScribeConfig
import Testing

/// The themes that SharedSupport/scribe.yaml comes with: choosable by
/// everyone, chosen for nobody. ScribeUI's ShippedThemeTests covers how they
/// look. Every test that starts the engine stops it before returning (see
/// LibrimeConfigTests).
@MainActor
@Suite("shipped themes", .serialized)
struct ShippedThemeConfigTests {
    nonisolated static let names = ["scribe_blue": "系统蓝", "scribe_pale": "淡色", "scribe_vermilion": "朱红"]
    nonisolated static let ids = names.keys.sorted()

    let engine = LibrimeEngine.shared
    let scribe: ConfigNode
    let squirrel: ConfigNode

    init() throws {
        scribe = try Self.read(ConfigFixtures.scribeYAML)
        squirrel = try Self.read(ConfigFixtures.squirrelYAML)
    }

    /// The shipped file must not decide anything: a value in it would win
    /// over the user's squirrel.yaml.
    @Test func nothingIsChosen() throws {
        #expect(Set(scribe.mapKeys(at: "") ?? []) == ["config_version", "compatibility", "themes"])
        #expect(ConfigDiagnostics.check(scribe: scribe, squirrel: squirrel) == [])
        for user in [squirrel, try Self.read(ConfigFixtures.rimeIceYAML), maxSample] {
            #expect(Appearance(squirrel: user, scribe: scribe) == Appearance(squirrel: user))
            #expect(ScribeSettings(squirrel: user, scribe: scribe) == ScribeSettings(squirrel: user))
        }
        #expect(ScribeConverter.convert(user: squirrel, baseline: squirrel, scribe: scribe).isEmpty)
    }

    @Test func areListed() throws {
        let listed = availableThemes(scribe: scribe, squirrel: squirrel)
        #expect(listed.filter { $0.origin == .scribe } == Self.ids.map {
            ThemeInfo(id: $0, name: Self.names[$0], author: "中书", hasDark: true, origin: .scribe)
        })
        // A shipped theme would hide a preset with the same ID.
        for file in [ConfigFixtures.squirrelYAML, ConfigFixtures.rimeIceYAML] {
            let presets = try #require(try Self.read(file).mapKeys(at: "preset_color_schemes"))
            #expect(Set(presets).isDisjoint(with: Self.ids))
        }
        #expect(Self.ids.allSatisfy(ThemeID.isValidForSettings))
    }

    @Test(arguments: ids)
    func canBeChosen(_ id: String) throws {
        for key in ["appearance/theme", "appearance/dark_theme"] {
            let chosen = scribe.setting(key, to: .scalar(id))
            #expect(ConfigDiagnostics.check(scribe: chosen, squirrel: squirrel) == [])
        }
        let appearance = Appearance(squirrel: squirrel, scribe: scribe.setting("appearance/theme", to: .scalar(id)))
        #expect(appearance.light.colorSchemeID == id)
        #expect(appearance.dark?.colorSchemeID == "\(id):dark")
        #expect(appearance.light.colors != appearance.dark?.colors)
        // Every key is one Scribe reads.
        for path in Self.leaves(of: try #require(scribe.node(at: "themes/\(id)")), at: "themes/\(id)") {
            #expect(ScribeKeyMap.squirrelPath(forScribe: path) != nil, "\(path)")
        }
    }

    /// How candidates are arranged, where the input code goes, and how big
    /// the text is stay as the user has them.
    @Test(arguments: ids)
    func leaveTheUsersChoicesAlone(_ id: String) throws {
        for style in [
            ["candidate_list_layout": "linear", "text_orientation": "horizontal", "inline_preedit": "true", "show_paging": "true", "font_point": "24"],
            ["candidate_list_layout": "stacked", "text_orientation": "vertical", "inline_preedit": "false", "show_paging": "false", "font_point": "14"],
        ] {
            var user = squirrel
            for (key, value) in style {
                user = user.setting("style/\(key)", to: .scalar(value))
            }
            let before = Appearance(squirrel: user).light
            let chosen = Appearance(squirrel: user, scribe: scribe.setting("appearance/theme", to: .scalar(id)))
            for theme in [chosen.light, try #require(chosen.dark)] {
                #expect(theme.layout == before.layout)
                #expect(theme.orientation == before.orientation)
                #expect(theme.inlinePreedit == before.inlinePreedit)
                #expect(theme.showPaging == before.showPaging)
                #expect(theme.candidateFont.pointSize == before.candidateFont.pointSize)
            }
        }
    }

    /// A colour scheme's own arrangement, as in Max's sample, goes when a
    /// shipped theme takes its place. Setting it again needs no personal copy.
    @Test(arguments: ids)
    func anotherThemesChoicesAreSetAgain(_ id: String) throws {
        let settings = AppearanceSettings(squirrel: maxSample, scribe: scribe)
        #expect(settings.appearance().light.layout == .linear)
        var pending: [String: ConfigNode?] = ["appearance/theme": .scalar(id)]
        #expect(settings.appearance(with: pending).light.layout == .stacked)
        for (path, value) in ["appearance/layout": "linear", "appearance/font/size": "20"] {
            #expect(settings.editableStylePaths(for: path, with: pending) == [path])
            #expect(settings.themesSetting(path, with: pending).isEmpty)
            pending[path] = .scalar(value)
        }
        let edited = settings.appearance(with: pending)
        for theme in [edited.light, try #require(edited.dark)] {
            #expect(theme.layout == .linear)
            #expect(theme.candidateFont.pointSize == 20)
        }
    }

    /// What people write under `themes` in scribe.custom.yaml still works
    /// beside the shipped themes, through librime's own patching.
    @Test(arguments: [
        // A theme of their own, added in either way.
        Patch(##"themes/mine: {name: 我的, light: {background: "#ABCDEF"}}"##, choosing: "mine", background: "#ABCDEF", ids: ids + ["mine"]),
        Patch(##"themes/+: {mine: {name: 我的, light: {background: "#ABCDEF"}}}"##, choosing: "mine", background: "#ABCDEF", ids: ids + ["mine"]),
        // `themes` replaced as a whole: only theirs are left.
        Patch(##"themes: {mine: {light: {background: "#ABCDEF"}}}"##, choosing: "mine", background: "#ABCDEF", ids: ["mine"]),
        // A shipped theme with one colour changed, or replaced.
        Patch(##"themes/scribe_pale/light/background: "#ABCDEF""##, choosing: "scribe_pale", background: "#ABCDEF", ids: ids),
        Patch(##"themes/scribe_pale: {light: {background: "#ABCDEF"}}"##, choosing: "scribe_pale", background: "#ABCDEF", ids: ids),
    ])
    func patches(_ patch: Patch) throws {
        let directories = try Directories()
        defer { directories.remove() }
        try "patch:\n  appearance/theme: \(patch.theme)\n  \(patch.yaml)\n"
            .write(to: directories.user.appending(path: "scribe.custom.yaml"), atomically: true, encoding: .utf8)
        let deployed = try deploy(directories)
        #expect(deployed.mapKeys(at: "themes") == patch.ids.sorted())
        #expect(ConfigDiagnostics.check(scribe: deployed, squirrel: squirrel) == [])
        let light = Appearance(squirrel: squirrel, scribe: deployed).light
        #expect(light.colorSchemeID == patch.theme)
        #expect(light.colors.background == .rgba(try #require(RGBAColor(scribe: patch.background, colorSpace: .sRGB))))
    }

    /// An update replaces the shared scribe.yaml. librime compares the file's
    /// time with the one it built from, so the themes arrive although
    /// config_version stays. Raising that would move a user's own copy of
    /// scribe.yaml to the trash (see `keepsTheUsersOwnCopy`).
    @Test(arguments: [3600.0, -3600.0])
    func updatesReachADeployedConfig(newFileIsLaterBy seconds: TimeInterval) throws {
        let directories = try Directories()
        defer { directories.remove() }
        let file = directories.shared.appending(path: "scribe.yaml")
        let shipped = try ConfigFixtures.text(ConfigFixtures.scribeYAML)
        let themes = try #require(shipped.range(of: "\nthemes:\n"))
        let time = Date(timeIntervalSince1970: 1_780_000_000)
        func install(_ text: String, time: Date) throws {
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: file.path(percentEncoded: false))
        }
        try "patch: {appearance/font/size: 20}\n"
            .write(to: directories.user.appending(path: "scribe.custom.yaml"), atomically: true, encoding: .utf8)

        try install(String(shipped[..<themes.lowerBound]) + "\n", time: time)
        let before = try deploy(directories)
        #expect(before.mapKeys(at: "themes") == nil)
        try install(shipped, time: time.addingTimeInterval(seconds))
        let after = try deploy(directories)
        #expect(after.mapKeys(at: "themes") == Self.ids)
        #expect(after.string(at: "appearance/font/size") == "20")
        #expect(after.string(at: "config_version") == before.string(at: "config_version"))
    }

    @Test func keepsTheUsersOwnCopy() throws {
        let directories = try Directories()
        defer { directories.remove() }
        let copy = directories.user.appending(path: "scribe.yaml")
        let text = "config_version: '0.1'\nappearance: {theme: aqua}\n"
        try text.write(to: copy, atomically: true, encoding: .utf8)
        #expect(try deploy(directories).string(at: "appearance/theme") == "aqua")
        #expect(try ConfigFixtures.text(copy) == text)
        #expect(!FileManager.default.fileExists(atPath: directories.user.appending(path: "trash").path(percentEncoded: false)))
    }

    /// Choosing a theme in Scribe's settings, then changing it, which makes
    /// personal copies of both palettes.
    @Test(arguments: ids)
    func personalCopies(_ id: String) throws {
        let directories = try Directories()
        defer { directories.remove() }
        func load() throws -> AppearanceSettings {
            try AppearanceSettings.load(userDirectory: directories.user, sharedDirectory: directories.shared, schemaID: nil)
        }
        func save(_ edits: AppearanceEdits, over loaded: AppearanceSettings) throws {
            _ = try CustomPatchWriter(userDirectory: directories.user, sharedDirectory: directories.shared)
                .save("scribe", changes: edits.changes, expectedOriginal: loaded.customText)
        }

        let plain = try load()
        var choice = AppearanceEdits()
        choice.set("appearance/theme", to: .scalar(id), loaded: plain)
        try save(choice, over: plain)
        let chosen = try load()
        #expect(chosen.appearance() == plain.appearance(with: choice.pending))
        #expect(chosen.appearance().dark?.colorSchemeID == "\(id):dark")

        var edits = AppearanceEdits()
        for case .set(let path, let value) in chosen.personalThemeChanges() {
            edits.set(path, to: value, loaded: chosen)
        }
        try save(edits, over: chosen)
        let copied = try load()
        #expect(copied.appearance().light.colorSchemeID == "scribe_personal_light")
        #expect(copied.appearance().dark?.colorSchemeID == "scribe_personal_dark")
        #expect(copied.scribe.string(at: "themes/scribe_personal_light/name") == "我的浅色 · \(Self.names[id]!)")
        #expect(copied.diagnostics.isEmpty)
        #expect(withoutID(copied.appearance().light) == withoutID(chosen.appearance().light))
        #expect(try withoutID(#require(copied.appearance().dark)) == withoutID(#require(chosen.appearance().dark)))
        #expect(copied.scribe.node(at: "themes/\(id)") == scribe.node(at: "themes/\(id)"))
        #expect(!engine.isRunning)
    }

    struct Patch: CustomTestStringConvertible, Sendable {
        var yaml: String
        var theme: String
        var background: String
        var ids: [String]

        init(_ yaml: String, choosing theme: String, background: String, ids: [String]) {
            (self.yaml, self.theme, self.background, self.ids) = (yaml, theme, background, ids)
        }

        var testDescription: String { yaml }
    }

    /// A shared directory with Scribe's configs and an empty user directory.
    private struct Directories {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "scribe-shipped-themes-\(UUID().uuidString)", directoryHint: .isDirectory)
        var shared: URL { root.appending(path: "shared", directoryHint: .isDirectory) }
        var user: URL { root.appending(path: "user", directoryHint: .isDirectory) }

        init() throws {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: shared, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
            try fileManager.copyItem(at: ConfigFixtures.squirrelYAML, to: shared.appending(path: "squirrel.yaml"))
            try fileManager.copyItem(at: ConfigFixtures.scribeYAML, to: shared.appending(path: "scribe.yaml"))
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func read(_ file: URL) throws -> ConfigNode {
        let text = try ConfigFixtures.text(file)
        return try #require(LibrimeEngine.shared.withConfig(.yaml(text)) { ConfigNode(snapshotOf: $0) } ?? nil)
    }

    /// scribe.yaml as librime deploys it.
    private func deploy(_ directories: Directories) throws -> ConfigNode {
        engine.start(RimeConfiguration(
            sharedDataDirectory: directories.shared,
            userDataDirectory: directories.user,
            minimumLogLevel: 2,
            appName: "rime.scribe-config-tests"
        ))
        defer { engine.stop() }
        #expect(engine.deployConfigFile("scribe.yaml", versionKey: "config_version"))
        return try #require(engine.withConfig(.deployed("scribe")) { ConfigNode(snapshotOf: $0) } ?? nil)
    }

    private static func leaves(of node: ConfigNode, at path: String) -> [String] {
        guard case .map(let map) = node else { return [path] }
        return map.flatMap { leaves(of: $0.value, at: "\(path)/\($0.key)") }
    }
}
