import Foundation
import ScribeConfig

/// A style setting of the 外观 page: what it is called and what it takes.
struct LooksField: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// One of a few words, such as "linear".
        case choice
        /// "true" or "false".
        case flag
        case number(ClosedRange<Double>)
        /// Font names, separated by commas.
        case fonts
        case candidateFormat
    }

    /// The path in scribe.yaml, such as "appearance/font/size".
    var path: String
    var title: String
    var kind: Kind
    var id: String { path }

    static let all: [LooksField] = [
        .init("layout", "候选排列", .choice),
        .init("orientation", "文字方向", .choice),
        .init("status_message", "状态提示", .choice),
        .init("inline_preedit", "在输入框里显示编码", .flag),
        .init("inline_candidate", "在输入框里显示候选", .flag),
        .init("translucency", "半透明", .flag),
        .init("show_paging", "显示翻页按钮", .flag),
        .init("memorize_size", "记住候选窗大小", .flag),
        .init("font/face", "候选字体", .fonts),
        .init("font/size", "候选字号", .number(1...200)),
        .init("label_font/size", "序号字号", .number(1...200)),
        .init("comment_font/size", "注释字号", .number(1...200)),
        .init("candidate_format", "候选格式", .candidateFormat),
        .init("corner_radius", "圆角", .number(0...100)),
        .init("highlight_corner_radius", "高亮圆角", .number(0...100)),
        .init("line_spacing", "行距", .number(0...100)),
        .init("preedit_spacing", "编码与候选的间距", .number(0...100)),
        .init("padding/horizontal", "水平内边距", .number(-100...100)),
        .init("padding/vertical", "垂直内边距", .number(-100...100)),
        .init("shadow_size", "阴影", .number(0...100)),
        .init("alpha", "不透明度", .number(0...1)),
    ]

    private init(_ key: String, _ title: String, _ kind: Kind) {
        path = "appearance/\(key)"
        self.title = title
        self.kind = kind
    }

    private static let byPath = Dictionary(uniqueKeysWithValues: all.map { ($0.path, $0) })
    static func field(_ path: String) -> LooksField? { byPath[path] }

    /// What typed text stands for in the config, or why it stands for nothing.
    enum Reading: Equatable {
        case value(String)
        case problem(String)
    }

    func read(_ text: String) -> Reading {
        switch kind {
        case .number(let range):
            if let number = SettingsFieldDraft.parseNumber(text), range.contains(number),
               case .scalar(let value) = AppearanceEdits.number(number) {
                return .value(value)
            }
            return .problem("「\(title)」要填 \(range.lowerBound.formatted()) 到 \(range.upperBound.formatted()) 之间的数字")
        case .fonts:
            // Not the empty name after a comma just typed.
            return .value(FontFace.squirrelString(FontFace.list(squirrel: text).filter { !$0.name.isEmpty }))
        case .candidateFormat:
            // Without the candidate the window has nothing to choose from.
            guard CandidateFormat(text).segments.contains(.candidate) else {
                return .problem("「\(title)」里要有 [candidate] 或 %@，不然候选窗里看不到候选字")
            }
            return .value(text)
        case .choice, .flag:
            return .value(text)
        }
    }

    /// The values of a `choice` and what they are called.
    var options: [(title: String, value: String)] {
        switch path {
        case "appearance/layout": [("横向", "linear"), ("纵向", "stacked")]
        case "appearance/orientation": [("横写", "horizontal"), ("竖写", "vertical")]
        case "appearance/status_message": [("完整", "long"), ("简短", "short"), ("混合", "mix")]
        default: []
        }
    }

    /// A value from the config in the words of the page, for a row that says
    /// what dark mode has.
    func words(for value: String) -> String {
        switch kind {
        case .choice: options.first { $0.value == value }?.title ?? value
        case .flag: value == "true" ? "开" : "关"
        case .number(0...1): Self.percent(value)
        case .number: text(for: value)
        case .fonts: value.isEmpty ? "系统字体" : value
        case .candidateFormat: FormatMenu.preset(for: value)?.title ?? "自定义"
        }
    }

    /// 0.85 as 85%.
    static func percent(_ value: String) -> String {
        "\(Int(((Double(value) ?? 1) * 100).rounded()))%"
    }

    /// Whether a config value, not typed text, is one to write.
    func accepts(_ value: String) -> Bool {
        switch kind {
        case .number(let range): Double(value).map(range.contains) ?? false
        case .flag: value == "true" || value == "false"
        case .candidateFormat: if case .value = read(value) { true } else { false }
        case .choice, .fonts: true
        }
    }

    /// A value from the config as the field shows it.
    func text(for value: String) -> String {
        guard case .number = kind, let number = Double(value) else { return value }
        return number.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// What a row of the 外观 page shows now. Worked out once per change, so a view
/// that takes only its row is drawn again only when that changed.
struct LooksRow: Equatable, Sendable {
    /// What is in effect in light mode, edits included: "18", "true", "linear".
    /// The ID for a theme; empty for a dark theme that follows the light one.
    var value: String
    /// What dark mode has, if not the same. An edit changes both.
    var darkValue: String?
    /// What a text field shows: what was typed, or else the value.
    var text: String
    var isEdited: Bool
    var canReset: Bool
    /// Why the page cannot change this in the current schema: disable the row.
    var lockReason: String?
    /// What is wrong with the typed text, which is not in effect then.
    var problem: String?
    /// For a row with a menu: whether its text field shows. Typing never
    /// closes it, also where the text is one the menu has; a choice from the
    /// menu, 恢复默认, another theme, 撤销修改 and 保存 do.
    var isFieldOpen = false
    /// Where the value is set, or what an edit does first.
    var notes: [String]
}
