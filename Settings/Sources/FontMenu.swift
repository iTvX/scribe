import AppKit
import CoreText
import Observation
import ScribeConfig
import ScribeUI
import SwiftUI

/// A font the menu offers: what it is called and the name that is written.
struct FontChoice: Equatable, Sendable {
    var title: String
    var name: String
}

/// What the menu of 候选字体 has besides 系统字体 and 其他….
struct FontMenu: Equatable, Sendable {
    /// Those of 苹方, 宋体 and 楷体 that are installed.
    var usual: [FontChoice] = []
    /// The other installed fonts with Chinese characters.
    var others: [FontChoice] = []

    enum Selection: Equatable {
        case system
        /// By `FontChoice.name`.
        case listed(String)
        /// Several fonts, or one the menu does not have: shown as written.
        case written(String)
    }

    func selection(for value: String) -> Selection {
        if value.isEmpty { return .system }
        return (usual + others).contains { $0.name == value } ? .listed(value) : .written(value)
    }

    /// What to say about names that the candidate window passes over.
    static func warning(for value: String, finds: (FontFace) -> Bool = CandidatePreview.findsFont) -> String? {
        let faces = FontFace.list(squirrel: value).filter { !$0.name.isEmpty }
        let missing = faces.filter { !finds($0) }
        guard !missing.isEmpty else { return nil }
        return "找不到\(missing.map { "「\($0.name)」" }.joined(separator: "和"))，会用"
            + (missing.count == faces.count ? "系统字体" : "其余的字体")
    }

    // MARK: - Finding the fonts

    private static let usualFonts = [
        FontChoice(title: "苹方", name: "PingFang SC"), FontChoice(title: "宋体", name: "Songti SC"),
        FontChoice(title: "楷体", name: "Kaiti SC"),
    ]

    /// Takes a few tenths of a second: not for the main thread.
    static func installed() -> FontMenu {
        let families = (CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? []
        let usual = usualFonts.filter { font in families.contains(font.name) && isFound(font.name) }
        let others = families.compactMap { family -> FontChoice? in
            guard !family.hasPrefix("."), !usual.contains(where: { $0.name == family }) else { return nil }
            let attributes = [kCTFontFamilyNameAttribute: family] as CFDictionary
            let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes), 13, nil)
            guard hasChinese(font) else { return nil }
            // The window looks fonts up by name; not every family name finds one.
            guard let name = [family, CTFontCopyPostScriptName(font) as String].first(where: isFound) else { return nil }
            return FontChoice(title: chineseName(of: font) ?? family, name: name)
        }
        return FontMenu(usual: usual, others: sorted(others))
    }

    /// By pinyin, with the titles that are not Chinese at the end.
    static func sorted(_ fonts: [FontChoice]) -> [FontChoice] {
        func isLatin(_ title: String) -> Bool { title.unicodeScalars.first?.isASCII ?? true }
        return fonts.sorted { one, other in
            if isLatin(one.title) != isLatin(other.title) { return isLatin(other.title) }
            return one.title.compare(other.title, options: [.numeric, .caseInsensitive], locale: Locale(identifier: "zh_CN")) == .orderedAscending
        }
    }

    /// Whether the name, written as it is, gives the candidate window this font.
    private static func isFound(_ name: String) -> Bool {
        let faces = FontFace.list(squirrel: name)
        return faces.count == 1 && faces[0].name == name && CandidatePreview.findsFont(faces[0])
    }

    /// Simplified or traditional: fonts made for Japanese have some of both,
    /// but not all of either.
    private static func hasChinese(_ font: CTFont) -> Bool {
        ["你好这个说吗们为国", "你好這個說嗎們為國"].contains { text in
            let characters = Array(text.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            return CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
        }
    }

    /// The font's own Chinese name, whatever language the Mac is in, as the
    /// page is Chinese: 宋体-简 for Songti SC.
    private static func chineseName(of font: CTFont) -> String? {
        guard let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableName), []) as Data? else { return nil }
        let bytes = [UInt8](table)
        func number(_ offset: Int) -> Int {
            offset + 1 < bytes.count ? Int(bytes[offset]) << 8 | Int(bytes[offset + 1]) : 0
        }
        // Windows records, in UTF-16: 16 is the family's name, 1 may name one
        // weight of it. Simplified (China, Singapore) before traditional.
        let languages = [0x804, 0x1004, 0x404, 0xC04, 0x1404]
        var best: (rank: Int, name: String)?
        for record in 0..<number(2) {
            let start = 6 + record * 12
            guard number(start) == 3, let language = languages.firstIndex(of: number(start + 4)),
                  let kind = [16, 1].firstIndex(of: number(start + 6)) else { continue }
            let (length, offset) = (number(start + 8), number(4) + number(start + 10))
            let rank = language * 2 + kind
            guard length > 0, offset + length <= bytes.count, best.map({ rank < $0.rank }) ?? true,
                  let name = String(bytes: bytes[offset..<offset + length], encoding: .utf16BigEndian) else { continue }
            best = (rank, name)
        }
        return best?.name
    }
}

/// The installed fonts, looked up once while the app runs.
@MainActor @Observable
final class InstalledFonts {
    static let shared = InstalledFonts()

    /// Nil until they are known.
    private(set) var menu: FontMenu?
    @ObservationIgnored private var search: Task<Void, Never>?

    func find() {
        guard search == nil else { return }
        search = Task { menu = await Task.detached(priority: .userInitiated) { FontMenu.installed() }.value }
    }
}

/// 候选字体: a menu with each font in its own face, and for 其他 the field
/// that takes any names.
struct FontRow: View {
    var model: LooksModel
    var field: LooksField
    var row: LooksRow
    @State private var isTyping = false

    var body: some View {
        let menu = InstalledFonts.shared.menu ?? FontMenu()
        LooksRowFrame(model: model, field: field, row: row) {
            FontPopUp(
                menu: menu, selection: menu.selection(for: row.value), isTyping: isTyping, label: field.title,
                choose: { name in
                    isTyping = false
                    model.set(field.path, .scalar(name))
                },
                type: { isTyping = $0 })
                .frame(width: LooksRowStyle.wideControl)
        } below: {
            if isTyping {
                HStack(spacing: 12) {
                    Text("字体的英文名，多个用逗号隔开").font(.caption).foregroundStyle(SettingsStyle.secondary)
                    Spacer(minLength: 0)
                    TypedField(model: model, field: field, row: row, prompt: "例如 PingFang SC")
                        .frame(width: LooksRowStyle.wideControl - LooksRowStyle.fieldBorder).padding(.trailing, LooksRowStyle.fieldBorder)
                }
            }
            if let warning = FontMenu.warning(for: row.value) { SettingsNotice(text: warning).font(.callout) }
        }
        .onAppear { InstalledFonts.shared.find() }
        // Saved or taken back: the menu says it all again.
        .onChange(of: model.hasEdits) { if !model.hasEdits { isTyping = false } }
    }
}

/// AppKit's menu, because SwiftUI's draws every item in the system's font.
struct FontPopUp: NSViewRepresentable {
    var menu: FontMenu
    var selection: FontMenu.Selection
    var isTyping: Bool
    var label: String
    var choose: (String) -> Void
    /// Whether to show the field for names.
    var type: (Bool) -> Void

    @MainActor final class Coordinator: NSObject, NSMenuDelegate {
        var parent: FontPopUp
        private var shown: (menu: FontMenu, written: String?)?
        private var hasFaces = false

        init(_ parent: FontPopUp) { self.parent = parent }

        func update(_ button: NSPopUpButton) {
            let written: String? = if case .written(let value) = parent.selection { value } else { nil }
            if shown?.menu != parent.menu || shown?.written != written {
                shown = (parent.menu, written)
                build(button, written: written)
            }
            let tag: String = if parent.isTyping { Item.other } else {
                switch parent.selection {
                case .system: Item.system
                case .listed(let name): name
                case .written: Item.written
                }
            }
            let index = button.itemArray.firstIndex { $0.representedObject as? String == tag }
            if let index, button.indexOfSelectedItem != index { button.selectItem(at: index) }
            // The closed menu shows the font as well.
            button.selectedItem.map(setFace)
            button.toolTip = written
        }

        /// None of these can be the name of a font: they have a comma.
        private enum Item {
            static let system = ",system", written = ",written", other = ",other"
        }

        private func build(_ button: NSPopUpButton, written: String?) {
            hasFaces = false
            let menu = NSMenu()
            menu.delegate = self
            func add(_ title: String, _ tag: String) {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.representedObject = tag
                menu.addItem(item)
            }
            if let written {
                add(written, Item.written)
                menu.addItem(.separator())
            }
            add("系统字体", Item.system)
            for font in parent.menu.usual { add(font.title, font.name) }
            if !parent.menu.others.isEmpty { menu.addItem(.separator()) }
            for font in parent.menu.others { add(font.title, font.name) }
            menu.addItem(.separator())
            add("其他…", Item.other)
            button.menu = menu
        }

        /// Only when it opens: making this many fonts takes a while.
        func menuNeedsUpdate(_ menu: NSMenu) {
            guard !hasFaces else { return }
            hasFaces = true
            menu.items.forEach(setFace)
        }

        private func setFace(_ item: NSMenuItem) {
            guard item.attributedTitle == nil, let name = item.representedObject as? String, !name.hasPrefix(","),
                  let font = NSFont(name: name, size: 13)
                    ?? NSFont(descriptor: NSFontDescriptor(fontAttributes: [.name: name]), size: 13) else { return }
            item.attributedTitle = NSAttributedString(string: item.title, attributes: [.font: font])
        }

        @objc func chosen(_ sender: NSPopUpButton) {
            guard let tag = sender.selectedItem?.representedObject as? String else { return }
            switch tag {
            case Item.system: parent.choose("")
            case Item.other: parent.type(true)
            case Item.written: parent.type(false)
            default: parent.choose(tag)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.chosen)
        button.cell?.setAccessibilityLabel(label)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (button.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(button)
        button.isEnabled = context.environment.isEnabled
    }
}
