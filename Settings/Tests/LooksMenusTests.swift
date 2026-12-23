import AppKit
import ScribeConfig
import Testing

struct LooksMenusTests {
    // MARK: - 候选字体

    private let menu = FontMenu(
        usual: [FontChoice(title: "苹方", name: "PingFang SC", postScript: "PingFangSC-Regular")], others: [FontChoice(title: "霞鹜文楷", name: "LXGW WenKai")])

    @Test func theMenuShowsWhatIsWritten() {
        #expect(menu.selection(for: "") == .system)
        #expect(menu.selection(for: "PingFang SC") == .listed("PingFang SC"))
        #expect(menu.selection(for: "LXGW WenKai") == .listed("LXGW WenKai"))
        #expect(menu.selection(for: "PingFang SC,Avenir") == .written("PingFang SC,Avenir"))
        // The same font by its other name, but not another weight of it.
        #expect(menu.selection(for: "PingFangSC-Regular") == .listed("PingFang SC"))
        #expect(menu.selection(for: "PingFangSC-Semibold") == .written("PingFangSC-Semibold"))
        // Before the installed fonts are known, a name is shown as it is.
        #expect(FontMenu().selection(for: "PingFang SC") == .written("PingFang SC"))
    }

    @Test func missingFontsAreNamed() {
        func warning(_ value: String) -> String? { FontMenu.warning(for: value) { $0.name == "Here" } }
        #expect(warning("") == nil)
        #expect(warning("Here") == nil)
        #expect(warning("Gone") == "找不到「Gone」，会用系统字体")
        #expect(warning("Gone, Here") == "找不到「Gone」，会用其余的字体")
        #expect(warning("Gone, Lost") == "找不到「Gone」和「Lost」，会用系统字体")
    }

    @Test func everyFontInTheMenuIsOneTheWindowFinds() {
        let menu = FontMenu.installed()
        #expect(menu.usual.map(\.title) == ["苹方", "宋体", "楷体"])
        let names = (menu.usual + menu.others).map(\.name)
        #expect(Set(names).count == names.count)
        for name in names { #expect(FontMenu.warning(for: name) == nil) }
        for (name, title) in [("PingFangSC-Regular", "PingFang SC"), ("STSongti-SC-Regular", "Songti SC"), ("STKaitiSC-Regular", "Kaiti SC")] {
            #expect(menu.selection(for: name) == .listed(title))
        }
        #expect(!menu.others.contains { $0.name == "Avenir" || $0.name.hasPrefix(".") || $0.title.isEmpty })
    }

    @Test func chineseTitlesComeFirst() {
        let titles = ["Kai", "隶变-简", "Hei", "魏碑-简", "报隶-简"]
        #expect(FontMenu.sorted(titles.map { FontChoice(title: $0, name: $0) }).map(\.title) == ["报隶-简", "隶变-简", "魏碑-简", "Hei", "Kai"])
    }

    @Test @MainActor func thePopUpSaysWhatIsSelected() throws {
        var chosen: [String] = [], typing: [Bool] = []
        func popUp(_ selection: FontMenu.Selection, isTyping: Bool = false) -> FontPopUp {
            FontPopUp(menu: menu, selection: selection, isTyping: isTyping, label: "候选字体", choose: { chosen.append($0) }, type: { typing.append($0) })
        }
        let coordinator = FontPopUp.Coordinator(popUp(.system))
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        coordinator.update(button)
        #expect(button.itemTitles.filter { !$0.isEmpty } == ["系统字体", "苹方", "霞鹜文楷", "其他…"])
        #expect(button.titleOfSelectedItem == "系统字体")
        button.selectItem(withTitle: "苹方")
        coordinator.chosen(button)
        button.selectItem(withTitle: "其他…")
        coordinator.chosen(button)
        #expect(chosen == ["PingFang SC"] && typing == [true])
        coordinator.parent = popUp(.written("A,B"))
        coordinator.update(button)
        #expect(button.titleOfSelectedItem == "A,B")
        coordinator.parent = popUp(.written("A,B"), isTyping: true)
        coordinator.update(button)
        #expect(button.titleOfSelectedItem == "其他…")
        coordinator.parent = popUp(.system)
        coordinator.update(button)
        #expect(button.titleOfSelectedItem == "系统字体" && !button.itemTitles.contains("A,B"))
    }

    // MARK: - 候选格式

    @Test func readyMadeFormatsAreRecognized() {
        #expect(FormatMenu.preset(for: "[label]. [candidate] [comment]")?.title == "1. 你好")
        #expect(FormatMenu.preset(for: "[label] [candidate] [comment]")?.title == "1 你好")
        #expect(FormatMenu.preset(for: "[candidate] [comment]")?.title == "你好")
        // Squirrel's older way of writing the same.
        #expect(FormatMenu.preset(for: "%c. %@")?.title == "1. 你好")
        // With no-break spaces, as many files have it.
        #expect(FormatMenu.preset(for: "[label].\u{00A0}[candidate]\u{00A0}[comment]")?.title == "1. 你好")
        #expect(FormatMenu.preset(for: "[label]、[candidate]") == nil)
        #expect(FormatMenu.preset(for: "") == nil)
    }

    // MARK: - Rows

    @Test @MainActor func everySettingIsInOneSection() {
        let shown = WindowSection.fields + TextSection.fields + SizeSection.fields
        #expect(shown.count == LooksField.all.count)
        #expect(Set(shown.map(\.path)) == Set(LooksField.all.map(\.path)))
        for field in LooksField.all where field.kind == .choice { #expect(!field.options.isEmpty) }
    }

    @Test func darkValuesAreInTheWordsOfThePage() throws {
        func words(_ path: String, _ value: String) throws -> String {
            try #require(LooksField.field("appearance/\(path)")).words(for: value)
        }
        #expect(try words("layout", "stacked") == "纵向")
        #expect(try words("translucency", "true") == "开")
        #expect(try words("alpha", "0.85") == "85%")
        #expect(try words("corner_radius", "7.0") == "7")
        #expect(try words("font/face", "") == "系统字体")
        #expect(try words("candidate_format", "[label] [candidate] [comment]") == "1 你好")
        #expect(try words("candidate_format", "[candidate]!") == "自定义")
    }

    @Test @MainActor func anOpaqueBackgroundIsPointedOut() {
        var opaque = Theme()
        opaque.translucency = true
        #expect(opaque.hidesBackdrop)
        #expect(WindowSection.translucencyHint(Appearance(light: opaque, dark: nil)) != nil)
        var clear = opaque
        clear.colors.background = .rgba(RGBAColor(red: 255, green: 255, blue: 255, alpha: 128))
        #expect(WindowSection.translucencyHint(Appearance(light: clear, dark: nil)) == nil)
        // It does make a difference in one of the modes.
        #expect(WindowSection.translucencyHint(Appearance(light: opaque, dark: clear)) == nil)
        opaque.translucency = false
        #expect(WindowSection.translucencyHint(Appearance(light: opaque, dark: nil)) == nil)
    }

    @Test func theSliderEndsWhereTheWindowCanStillBeSeen() {
        #expect(AlphaRow.range == 0.2...1)
        #expect(0.05.clamped(to: AlphaRow.range) == 0.2)
    }
}
