import AppKit
import ScribeConfig
import SwiftUI
import Testing

/// The page itself, in a window that is never shown.
@MainActor @Suite(.serialized) struct LooksPageTests {
    private let fixture: LooksFixture
    private let model: LooksModel
    private let window: NSWindow
    private let host: NSView

    init() throws { try self.init(LooksFixture(.maxScribe)) }

    private init(_ fixture: LooksFixture, schema: String? = nil) throws {
        _ = NSApplication.shared
        self.fixture = fixture
        model = fixture.model(schema: schema, name: schema)
        window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 832, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // The gallery begins with the themes for the Mac's own mode.
        window.appearance = NSAppearance(named: .aqua)
        // An animation stands still while the display sleeps, as it may on the
        // Mac that runs CI.
        host = NSHostingView(rootView: LooksView(model: model).environment(\._accessibilityReduceMotion, true))
        window.contentView = host
    }

    private func settle() async throws {
        for _ in 0..<12 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func views<View: NSView>(_ type: View.Type) -> [View] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return all(host).compactMap { $0 as? View }
    }

    /// Where the first field, 候选字号, is in the window.
    private func fieldPosition() throws -> CGFloat {
        let field = try #require(views(NSTextField.self).first { $0.isEditable })
        return field.convert(field.bounds, to: nil).midY
    }

    /// 浅色模式 and 深色模式 used to go under a preview that grew.
    @Test func anotherThemeMovesNothing() async throws {
        defer { window.close() }
        try await settle()
        let scroll = try #require(views(NSScrollView.self).first { ($0.documentView?.frame.height ?? 0) > $0.frame.height })
        let (frame, position) = (scroll.frame, try fieldPosition())
        for id in ["scribe_vermilion", "ink", "native", "scribe_blue"] {
            model.selectTheme(id)
            try await settle()
            #expect(scroll.frame == frame && scroll.contentView.bounds.minY == 0, "\(id)")
            #expect(abs(try fieldPosition() - position) < 1, "\(id)")
        }
    }

    @Test func theEditedRowStaysWhereItIsWhileTheNoticeIsThere() async throws {
        defer { window.close() }
        try await settle()
        let scroll = try #require(views(NSScrollView.self).first { ($0.documentView?.frame.height ?? 0) > $0.frame.height })
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
        let height = scroll.frame.height
        let position = try fieldPosition()
        model.setField("appearance/font/size", text: "60")
        try await settle()
        #expect(scroll.frame.height < height - 20)
        #expect(abs(try fieldPosition() - position) < 1)
        model.setField("appearance/font/size", text: "16")
        try await settle()
        #expect(abs(try fieldPosition() - position) < 1)
    }

    @Test func aRefusedSaveShowsTheFieldInAClosedSection() async throws {
        defer { window.close() }
        try await settle()
        let closed = views(NSTextField.self).filter(\.isEditable).count
        model.setField("appearance/shadow_size", text: "abc")
        try await settle()
        let save = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
        #expect(window.performKeyEquivalent(with: save))
        try await settle()
        let fields = views(NSTextField.self).filter(\.isEditable)
        #expect(fields.count > closed)
        let field = try #require(fields.first { $0.stringValue == "abc" })
        #expect(field.visibleRect.contains(field.bounds))
        #expect(field.currentEditor() != nil)
    }

    // MARK: - The menus with a text field

    private static let format = "appearance/candidate_format", font = "appearance/font/face"

    /// The row's text field by its prompt, if it shows.
    private func field(_ prompt: String) -> NSTextField? {
        views(NSTextField.self).first { $0.isEditable && $0.placeholderString == prompt }
    }

    private func typing(_ keys: (NSTextView) -> Void) async throws {
        keys(try #require(window.firstResponder as? NSTextView))
        try await settle()
    }

    /// The field used to go away in the middle of typing, and wrote its text
    /// back over the choice from the menu while it went.
    @Test func aFormatIsTypedAndChosenInTurn() async throws {
        defer { window.close() }
        try await settle()
        func field() -> NSTextField? { self.field(FormatMenu.presets[0].template) }
        // The file has a format of its own, "%c %@ ".
        #expect(field() != nil)
        model.set(Self.format, .scalar(FormatMenu.presets[2].template))
        try await settle()
        for preset in FormatMenu.presets {
            #expect(field() == nil)
            model.setFieldOpen(Self.format, true)
            try await settle()
            let opened = try #require(field())
            window.makeFirstResponder(opened)
            let before = model.row(Self.format).value
            try await typing { $0.moveToEndOfDocument(nil); $0.insertText("!", replacementRange: $0.selectedRange()) }
            #expect(model.row(Self.format).value == before + "!")
            // Through a ready-made format and on, and through one that is not possible.
            try await typing { $0.deleteBackward(nil) }
            #expect(model.row(Self.format).value == before && field()?.currentEditor() != nil)
            try await typing { $0.selectAll(nil); $0.insertText("[label]", replacementRange: $0.selectedRange()) }
            #expect(model.row(Self.format).problem != nil && field() != nil)
            model.set(Self.format, .scalar(preset.template))
            try await settle()
            #expect(model.row(Self.format).value == preset.template && model.row(Self.format).problem == nil)
        }
        #expect(field() == nil)
        // Also where the field was only looked at.
        model.setFieldOpen(Self.format, true)
        model.setFieldOpen(Self.format, false)
        try await settle()
        #expect(field() == nil)
    }

    @Test func aFontIsTypedAndChosenInTurn() async throws {
        defer { window.close() }
        InstalledFonts.shared.find()
        while InstalledFonts.shared.menu == nil { try await Task.sleep(for: .milliseconds(20)) }
        try await settle()
        let menu = try #require(views(NSPopUpButton.self).first { $0.itemTitles.contains("其他…") })
        func field() -> NSTextField? { self.field("例如 PingFang SC") }
        func choose(_ item: String) async throws {
            menu.selectItem(withTitle: item)
            menu.sendAction(menu.action, to: menu.target)
            try await settle()
        }
        // The file has PingFangSC-Regular, which is 苹方 and stays as it is.
        let first = model.row(Self.font).value
        #expect(menu.titleOfSelectedItem == "苹方" && first == "PingFangSC-Regular")
        try await choose("苹方")
        #expect(!model.hasEdits)

        try await choose("其他…")
        #expect(field()?.currentEditor() != nil, "其他… puts the insertion point in the field")
        try await typing { $0.selectAll(nil); $0.insertText("Songti SC", replacementRange: $0.selectedRange()) }
        // A name that the menu has is no reason to stop: a comma may follow.
        #expect(menu.titleOfSelectedItem == "其他…" && field()?.currentEditor() != nil)
        try await typing { $0.selectAll(nil); $0.deleteBackward(nil) }
        #expect(model.row(Self.font).value.isEmpty && field()?.currentEditor() != nil)
        try await typing { $0.insertText("Songti", replacementRange: $0.selectedRange()) }
        try await choose("楷体")
        #expect(model.row(Self.font).value == "Kaiti SC" && menu.titleOfSelectedItem == "楷体" && field() == nil)
        try await choose("其他…")
        model.revert()
        try await settle()
        #expect(field() == nil && model.row(Self.font).value == first && !model.hasEdits)
    }

    // MARK: - The gallery

    /// A copy of a theme is one more tile, here in a row of its own.
    @Test func theEditedRowStaysWhereItIsWhileTheGalleryGrows() async throws {
        defer { window.close() }
        window.setContentSize(NSSize(width: 770, height: 760))
        try await settle()
        try element("显示全部").press()
        try await settle()
        #expect(elements("AXButton", in: "为哪种模式选主题", "收起").count == model.themes.count)
        let columns = ThemeTiles.columns(in: SettingsColumn(page: CGSize(width: 770, height: 760)).width - 2 * SettingsCard<EmptyView>.margin)
        try #require(model.themes.count % columns == 0)
        let scroll = try #require(views(NSScrollView.self).first { ($0.documentView?.frame.height ?? 0) > $0.frame.height })
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 500))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
        let (height, position) = (scroll.documentView?.frame.height ?? 0, try fieldPosition())
        model.setField("appearance/font/size", text: "17")
        try await settle()
        #expect((scroll.documentView?.frame.height ?? 0) > height + 60)
        #expect(abs(try fieldPosition() - position) < 1)
        model.undoCopies()
        try await settle()
        #expect(abs(try fieldPosition() - position) < 1)
        // The gallery's own button moves what is below it.
        try element("收起").press()
        try await settle()
        #expect(abs(try fieldPosition() - position) > 60)
    }

    // MARK: - Controls

    private func elements(_ role: String) -> [PageElement] { PageElement.all(in: host).filter { $0.role == role } }

    private func element(_ label: String) throws -> PageElement {
        try #require(PageElement.all(in: host).first { $0.label.hasPrefix(label) && $0.role != "AXStaticText" }, "\(label)")
    }

    private func has(_ label: String) -> Bool { PageElement.all(in: host).contains { $0.label.hasPrefix(label) } }

    /// Those of a role from one label to another.
    private func elements(_ role: String, in first: String, _ last: String) -> [PageElement] {
        let all = PageElement.all(in: host)
        guard let start = all.firstIndex(where: { $0.label == first }), let end = all[start...].firstIndex(where: { $0.label.hasPrefix(last) }) else { return [] }
        return all[start..<end].filter { $0.role == role }
    }

    @Test func theGalleryAndTheSmallPreviewShareTheMode() async throws {
        defer { window.close() }
        window.setContentSize(NSSize(width: 660, height: 620))
        try await settle()
        for (pressed, other) in [("深色模式", "深色"), ("浅色", "浅色模式"), ("深色", "深色模式"), ("浅色模式", "浅色")] {
            try #require(elements("AXRadioButton").first { $0.label == pressed }).press()
            try await settle()
            #expect(elements("AXRadioButton").first { $0.label == other }?.value == "1", "\(pressed)")
        }
    }

    @Test func theNoticeAndTheDotsFollowAnEdit() async throws {
        defer { window.close() }
        try await settle()
        #expect(!has("知道了"))
        model.set("appearance/corner_radius", "9")
        try await settle()
        #expect(model.isThemeEdited)
        #expect(try element("微信键盘（自定义）").isSelected)
        try element("撤销").press()
        try await settle()
        #expect(!model.hasEdits && !model.isThemeEdited && model.copyNotice == nil)
        #expect(try element("微信键盘").isSelected)
        #expect(!has("知道了"))
    }

    private static let controls: Set = ["AXRadioButton", "AXCheckBox", "AXTextField", "AXPopUpButton", "AXIncrementor", "AXSlider"]

    @Test func whatTheSchemaDecidesCannotBeChanged() async throws {
        let page = try LooksPageTests(LooksFixture(files: [
            "build/styled.schema.yaml": "schema:\n  schema_id: styled\nstyle:\n  font_point: 20\n  color_scheme: aqua\n  candidate_list_layout: linear\n",
        ]), schema: "styled")
        window.close()
        defer { page.window.close() }
        try await page.settle()
        let all = PageElement.all(in: page.host)
        for name in ["候选字号", "候选排列"] {
            let of = all.filter { $0.label.hasPrefix(name) && Self.controls.contains($0.role) || $0.role == "AXRadioGroup" && $0.label == name }
            #expect(!of.isEmpty && of.allSatisfy { !$0.isEnabled }, "\(name)")
        }
        #expect(all.contains { $0.label.hasPrefix("注释字号") && $0.role == "AXTextField" && $0.isEnabled })
        let tiles = page.elements("AXButton", in: "为哪种模式选主题", "显示全部")
        #expect(!tiles.isEmpty && tiles.allSatisfy { !$0.isEnabled })
    }

    @Test func aBrokenFileLeavesNothingToChange() async throws {
        let page = try LooksPageTests(LooksFixture(files: [
            "scribe.custom.yaml": "patch:\n  appearance/orientation: vertical\n  appearance/orientation: vertical\n",
        ]))
        window.close()
        defer { page.window.close() }
        try await page.settle()
        try #require(page.model.readOnlyReason != nil && page.model.settings != nil)
        let modes: Set = ["浅色模式", "深色模式", "浅色", "深色"]
        let enabled = PageElement.all(in: page.host).filter { Self.controls.contains($0.role) && $0.isEnabled && !modes.contains($0.label) }
        #expect(enabled.map(\.label) == [])
        let tiles = page.elements("AXButton", in: "为哪种模式选主题", "显示全部")
        #expect(!tiles.isEmpty && tiles.allSatisfy { !$0.isEnabled })
        #expect(!page.has("撤销修改"))
    }

    /// It does something for text in both directions, and the row says what.
    @Test func aSteadyWindowIsOfferedForBothOrientations() async throws {
        defer { window.close() }
        for orientation in ["horizontal", "vertical"] {
            model.set("appearance/orientation", .scalar(orientation))
            try await settle()
            #expect(try element("减少候选窗跳动").role == "AXCheckBox", "\(orientation)")
            #expect(PageElement.all(in: host).contains { $0.value == "靠近屏幕边缘时，候选窗在输入一个词的过程中不来回移动" }, "\(orientation)")
        }
    }
}

/// What VoiceOver finds on the page. SwiftUI's own controls are no views.
@MainActor private struct PageElement {
    var object: NSObject
    var role: String { text("accessibilityRole") }
    var label: String { ["accessibilityLabel", "accessibilityTitle"].map(text).first { !$0.isEmpty } ?? "" }
    var value: String { text("accessibilityValue") }
    var isEnabled: Bool { flag("isAccessibilityEnabled") }
    var isSelected: Bool { flag("isAccessibilitySelected") }
    @discardableResult func press() -> Bool { flag("accessibilityPerformPress") }

    static func all(in view: NSView) -> [PageElement] {
        // As VoiceOver asks for them; without it SwiftUI makes no elements.
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(true), with: "AXEnhancedUserInterface")
        func all(_ object: NSObject) -> [PageElement] {
            let element = PageElement(object: object)
            return [element] + ((element.get("accessibilityChildren") as? [NSObject]) ?? []).flatMap(all)
        }
        return all(view)
    }

    // By selector, because SwiftUI's answers are not of the declared types.
    private func get(_ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }
    private func text(_ name: String) -> String {
        let value = get(name)
        return (value as? NSAttributedString)?.string ?? (value as? String) ?? (value as? NSNumber)?.stringValue ?? ""
    }
    private func flag(_ name: String) -> Bool {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector), let method = object.method(for: selector) else { return false }
        typealias Function = @convention(c) (NSObject, Selector) -> Bool
        return unsafeBitCast(method, to: Function.self)(object, selector)
    }
}
