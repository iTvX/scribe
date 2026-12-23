import Foundation
import RimeKit
import Testing

@testable import ScribeConfig

struct AppearanceEditorTests {
    static let fontSize = "appearance/font/size"
    /// Two presets that set their own font size, and one that does not.
    static let squirrel: ConfigNode = [
        "style": ["color_scheme": "light", "color_scheme_dark": "dark", "font_point": "16", "line_spacing": "5"],
        "preset_color_schemes": [
            "light": ["name": "浅色／Light", "back_color": "0xeeeeee", "font_point": "18", "candidate_list_layout": "linear"],
            "dark": ["name": "深色／Dark", "back_color": "0x222222", "font_point": "20", "candidate_list_layout": "stacked"],
            "plain": ["name": "素", "back_color": "0xffffff"],
        ],
    ]

    static func editor(_ scribe: ConfigNode = [:], schemaStyle: ConfigNode? = nil, entries: [String: ConfigNode] = [:],
                       squirrel: ConfigNode = squirrel) -> AppearanceEditor {
        AppearanceEditor(settings: AppearanceSettings(
            squirrel: squirrel, scribe: entries.keys.sorted().reduce(scribe) { $0.setting($1, to: entries[$1]!) },
            schemaStyle: schemaStyle, customKeys: entries.keys.sorted(), customEntries: entries))
    }

    /// The editor after a save and a reload.
    static func saved(_ editor: AppearanceEditor, squirrel: ConfigNode = squirrel) -> AppearanceEditor {
        let (changes, _) = editor.changesToSave
        var entries = editor.settings.customEntries
        for change in changes {
            switch change {
            case .set(let key, let value):
                entries = entries.filter { !$0.key.hasPrefix(key + "/") }
                entries[key] = value
            case .remove(let key): entries.removeValue(forKey: key)
            }
        }
        return self.editor(schemaStyle: editor.settings.schemaStyle, entries: entries, squirrel: squirrel)
    }

    /// The editor in the window that an update opens again.
    static func reopened(_ editor: AppearanceEditor) -> AppearanceEditor {
        AppearanceEditor(settings: editor.settings, edits: editor.edits)
    }

    private func expectSame(_ a: AppearanceEditor, _ b: AppearanceEditor, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(a.edits == b.edits, sourceLocation: sourceLocation)
        #expect(a.newCopies == b.newCopies, sourceLocation: sourceLocation)
        #expect(a.appearance == b.appearance, sourceLocation: sourceLocation)
        #expect(a.themes == b.themes, sourceLocation: sourceLocation)
    }

    @Test func editingWhatTheThemesSetMakesCopiesThatOnlyDifferInTheEdit() throws {
        var editor = Self.editor()
        let before = editor.appearance
        #expect(editor.row(Self.fontSize) == .init(value: "18", darkValue: "20", isEdited: false, canReset: false, copiesFirst: ["浅色", "深色"]))
        editor.set(Self.fontSize, to: "25")
        var expected = before
        expected.light.colorSchemeID = "light_custom"
        expected.dark?.colorSchemeID = "dark_custom"
        for look in [\Appearance.light, \Appearance.dark!] {
            expected[keyPath: look].candidateFont.pointSize = 25
            expected[keyPath: look].labelFont.pointSize = 25
            expected[keyPath: look].commentFont.pointSize = 25
            expected[keyPath: look].preeditFont.pointSize = 25
        }
        #expect(editor.appearance == expected)
        #expect(editor.newCopies?.originals == ["浅色", "深色"])
        #expect(editor.themes.filter(\.isCopy) == [
            ThemeInfo(id: "dark_custom", name: "深色（自定义）", author: nil, hasDark: false, origin: .scribe, isCopy: true, copiedFrom: "dark"),
            ThemeInfo(id: "light_custom", name: "浅色（自定义）", author: nil, hasDark: false, origin: .scribe, isCopy: true, copiedFrom: "light"),
        ])
        #expect(editor.row(Self.fontSize) == .init(value: "25", isEdited: true, canReset: true, copiesFirst: []))
        #expect(!editor.row("appearance/layout").isEdited)
        // Only copies and the selection are written: the originals stay.
        #expect(editor.edits.changes.map(\.key) == ["appearance/dark_theme", "appearance/theme", "themes/dark_custom", "themes/light_custom"])
        #expect(Self.saved(editor).appearance == expected)
    }

    @Test func keysTheThemesLeaveOutStayGeneral() {
        var editor = Self.editor()
        editor.set("appearance/line_spacing", to: "9")
        editor.set("appearance/status_message", to: "short")
        #expect(editor.edits.changes == [.set("appearance/line_spacing", "9"), .set("appearance/status_message", "short")])
        #expect(editor.newCopies == nil)
        #expect(editor.appearance.light.lineSpacing == 9)
        #expect(editor.appearance.dark?.lineSpacing == 9)
    }

    @Test func aLookWithoutAnOwnThemeAndOneWithItBothGetTheEdit() {
        for scribe in [["appearance": ["theme": "native"]], ["appearance": ["theme": "light", "dark_theme": "native"]]] as [ConfigNode] {
            var editor = Self.editor(scribe)
            editor.set(Self.fontSize, to: "28")
            #expect(editor.appearance.light.candidateFont.pointSize == 28)
            #expect(editor.appearance.dark?.candidateFont.pointSize == 28)
            #expect(editor.appearance.light.isNative || editor.appearance.dark?.isNative == true)
            #expect(editor.newCopies?.originals.count == 1)
            editor.reset(Self.fontSize)
            #expect(editor.edits.isEmpty)
        }
    }

    @Test func undoGoesBackToBeforeTheCopies() {
        var editor = Self.editor()
        editor.set("appearance/line_spacing", to: "9")
        let before = editor
        editor.set(Self.fontSize, to: "25")
        editor.set("appearance/layout", to: "stacked")
        // Not a matter of the theme, so it stays.
        editor.set("appearance/status_message", to: "short")
        editor.undoCopies()
        #expect(editor.newCopies == nil)
        #expect(editor.themes == before.themes)
        #expect(editor.edits.changes == [.set("appearance/line_spacing", "9"), .set("appearance/status_message", "short")])
        editor.reset("appearance/status_message")
        expectSame(editor, before)
    }

    @Test func typingTheValueBackIsNoEdit() {
        var editor = Self.editor()
        let before = editor
        // In copies: both have to be at their own value again, so by reset here.
        editor.set(Self.fontSize, to: "25")
        editor.reset(Self.fontSize)
        expectSame(editor, before)
        editor.selectDarkTheme("light")
        let same = editor
        editor.set(Self.fontSize, to: "25")
        #expect(editor.edits != same.edits)
        editor.set(Self.fontSize, to: "18.0")
        #expect(editor.edits == same.edits)
        #expect(editor.newCopies == nil)
        // A general value that nothing sets, and one that squirrel.yaml does.
        editor.set("appearance/corner_radius", to: "3")
        editor.set("appearance/corner_radius", to: "0")
        editor.set("appearance/line_spacing", to: "6")
        editor.set("appearance/line_spacing", to: "5")
        #expect(editor.edits == same.edits)
        // In a saved copy.
        editor.set(Self.fontSize, to: "25")
        editor = Self.saved(editor)
        #expect(editor.edits.isEmpty)
        editor.set("appearance/corner_radius", to: "3")
        editor.set(Self.fontSize, to: "26")
        #expect(!editor.edits.isEmpty)
        editor.set(Self.fontSize, to: "25")
        editor.set("appearance/corner_radius", to: "0")
        #expect(editor.edits.isEmpty)
    }

    /// Another window that takes over the edits knows which copies are new.
    @Test func copiesOfAnEarlierWindowGoWithTheirEditToo() {
        let before = Self.editor()
        var editor = before
        editor.set(Self.fontSize, to: "25")
        var next = AppearanceEditor(settings: before.settings, edits: editor.edits)
        #expect(next.appearance == editor.appearance)
        next.reset(Self.fontSize)
        expectSame(next, before)
        // A saved copy stays: only the user deletes it.
        next = Self.saved(editor)
        next.reset(Self.fontSize)
        #expect(next.themes.filter(\.isCopy).count == 2)
        #expect(next.lightThemeID == editor.lightThemeID)
    }

    /// A key the themes leave out, edited before another edit made the copies.
    @Test func anEditFromBeforeTheCopiesCanStillBeTakenBack() {
        let path = "appearance/line_spacing"
        var editor = Self.editor()
        editor.set(path, to: "9")
        let edited = editor.row(path)
        editor.set(Self.fontSize, to: "25")
        #expect(editor.row(path) == edited)
        var copies = editor
        copies.reset(path)
        #expect(copies.row(path) == Self.editor().row(path))
        #expect(copies.edits.pending[path] == nil)
        copies = editor
        copies.set(path, to: "5")
        #expect(copies.row(path) == Self.editor().row(path))
        #expect(copies.edits.pending[path] == nil)
        copies = editor
        copies.set(path, to: "11")
        #expect(copies.appearance.light.lineSpacing == 11)
        #expect(copies.appearance.dark?.lineSpacing == 11)
        copies.reset(Self.fontSize)
        copies.reset(path)
        expectSame(copies, Self.editor())
        // Where the schema sets the key, only the copy can show it.
        editor = Self.editor(schemaStyle: ["line_spacing": "7"])
        editor.set(Self.fontSize, to: "25")
        editor.set(path, to: "9")
        #expect(editor.appearance.light.lineSpacing == 9)
    }

    /// The light theme is copied for one key and the dark one later for another.
    @Test func copiesMadeOneAfterTheOtherGoWithTheirOwnEdit() {
        let squirrel: ConfigNode = [
            "style": ["color_scheme": "a", "color_scheme_dark": "b"],
            "preset_color_schemes": [
                "a": ["name": "甲", "back_color": "0xffffff", "corner_radius": "3"], "b": ["name": "乙", "back_color": "0x000000", "font_point": "20"],
            ],
        ]
        let before = AppearanceEditor(settings: AppearanceSettings(squirrel: squirrel, scribe: [:]))
        for first in ["appearance/corner_radius", Self.fontSize] {
            var editor = before
            editor.set("appearance/corner_radius", to: "9")
            editor.set(Self.fontSize, to: "30")
            #expect(editor.newCopies?.originals == ["乙"])
            #expect(editor.themes.filter(\.isCopy).count == 2)
            let second = first == Self.fontSize ? "appearance/corner_radius" : Self.fontSize
            editor.reset(first)
            // Each theme only has the edit of what it sets.
            #expect(editor.themes.filter(\.isCopy).map(\.copiedFrom) == (first == Self.fontSize ? ["a"] : ["b"]))
            #expect(!editor.row(first).isEdited)
            #expect(editor.row(second).isEdited)
            editor.reset(second)
            expectSame(editor, before)
        }
        // The other way round and back: only the dark theme differs in the end.
        var editor = Self.editor()
        editor.set("appearance/layout", to: "stacked")
        editor.set("appearance/layout", to: "linear")
        #expect(editor.lightThemeID == "light")
        #expect(editor.themes.filter(\.isCopy).map(\.copiedFrom) == ["dark"])
        #expect(editor.appearance.dark?.layout == .linear)
    }

    @Test func aPendingGeneralEditMovesIntoTheCopy() {
        var editor = Self.editor(["appearance": ["theme": "plain", "dark_theme": "plain"]])
        editor.set(Self.fontSize, to: "30")
        editor.selectTheme("light")
        #expect(editor.appearance.light.candidateFont.pointSize == 18)
        #expect(!editor.row(Self.fontSize).isEdited)
        let before = editor.edits
        editor.set(Self.fontSize, to: "31")
        #expect(editor.edits.pending[Self.fontSize] == nil)
        #expect(editor.appearance.light.candidateFont.pointSize == 31)
        editor.set(Self.fontSize, to: "18")
        #expect(editor.edits == before)
    }

    @Test func aThemeThatShowsTheValueAlreadyIsNotCopied() {
        var editor = Self.editor()
        editor.set(Self.fontSize, to: "20")
        #expect(editor.newCopies?.originals == ["浅色"])
        #expect(editor.appearance.light.candidateFont.pointSize == 20)
        #expect(editor.appearance.dark?.colorSchemeID == "dark")
    }

    @Test func namesAndIDsAreUnused() {
        var editor = Self.editor(["themes": [
            "light_custom": ["light": ["background": "#FFFFFF"]], "mine": ["name": "浅色（自定义）", "light": ["background": "#FFFFFF"]],
        ]])
        editor.set(Self.fontSize, to: "25")
        let copy = editor.themes.first { $0.copiedFrom == "light" }
        #expect(copy?.id == "light_custom_2")
        #expect(copy?.name == "浅色（自定义 2）")
        let themes = [("wechat_light", "微信／WeChat Light"), ("wechat_dark", "微信／WeChat Dark"), ("mac_custom", "暗夜／Mac"), ("微信", nil)].map {
            ThemeInfo(id: $0, name: $1, author: nil, hasDark: false, origin: .squirrel)
        }
        #expect(ThemeCopy.identity(for: themes[0], among: themes) == ("wechat_light_custom", "微信／WeChat Light（自定义）"))
        #expect(ThemeCopy.identity(for: themes[2], among: themes) == ("mac_custom_2", "暗夜（自定义）"))
        #expect(ThemeCopy.identity(for: themes[3], among: themes) == ("theme_custom", "微信（自定义）"))
    }

    /// A Scribe theme with both palettes, one of which has a style of its own.
    static let wechat: ConfigNode = [
        "name": "微信键盘", "style": ["font": ["size": "16"], "corner_radius": "5"],
        "light": ["background": "#FFFFFF"], "dark": ["background": "#000000", "style": ["font": ["size": "17"]]],
    ]

    @Test func aThemeWithBothPalettesGetsOneCopy() {
        var editor = Self.editor(entries: ["themes/wechat": Self.wechat, "appearance/theme": "wechat"])
        let before = editor.edits
        #expect(editor.darkThemeID == nil)
        editor.set(Self.fontSize, to: "24")
        #expect(editor.edits.changes.map(\.key) == ["appearance/theme", "themes/wechat_custom"])
        #expect(editor.appearance.light.candidateFont.pointSize == 24)
        #expect(editor.appearance.dark?.candidateFont.pointSize == 24)
        #expect(editor.appearance.dark?.colorSchemeID == "wechat_custom:dark")
        editor = Self.saved(editor)
        #expect(editor.row(Self.fontSize).canReset)
        editor.reset(Self.fontSize)
        #expect(editor.row(Self.fontSize).value == "16")
        #expect(editor.row(Self.fontSize).darkValue == "17")
        #expect(!editor.row(Self.fontSize).canReset)
        // Native instead, then back to the original by deleting the copy.
        editor.deleteCopy("wechat_custom")
        #expect(editor.edits.changes == [.set("appearance/theme", "wechat"), .remove("themes/wechat_custom")])
        #expect(before.isEmpty)
    }

    /// "wechat:dark" is how a dark palette can be the theme for light mode.
    @Test func aDarkPaletteChosenByItselfGetsACopyToo() {
        for dark in [nil, "wechat", "wechat:dark", "plain"] {
            var entries: [String: ConfigNode] = ["themes/wechat": Self.wechat, "appearance/theme": "wechat:dark"]
            entries["appearance/dark_theme"] = dark.map { .scalar($0) }
            var editor = Self.editor(entries: entries)
            let before = editor.appearance
            #expect(editor.row(Self.fontSize).copiesFirst.first == "微信键盘")
            editor.set(Self.fontSize, to: "24")
            #expect(editor.newCopies?.originals.first == "微信键盘")
            #expect(editor.appearance.light.candidateFont.pointSize == 24)
            #expect(editor.appearance.dark?.candidateFont.pointSize == 24)
            #expect(editor.appearance.light.colors == before.light.colors)
            #expect(editor.appearance.dark?.colors == before.dark?.colors)
            editor = Self.saved(editor)
            #expect(editor.appearance.light.candidateFont.pointSize == 24)
            #expect(editor.canDeleteCopy(editor.lightThemeID))
            var reset = editor
            reset.reset(Self.fontSize)
            #expect(reset.row(Self.fontSize).value == "17")
            for copy in editor.themes where copy.isCopy { editor.deleteCopy(copy.id) }
            #expect(editor.appearance.light == before.light)
            // The general size stays, for the theme that sets none.
            if dark != "plain" { #expect(editor.appearance.dark == before.dark) }
        }
    }

    /// What neither a copy nor its original sets is a general setting, for
    /// other themes too, whether it was edited before the copy was made or after.
    @Test func whatACopyLeavesOutStaysGeneral() {
        let path = "appearance/line_spacing"
        var before = Self.editor()
        before.set(path, to: "9")
        before.set(Self.fontSize, to: "25")
        var after = Self.editor()
        after.set(Self.fontSize, to: "25")
        after.set(path, to: "9")
        #expect(before.edits == after.edits)
        for var editor in [before, Self.saved(before), Self.saved(after)] {
            #expect(editor.row(path).value == "9")
            #expect(editor.row(path).canReset)
            #expect(editor.themes.filter(\.isCopy).allSatisfy { editor.gallery.appearance(of: $0.id).light.lineSpacing == 9 })
            #expect(editor.gallery.appearance(of: "plain").light.lineSpacing == 9)
            editor.reset(path)
            #expect(editor.row(path).value == "5")
            #expect(!editor.row(path).canReset)
        }
        // A value that an older version wrote into the copy stays there.
        var older = Self.saved(after)
        let copy = older.lightThemeID
        older = Self.editor(entries: older.settings.customEntries.merging(
            ["themes/\(copy)": older.settings.scribe.node(at: "themes/\(copy)")!.setting("style/line_spacing", to: "3")]) { $1 })
        #expect(older.row(path).value == "3")
        older.set(path, to: "4")
        #expect(older.appearance.light.lineSpacing == 4)
        #expect(older.appearance.dark?.lineSpacing == 4)
        older.reset(path)
        #expect(older.appearance.light.lineSpacing == 5)
        #expect(!older.row(path).canReset)
    }

    @Test func resetInACopyIsTheOriginalsValueOrTheGeneralOne() {
        var editor = Self.editor()
        editor.set(Self.fontSize, to: "25")
        editor.set("appearance/line_spacing", to: "11")
        editor = Self.saved(editor)
        editor.reset("appearance/line_spacing")
        #expect(editor.appearance.light.lineSpacing == 5)
        #expect(!editor.row("appearance/line_spacing").canReset)
        editor.reset(Self.fontSize)
        #expect(editor.appearance.light.candidateFont.pointSize == 18)
        #expect(editor.appearance.dark?.candidateFont.pointSize == 20)
        #expect(Self.saved(editor).appearance == editor.appearance)
    }

    @Test func removingAnEntryUncoversTheWiderOne() {
        var editor = Self.editor(entries: ["appearance": ["theme": "plain", "corner_radius": "4"], "appearance/corner_radius": "8"])
        editor.reset("appearance/corner_radius")
        #expect(editor.appearance.light.cornerRadius == 4)
        #expect(Self.saved(editor).appearance == editor.appearance)
    }

    @Test func deletingACopyReturnsToItsOriginal() {
        var editor = Self.editor()
        editor.set(Self.fontSize, to: "25")
        // Not saved yet: nothing remains.
        var unsaved = editor
        unsaved.deleteCopy("light_custom")
        #expect(unsaved.lightThemeID == "light")
        #expect(unsaved.darkThemeID == "dark_custom")
        unsaved.deleteCopy("dark_custom")
        #expect(unsaved.edits.isEmpty)

        editor = Self.saved(editor)
        #expect(editor.canDeleteCopy("light_custom"))
        #expect(!editor.canDeleteCopy("light"))
        editor.deleteCopy("light_custom")
        editor.deleteCopy("dark_custom")
        #expect(editor.themes.allSatisfy { !$0.isCopy })
        #expect(editor.appearance == Self.editor().appearance)
        editor = Self.saved(editor)
        #expect(editor.settings.customKeys.isEmpty)
    }

    @Test func copiesFromOlderVersionsWorkAndCanBeDeleted() throws {
        func copy(_ name: String, _ size: String) -> ConfigNode {
            ["name": .scalar(name), "settings_customized": "true", "style": ["font": ["size": .scalar(size)]], "light": ["background": "#EEEEEE"]]
        }
        var editor = Self.editor(entries: [
            "themes/wechat": Self.wechat,
            "themes/scribe_personal_light": copy("我的浅色 · 浅色／Light", "18"),
            "themes/scribe_personal_light/style/font/size": "26",
            "themes/scribe_personal_dark": copy("我的深色 · 微信键盘", "26"),
            "themes/scribe_personal_light_2": copy("我的浅色 · 不在了", "19"),
            "appearance/theme": "scribe_personal_light", "appearance/dark_theme": "scribe_personal_dark",
        ])
        #expect(editor.themes.filter(\.isCopy).map(\.copiedFrom) == ["wechat", "light", nil])
        let opened = editor
        editor.set(Self.fontSize, to: "27")
        #expect(editor.newCopies == nil)
        #expect(Self.saved(editor).appearance == editor.appearance)
        #expect(editor.appearance.light.candidateFont.pointSize == 27)
        editor.reset(Self.fontSize)
        #expect(editor.row(Self.fontSize).value == "18")
        // The dark palette's own value in the theme it was made from.
        #expect(editor.row(Self.fontSize).darkValue == "17")

        editor = opened
        editor.deleteCopy("scribe_personal_dark")
        #expect(editor.appearance.dark?.colorSchemeID == "wechat:dark")
        editor.deleteCopy("scribe_personal_light")
        #expect(editor.appearance.light.colorSchemeID == "light")
        editor = Self.saved(editor)
        #expect(editor.settings.customKeys == ["appearance/dark_theme", "themes/scribe_personal_light_2", "themes/wechat"])
        // One whose original is gone: Squirrel's theme.
        editor.selectTheme("scribe_personal_light_2")
        editor = Self.saved(editor)
        editor.deleteCopy("scribe_personal_light_2")
        #expect(editor.lightThemeID == "light")
    }

    @Test func darkModeFollowsTheLightThemeAlsoAgainstSquirrelsDarkTheme() {
        var editor = Self.editor(entries: ["themes/wechat": Self.wechat])
        #expect(editor.darkThemeID == "dark")
        editor.selectDarkTheme(nil)
        #expect(editor.darkThemeID == nil)
        #expect(editor.appearance.dark?.colorSchemeID == "light")
        editor.selectTheme("plain")
        #expect(editor.appearance.dark?.colorSchemeID == "plain")
        editor = Self.saved(editor)
        #expect(editor.darkThemeID == nil)
        #expect(editor.appearance.dark?.colorSchemeID == "plain")
        editor.selectTheme("light")
        #expect(editor.darkThemeID == nil)
        #expect(editor.appearance.dark?.colorSchemeID == "light")
        #expect(!editor.row("appearance/dark_theme").isEdited)
        // Its own dark palette shows either way, but only `dark_theme` says
        // that the next theme is for dark mode too.
        editor.selectTheme("wechat")
        #expect(editor.appearance.dark?.colorSchemeID == "wechat:dark")
        editor = Self.saved(editor)
        #expect(editor.settings.customKeys == ["appearance/dark_theme", "appearance/theme", "themes/wechat"])
        editor.selectTheme("native")
        #expect(editor.appearance.dark?.isNative == true)
        // A copy keeps following, and another dark theme ends it.
        editor.selectTheme("light")
        editor.set(Self.fontSize, to: "25")
        #expect(editor.darkThemeID == nil)
        #expect(editor.appearance.dark?.candidateFont.pointSize == 25)
        editor.selectDarkTheme("dark")
        editor.selectTheme("plain")
        #expect(editor.darkThemeID == "dark")
        editor.reset("appearance/dark_theme")
        #expect(editor.darkThemeID == "dark")
    }

    @Test func tryingTheDarkThemeAsTheLightOneDoesNotMakeItFollow() {
        var editor = Self.editor()
        editor.selectTheme("dark")
        #expect(editor.darkThemeID == "dark")
        for var editor in [editor, Self.saved(editor), Self.reopened(editor)] {
            #expect(editor.darkThemeID == "dark")
            editor.selectTheme("plain")
            #expect(editor.appearance.dark?.colorSchemeID == "dark")
        }
    }

    /// A theme with its own dark palette takes both looks over. That is no
    /// wish for dark mode to have whatever theme comes next.
    @Test func leavingAThemeWithBothPalettesBringsTheOldDarkThemeBack() {
        let original = Self.editor(entries: ["themes/wechat": Self.wechat])
        var chosen = original
        chosen.selectTheme("wechat")
        for editor in [chosen, Self.saved(chosen), Self.reopened(chosen)] {
            #expect(editor.darkThemeID == nil)
            #expect(editor.appearance.dark?.colorSchemeID == "wechat:dark")
            var back = editor
            back.selectTheme("light")
            #expect(back.appearance == original.appearance)
            #expect(back.darkThemeID == "dark")
            #expect(Self.saved(back).appearance == original.appearance)
            back = editor
            back.reset("appearance/theme")
            #expect(back.appearance == original.appearance)
            #expect(Self.saved(back).settings.customKeys == ["themes/wechat"])
        }
        // Another dark theme and back is no edit, but 跟随浅色主题 was chosen.
        chosen = Self.saved(chosen)
        chosen.selectDarkTheme("plain")
        chosen.selectDarkTheme(nil)
        #expect(chosen.edits.isEmpty)
        chosen.selectTheme("light")
        #expect(chosen.darkThemeID == nil)
        #expect(chosen.appearance.dark?.colorSchemeID == "light")
        // Instead of a saved dark theme it is an edit, and stays chosen.
        chosen.selectTheme("wechat")
        chosen.selectDarkTheme("plain")
        chosen = Self.saved(chosen)
        chosen.selectDarkTheme(nil)
        #expect(chosen.appearance.dark?.colorSchemeID == "wechat:dark")
        chosen = Self.saved(chosen)
        #expect(chosen.edits.isEmpty)
        chosen.selectTheme("light")
        #expect(chosen.appearance.dark?.colorSchemeID == "light")
    }

    /// Its copy has the dark palette too, and goes back to the theme alone.
    @Test func deletingACopyOfAThemeWithBothPalettesDoesNotMakeDarkModeFollow() {
        let original = Self.editor(entries: ["themes/wechat": Self.wechat])
        var editor = original
        editor.selectTheme("wechat")
        editor = Self.saved(editor)
        let theme = editor
        editor.set(Self.fontSize, to: "25")
        editor = Self.saved(editor)
        editor.deleteCopy(editor.lightThemeID)
        #expect(editor.appearance == theme.appearance)
        #expect(Self.saved(editor).settings.customKeys == ["appearance/theme", "themes/wechat"])
        editor.selectTheme("light")
        #expect(editor.appearance == original.appearance)
    }

    /// In the gallery for dark mode the light theme is a theme like the others.
    @Test func theLightThemeCanBeChosenForDarkModeToo() {
        // Without a dark theme in squirrel.yaml, and with the same one there.
        for style in [["color_scheme": "light"], ["color_scheme": "light", "color_scheme_dark": "light"]] as [ConfigNode] {
            let squirrel = Self.squirrel.setting("style", to: style)
            func open(_ entries: [String: ConfigNode]) -> AppearanceEditor {
                AppearanceEditor(settings: AppearanceSettings(
                    squirrel: squirrel, scribe: entries.keys.sorted().reduce([:]) { $0.setting($1, to: entries[$1]!) },
                    schemaStyle: nil, customKeys: entries.keys.sorted(), customEntries: entries))
            }
            var editor = open([:])
            #expect(editor.darkThemeID == nil)
            editor.selectDarkTheme("light")
            #expect(editor.darkThemeID == "light")
            #expect(editor.row("appearance/dark_theme").isEdited)
            #expect(editor.edits.changes == [.set("appearance/dark_theme", "light")])
            // An earlier window's edits, and the saved file, say the same.
            #expect(AppearanceEditor(settings: editor.settings, edits: editor.edits).darkThemeID == "light")
            editor = open(["appearance/dark_theme": "light"])
            #expect(editor.darkThemeID == "light" && editor.edits.isEmpty)
            editor.selectDarkTheme("light")
            #expect(editor.edits.isEmpty)
            // It stays when the light theme changes, and a copy is one for both.
            editor.selectTheme("plain")
            #expect(editor.darkThemeID == "light" && editor.appearance.dark?.colorSchemeID == "light")
            editor.selectTheme("light")
            editor.set(Self.fontSize, to: "25")
            #expect(editor.lightThemeID == "light_custom" && editor.darkThemeID == "light_custom")
            // Without the copy its original is the one for both. In a file this
            // is only clear where squirrel.yaml has no dark theme.
            var copied = [editor]
            if style.string(at: "color_scheme_dark") == nil { copied.append(open(editor.edits.pending.compactMapValues(\.self))) }
            for var editor in copied {
                editor.deleteCopy("light_custom")
                #expect(editor.lightThemeID == "light" && editor.darkThemeID == "light")
            }
            editor.reset(Self.fontSize)
            #expect(editor.edits.isEmpty && editor.darkThemeID == "light")
            // Following is still there to choose.
            editor.selectDarkTheme(nil)
            #expect(editor.darkThemeID == nil && editor.row("appearance/dark_theme").isEdited)
            #expect(editor.edits.changes == [.remove("appearance/dark_theme")])
            editor.selectTheme("plain")
            #expect(editor.darkThemeID == nil && editor.appearance.dark.map { $0.colorSchemeID == "plain" } != false)
        }
        // A theme with a dark palette of its own.
        for squirrel in [Self.squirrel, Self.squirrel.setting("style", to: ["color_scheme": "light"])] {
            var editor = Self.editor(entries: ["themes/wechat": Self.wechat, "appearance/theme": "wechat"], squirrel: squirrel)
            #expect(editor.darkThemeID == nil)
            let look = editor.appearance
            editor.selectDarkTheme("wechat")
            #expect(editor.darkThemeID == "wechat" && editor.appearance == look)
            var other = editor
            other.selectTheme("plain")
            #expect(other.darkThemeID == "wechat" && other.appearance.dark == look.dark)
            // Saved, it is the same as following where squirrel.yaml has another dark theme.
            editor = Self.saved(editor, squirrel: squirrel)
            #expect(editor.darkThemeID == (squirrel == Self.squirrel ? nil : "wechat") && editor.appearance == look)
        }
    }

    /// Chosen, a theme stays the dark one, and followed, the light theme is
    /// the dark one, whatever else was done, saved or opened again before.
    @Test(arguments: 1...10) func darkModeHasTheThemeChosenForIt(seed: UInt64) {
        let ids = ["light", "dark", "plain", "wechat", "native"]
        let styles: [ConfigNode] = [
            ["color_scheme": "light"], ["color_scheme": "light", "color_scheme_dark": "light"],
            ["color_scheme": "light", "color_scheme_dark": "dark"], ["color_scheme": "light", "color_scheme_dark": "plain"],
        ]
        var random = Seeded(state: seed)
        for style in styles {
            let squirrel = Self.squirrel.setting("style", to: style)
            let hasSquirrelDark = style.string(at: "color_scheme_dark") != nil
            var editor = Self.editor(entries: ["themes/wechat": Self.wechat], squirrel: squirrel)
            // What the user wants: a theme, "" to follow, nil for what the file had.
            var wish: String?
            var steps: [String] = []
            for _ in 0..<40 {
                let id = ids.randomElement(using: &random)!
                switch Int.random(in: 0..<9, using: &random) {
                case 0...2:
                    editor.selectTheme(id)
                    steps.append("light \(id)")
                case 3, 4:
                    editor.selectDarkTheme(id)
                    wish = id
                    steps.append("dark \(id)")
                case 5:
                    editor.selectDarkTheme(nil)
                    wish = ""
                    steps.append("follow")
                case 6:
                    let before = (editor.appearance, editor.darkThemeID)
                    editor.set(Self.fontSize, to: "33")
                    #expect(editor.appearance.light.candidateFont.pointSize == 33, "\(style) \(steps)")
                    if editor.newCopies != nil, Bool.random(using: &random) { editor.undoCopies() } else { editor.reset(Self.fontSize) }
                    #expect(editor.appearance == before.0 && editor.darkThemeID == before.1, "\(style) \(steps)")
                    steps.append("copy and undo")
                default:
                    let isSave = Bool.random(using: &random)
                    let (look, dark) = (editor.appearance, editor.darkThemeID)
                    editor = isSave ? Self.saved(editor, squirrel: squirrel) : Self.reopened(editor)
                    steps.append(isSave ? "save" : "open again")
                    #expect(editor.appearance == look, "\(style) \(steps)")
                    if hasSquirrelDark, dark == nil || dark == editor.lightThemeID {
                        // The file may say the same for both, and it looks the same.
                        #expect([nil, editor.lightThemeID].contains(editor.darkThemeID), "\(style) \(steps)")
                        wish = wish == nil ? nil : editor.darkThemeID ?? ""
                    } else {
                        #expect(editor.darkThemeID == dark, "\(style) \(steps)")
                    }
                    // Not named, it is squirrel.yaml's own dark theme again.
                    let file = editor.settings.scribe(with: editor.edits.pending)
                    if hasSquirrelDark, file.string(at: "appearance/dark_theme") == nil { wish = nil }
                }
                guard let wish else { continue }
                #expect(editor.darkThemeID == (wish.isEmpty ? nil : wish), "\(style) \(steps)")
                if wish.isEmpty, let dark = editor.appearance.dark {
                    #expect([editor.lightThemeID, "\(editor.lightThemeID):dark"].contains(dark.colorSchemeID ?? "native"), "\(style) \(steps)")
                }
            }
        }
    }

    @Test func whatTheSchemaDecidesIsLocked() {
        // It sets the key, which the theme does not.
        var editor = Self.editor(["appearance": ["theme": "plain", "dark_theme": "plain"]], schemaStyle: ["font_point": "22"])
        let before = editor
        #expect(editor.row(Self.fontSize).lock == .schemaSetsKey)
        #expect(editor.row(Self.fontSize).value == "22")
        #expect(editor.row("appearance/line_spacing").lock == nil)
        editor.set(Self.fontSize, to: "30")
        editor.reset(Self.fontSize)
        expectSame(editor, before)
        // The theme's own value beats the schema's, so its copy does too.
        editor.selectTheme("light")
        editor.selectDarkTheme(nil)
        #expect(editor.row(Self.fontSize).lock == nil)
        editor.set(Self.fontSize, to: "30")
        #expect(editor.appearance.light.candidateFont.pointSize == 30)
        #expect(editor.appearance.dark?.candidateFont.pointSize == 30)

        // It chooses the theme.
        editor = Self.editor(schemaStyle: ["color_scheme": "light"])
        #expect(editor.row("appearance/theme").lock == .schemaSetsKey)
        #expect(editor.row("appearance/dark_theme").lock == nil)
        #expect(editor.row(Self.fontSize).lock == .schemaChoosesTheme)
        #expect(editor.row("appearance/line_spacing").lock == nil)
        editor.selectTheme("plain")
        editor.set(Self.fontSize, to: "30")
        #expect(editor.edits.isEmpty)
        editor.set("appearance/line_spacing", to: "7")
        #expect(editor.appearance.light.lineSpacing == 7)
    }

    @Test func copiesThatWereOnlyTriedAreNotSaved() {
        var editor = Self.editor()
        editor.set(Self.fontSize, to: "25")
        editor.selectTheme("plain")
        let (changes, unused) = editor.changesToSave
        #expect(changes.map(\.key) == ["appearance/dark_theme", "appearance/theme", "themes/dark_custom"])
        #expect(unused == ["浅色（自定义）"])
        // A saved one stays when it is not selected, with its edits.
        editor = Self.saved(editor)
        editor.set(Self.fontSize, to: "26")
        editor.selectDarkTheme("plain")
        #expect(editor.changesToSave.changes.map(\.key).contains("themes/dark_custom"))
        #expect(editor.changesToSave.unusedCopies.isEmpty)
    }

    @Test func editsOfOlderVersionsAreAdopted() throws {
        let copy: ConfigNode = ["name": "我的浅色 · 浅色／Light", "settings_customized": "true", "style": ["font": ["size": "18"]]]
        let settings = Self.editor(entries: ["themes/scribe_personal_light": copy, "appearance/theme": "scribe_personal_light"]).settings
        var edits = AppearanceEdits()
        edits.stage("themes/scribe_personal_light/style/font/size", "26")
        edits.stage("themes/scribe_personal_light/style/corner_radius", "4")
        var editor = AppearanceEditor(settings: settings, edits: edits)
        editor.adoptOlderEdits()
        #expect(editor.edits.changes == [.set("themes/scribe_personal_light", copy.setting("style/font/size", to: "26").setting("style/corner_radius", to: "4"))])

        // An edit that could not show is applied now.
        edits = AppearanceEdits()
        edits.stage(Self.fontSize, "26")
        edits.stage("appearance/layout", "stacked")
        edits.stage("appearance/line_spacing", "9")
        editor = AppearanceEditor(settings: Self.editor().settings, edits: edits)
        editor.adoptOlderEdits()
        #expect(editor.appearance.light.candidateFont.pointSize == 26)
        #expect(editor.appearance.dark?.candidateFont.pointSize == 26)
        #expect(editor.appearance.light.layout == .stacked)
        #expect(editor.appearance.light.lineSpacing == 9)
        #expect(Set(editor.newCopies?.originals ?? []) == ["浅色", "深色"])
        #expect(!editor.edits.pending.keys.contains(Self.fontSize))
        editor.undoCopies()
        #expect(editor.themes.allSatisfy { !$0.isCopy })
    }

    /// In 0.2.8: a size that did nothing, 自定义外观, then another size that worked.
    @Test func whatACopyOfAnOlderVersionShowedIsNotReplacedByAnEarlierEdit() {
        var edits = AppearanceEdits()
        edits.stage(Self.fontSize, "30")
        for (name, original) in [("light", "浅色／Light"), ("dark", "深色／Dark")] {
            let id = "scribe_personal_\(name)"
            edits.stage("themes/\(id)", ["name": .scalar("我的配色 · \(original)"), "settings_customized": "true", "style": ["font": ["size": "18"], "corner_radius": "2"]])
            edits.stage(name == "light" ? "appearance/theme" : "appearance/dark_theme", .scalar(id))
            edits.stage("themes/\(id)/style/font/size", "26")
        }
        edits.stage("appearance/corner_radius", "5")
        var editor = AppearanceEditor(settings: Self.editor().settings, edits: edits)
        #expect(editor.appearance.light.candidateFont.pointSize == 26)
        editor.adoptOlderEdits()
        #expect(editor.row(Self.fontSize).value == "26")
        #expect(editor.row(Self.fontSize).darkValue == nil)
        #expect(!editor.edits.contains(Self.fontSize))
        // One without a later edit in the copies is applied, as elsewhere.
        #expect(editor.row("appearance/corner_radius").value == "5")
        #expect(Self.saved(editor).appearance == editor.appearance)
    }

    /// A schema may choose only the light theme. Dark mode then has the page's
    /// dark theme, which is not the light one shown.
    @Test func darkModeDoesNotFollowALightThemeOfTheSchema() {
        var editor = Self.editor(["appearance": ["theme": "light", "dark_theme": "light"]], schemaStyle: ["color_scheme": "plain"])
        #expect(editor.lightThemeID == "plain")
        #expect(editor.appearance.dark?.colorSchemeID == "light")
        #expect(editor.darkThemeID == "light")
        editor.selectDarkTheme("plain")
        #expect(editor.appearance.dark?.colorSchemeID == "plain")
        #expect(editor.darkThemeID == "plain")
        // Without a dark theme there is only the light look.
        editor = AppearanceEditor(settings: AppearanceSettings(
            squirrel: ["preset_color_schemes": ["plain": ["name": "素"]]], scribe: [:], schemaStyle: ["color_scheme": "plain"]))
        #expect(editor.appearance.dark == nil)
        #expect(editor.darkThemeID == nil)
    }

    @Test func galleryShowsEachThemeAsIfSelected() {
        var editor = Self.editor(["themes": ["wechat": Self.wechat]], schemaStyle: ["color_scheme": "plain", "line_spacing": "7"])
        let gallery = editor.gallery
        let light = gallery.appearance(of: "light")
        #expect(light.light.colorSchemeID == "light")
        #expect(light.dark?.colorSchemeID == "light")
        #expect(light.light.lineSpacing == 7)
        #expect(gallery.appearance(of: "wechat").dark?.colorSchemeID == "wechat:dark")
        #expect(gallery.appearance(of: "native").light.isNative)
        editor.selectDarkTheme("plain")
        #expect(editor.gallery == gallery)
        editor.set("appearance/corner_radius", to: "9")
        #expect(editor.gallery != gallery)
        #expect(editor.gallery.appearance(of: "light").light.cornerRadius == 9)
    }
}

private extension PatchChange {
    var key: String {
        switch self {
        case .set(let key, _), .remove(let key): key
        }
    }
}

/// A small generator with a seed, so a failure can be repeated.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension AppearanceSettingsTests {
    private static func fixture(_ custom: String?, in root: URL) throws -> (shared: URL, user: URL) {
        let (shared, user) = try makeDirectories(in: root)
        if let custom {
            if custom.hasPrefix("squirrel") { try FileManager.default.removeItem(at: user.appending(path: "squirrel.yaml")) }
            try FileManager.default.copyItem(
                at: ConfigFixtures.directory.appending(path: "max-sample/\(custom)"), to: user.appending(path: custom))
        }
        return (shared, user)
    }

    /// Whatever is done on the page, a save gives what it showed.
    @Test(arguments: [nil, "squirrel.custom.yaml", "scribe.custom.yaml"], [1, 2, 3])
    func whatIsShownIsWhatIsSaved(custom: String?, seed: UInt64) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "scribe-editor-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (shared, user) = try Self.fixture(custom, in: root)
        func load() throws -> AppearanceEditor {
            AppearanceEditor(settings: try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil))
        }
        var random = Seeded(state: seed)
        var editor = try load()
        let keys = ScribeKeyMap.appearanceKeys.keys.sorted()
        for _ in 0..<6 {
            for _ in 0..<8 {
                let theme = editor.themes.randomElement(using: &random)!
                let path = keys.randomElement(using: &random)!
                switch Int.random(in: 0..<12, using: &random) {
                case 0: editor.selectTheme(theme.id)
                case 1: editor.selectDarkTheme(Bool.random(using: &random) ? nil : theme.id)
                case 2: editor.reset(path)
                case 3: editor.undoCopies()
                case 4: editor.themes.filter(\.isCopy).randomElement(using: &random).map { editor.deleteCopy($0.id) }
                default:
                    let values: [ConfigNode] = switch path {
                    case "appearance/layout": ["linear", "stacked"]
                    case "appearance/orientation": ["horizontal", "vertical"]
                    case "appearance/status_message": ["long", "short", "mix"]
                    case "appearance/candidate_format": ["%c %@ ", "[candidate]"]
                    case "appearance/alpha": ["0.5", "1"]
                    case _ where path.hasSuffix("/face"): ["PingFangSC-Regular", ""]
                    case _ where ["true", "false"].contains(editor.row(path).value): ["true", "false"]
                    default: ["1", "0.5", "16", "24"]
                    }
                    let value = values.randomElement(using: &random)!
                    editor.set(path, to: value)
                    let key = try #require(ScribeKeyMap.appearanceKeys[path]).key
                    #expect(editor.appearance.light.shows(value, for: key), "\(path) \(value)")
                    #expect(editor.appearance.dark?.shows(value, for: key) != false, "\(path)")
                }
            }
            let (changes, _) = editor.changesToSave
            guard !changes.isEmpty else { continue }
            _ = try CustomPatchWriter(userDirectory: user, sharedDirectory: shared)
                .save("scribe", changes: changes, expectedOriginal: editor.settings.customText)
            let reloaded = try load()
            #expect(reloaded.appearance == editor.appearance)
            #expect(reloaded.lightThemeID == editor.lightThemeID)
            for key in keys {
                #expect(reloaded.row(key).canReset == editor.row(key).canReset, "\(key)")
            }
            editor = reloaded
        }
    }

    /// A key with a "/" is one librime cannot read, such as "font/size" in a
    /// theme written by hand. A copy leaves it out: a save checks every value.
    @Test func themesWithUnreadableKeysCanBeEditedAndSaved() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "scribe-editor-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (shared, user) = try Self.fixture(nil, in: root)
        func load() throws -> AppearanceEditor {
            AppearanceEditor(settings: try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil))
        }
        try Data("""
            patch:
              appearance/theme: mine
              themes/mine:
                name: 我的
                style: { corner_radius: 3, font/size: 20 }
                light: { background: "#FFFFFF" }
              themes/mine_custom_2:
                name: 改过的
                settings_customized: true
                style: { corner_radius: 4, font/size: 20 }

            """.utf8).write(to: user.appending(path: "scribe.custom.yaml"))
        for theme in ["mine", "mine_custom_2"] {
            var editor = try load()
            editor.selectTheme(theme)
            editor.set("appearance/corner_radius", to: "9")
            _ = try CustomPatchWriter(userDirectory: user, sharedDirectory: shared)
                .save("scribe", changes: editor.changesToSave.changes, expectedOriginal: editor.settings.customText)
            let reloaded = try load()
            #expect(reloaded.appearance == editor.appearance)
            #expect(reloaded.appearance.light.cornerRadius == 9)
        }
    }

    /// A copy looks like its original, whichever of rime-ice's themes that is.
    @Test func copiesLookLikeTheirOriginals() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "scribe-editor-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let (shared, user) = try Self.fixture("scribe.custom.yaml", in: root)
        let opened = AppearanceEditor(settings: try AppearanceSettings.load(userDirectory: user, sharedDirectory: shared, schemaID: nil))
        let keys = ScribeKeyMap.appearanceKeys.keys.sorted()
        var copied = 0
        for theme in opened.themes where theme.origin != .native {
            var editor = opened
            editor.selectTheme(theme.id)
            editor.selectDarkTheme(nil)
            let before = editor
            // Any key the theme sets, but one the fonts do not inherit if possible.
            let own = keys.filter { !editor.row($0).copiesFirst.isEmpty }
            guard let path = own.first(where: { !$0.contains("font/") }) ?? own.first else { continue }
            copied += 1
            let changed: ConfigNode = switch editor.row(path).value {
            case "true": "false"
            case "false": "true"
            case "linear": "stacked"
            case "stacked": "linear"
            default: "37"
            }
            editor.set(path, to: changed)
            #expect(editor.newCopies != nil, "\(theme.id) \(path)")
            for key in keys where key != path && !(path == "appearance/font/size" && key.hasSuffix("/size")) {
                #expect(editor.row(key).value == before.row(key).value, "\(theme.id) \(key)")
                #expect(editor.row(key).darkValue == before.row(key).darkValue, "\(theme.id) \(key)")
            }
            #expect(editor.appearance.light.colors == before.appearance.light.colors, "\(theme.id)")
            #expect(editor.appearance.dark?.colors == before.appearance.dark?.colors, "\(theme.id)")
            #expect(editor.appearance.light.colorSpace == before.appearance.light.colorSpace)
            #expect(editor.appearance.forcesLightAppearance == before.appearance.forcesLightAppearance)
        }
        #expect(copied > 3)
    }
}
