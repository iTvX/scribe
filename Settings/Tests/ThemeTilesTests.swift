import Foundation
import ScribeConfig
import Testing

struct ThemeTilesTests {
    private static let themes = [
        ThemeInfo(id: "native", name: "系統配色", author: nil, hasDark: true, origin: .native),
        ThemeInfo(id: "scribe_blue", name: "系统蓝", author: "Scribe", hasDark: true, origin: .scribe),
        ThemeInfo(id: "scribe_pale", name: "淡色", author: "Scribe", hasDark: true, origin: .scribe),
        ThemeInfo(id: "scribe_vermilion", name: "朱红", author: "Scribe", hasDark: true, origin: .scribe),
        ThemeInfo(id: "mine", name: "我的", author: nil, hasDark: false, origin: .scribe),
        ThemeInfo(id: "mine_copy", name: "我的（自定义 2）", author: nil, hasDark: false, origin: .scribe, isCopy: true, copiedFrom: "mine"),
        ThemeInfo(id: "aqua", name: "碧水／Aqua", author: "佛振", hasDark: false, origin: .squirrel),
        ThemeInfo(id: "purity_of_form", name: "純粹的形式／Purity of Form", author: "雨過之後", hasDark: false, origin: .squirrel),
        ThemeInfo(id: "purity_of_form_custom", name: "純粹的形式／Purity of Form Custom", author: "雨過之後", hasDark: false, origin: .squirrel),
        ThemeInfo(id: "nameless", name: nil, author: nil, hasDark: false, origin: .squirrel),
    ]
    private static let shipped: Set<String> = ["native", "scribe_blue", "scribe_pale", "scribe_vermilion", "aqua", "purity_of_form"]

    private func tiles(isDark: Bool = false, missing: String? = nil) -> [ThemeTile] {
        ThemeTiles.all(Self.themes, shipped: Self.shipped, isDark: isDark, missing: missing)
    }

    @Test func ownThemesComeFirstThenScribesThenSquirrels() {
        let ids = tiles().map(\.id)
        #expect(ids == [
            "mine_copy", "mine", "purity_of_form_custom", "nameless", "native",
            "scribe_vermilion", "scribe_pale", "scribe_blue", "aqua", "purity_of_form",
        ])
        #expect(tiles(isDark: true).map(\.id) == [ThemeTile.followID] + ids)
    }

    @Test func aMissingThemeIsStillListed() {
        #expect(tiles(missing: "gone").first == ThemeTile(id: "gone", name: "gone", help: "没有这个主题：gone"))
        #expect(tiles(isDark: true, missing: "gone").prefix(2).map(\.id) == [ThemeTile.followID, "gone"])
        #expect(tiles(missing: "aqua") == tiles())
    }

    @Test func namesAreShortAndTellThemesApart() {
        let names = Dictionary(uniqueKeysWithValues: tiles().map { ($0.id, $0.name) })
        #expect(names["native"] == "系统")
        #expect(names["aqua"] == "碧水")
        #expect(names["purity_of_form"] == "純粹的形式")
        #expect(names["purity_of_form_custom"] == "純粹的形式 Custom")
        #expect(names["mine_copy"] == "我的（自定义 2）")
        #expect(names["nameless"] == "nameless")
        #expect(Set(names.values).count == names.count)
        // A copy of one of two themes says which.
        let wechat = [("light", "微信／WeChat Light", false), ("dark", "微信／WeChat Dark", false), ("copy", "微信／WeChat Dark（自定义）", true)]
            .map { ThemeInfo(id: $0, name: $1, author: nil, hasDark: false, origin: .scribe, isCopy: $2) }
        #expect(ThemeTiles.names(of: wechat) == ["light": "微信 Light", "dark": "微信 Dark", "copy": "微信 Dark（自定义）"])
        let twins = ["a", "b"].map { ThemeInfo(id: $0, name: "双胞胎", author: nil, hasDark: false, origin: .scribe) }
        #expect(ThemeTiles.names(of: twins) == ["a": "双胞胎 · a", "b": "双胞胎 · b"])
    }

    @Test func theTooltipHasTheFullNameAndTheAuthor() {
        let help = Dictionary(uniqueKeysWithValues: tiles().map { ($0.id, $0.help) })
        #expect(help["aqua"] == "碧水／Aqua\n作者：佛振")
        #expect(help["nameless"] == "nameless")
    }

    @Test func columnsFillTheCard() {
        #expect(ThemeTiles.columns(in: 100) == 1)
        #expect(ThemeTiles.columns(in: 116 * 4 + 12 * 3) == 4)
        #expect(ThemeTiles.columns(in: 116 * 4 + 12 * 3 - 1) == 3)
    }

    @Test func theCollapsedGalleryHasTwoRowsAndTheSelectedTheme() {
        let all = tiles()
        #expect(ThemeTiles.collapsed(all, selected: "native", columns: 3) == Set(all.prefix(6).map(\.id)))
        let late = ThemeTiles.collapsed(all, selected: "purity_of_form", columns: 3)
        #expect(late == Set(all.prefix(5).map(\.id) + ["purity_of_form"]))
        #expect(ThemeTiles.collapsed(all, selected: "native", columns: 8).count == all.count)
    }

    @Test @MainActor func aClickDoesNotChangeTheList() throws {
        let model = try LooksFixture(.maxScribe).model()
        func ids() -> [String] {
            ThemeTiles.all(model.themes, shipped: model.settings?.shippedThemeIDs ?? [], isDark: false).map(\.id)
        }
        let before = ids()
        #expect(before.prefix(5) == ["wechat", "native", "scribe_vermilion", "scribe_pale", "scribe_blue"])
        model.selectTheme("aqua")
        #expect(ids() == before)
    }

    @Test @MainActor func picturesAreKeptUntilTheirLookChanges() async {
        let pictures = ThemePictures()
        var theme = Theme()
        await pictures.draw(["a", "gone"], isDark: false) { $0 == "a" ? Appearance(light: theme, dark: nil) : nil }
        let first = pictures.picture(of: "a", isDark: false).image
        #expect(first != nil)
        #expect(pictures.picture(of: "gone", isDark: false).image == nil)
        #expect(pictures.picture(of: "a", isDark: true).image == nil)
        // The size of the type is not shown, so it changes no picture.
        theme.candidateFont.pointSize = 40
        await pictures.draw(["a"], isDark: false) { _ in Appearance(light: theme, dark: nil) }
        #expect(pictures.picture(of: "a", isDark: false).image === first)
        // Extremes that would leave nothing to see on a tile are not shown either.
        (theme.borderWidth, theme.borderHeight, theme.alpha) = (8, 8, 1)
        let small = ThemePictures.small(theme)
        (theme.borderWidth, theme.borderHeight, theme.alpha, theme.cornerRadius) = (60, 60, 0.2, 100)
        #expect(ThemePictures.small(theme).borderWidth == small.borderWidth && ThemePictures.small(theme).alpha == 1)
        #expect(ThemePictures.small(theme).cornerRadius == 16)
        theme = small
        theme.cornerRadius = 1
        await pictures.draw(["a"], isDark: false) { _ in Appearance(light: theme, dark: nil) }
        #expect(pictures.picture(of: "a", isDark: false).image !== first)
    }
}
