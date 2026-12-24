import ScribeConfig
import SwiftUI

struct WindowSection: View {
    static let fields = LooksField.all.filter { $0.kind == .choice || $0.kind == .flag }

    var model: LooksModel

    var body: some View {
        let fields = Self.fields.filter(applies)
        SettingsCard(title: "排列与显示", spacing: 0) {
            LockHint(model: model, fields: fields)
            ForEach(fields) { field in
                if field.kind == .choice {
                    ChoiceRow(model: model, field: field, row: model.row(field.path))
                } else {
                    FlagRow(model: model, field: field, row: model.row(field.path), hint: hint(for: field))
                }
            }
        }
    }

    /// 记住候选窗大小 does something only for vertical text. An unsaved change
    /// of it shows all the same, or nothing would say what there is to save.
    private func applies(_ field: LooksField) -> Bool {
        guard field.path == "appearance/memorize_size", !model.row(field.path).isEdited else { return true }
        let orientation = model.row("appearance/orientation")
        return orientation.value == "vertical" || orientation.darkValue == "vertical"
    }

    private func hint(for field: LooksField) -> String? {
        guard field.path == "appearance/translucency", let appearance = model.preview else { return nil }
        return Self.translucencyHint(appearance)
    }

    /// When 半透明 is on and an opaque background hides that it is.
    static func translucencyHint(_ appearance: Appearance) -> String? {
        let translucent = [appearance.light, appearance.theme(isDark: true)].filter(\.translucency)
        guard !translucent.isEmpty, translucent.allSatisfy(\.hidesBackdrop) else { return nil }
        return "这个主题的背景不透明，打开后看不出变化"
    }
}

struct TextSection: View {
    private static let paths = ["font/face", "font/size", "label_font/size", "comment_font/size", "candidate_format"]
    static let fields = paths.compactMap { LooksField.field("appearance/\($0)") }

    var model: LooksModel

    var body: some View {
        SettingsCard(title: "字体与文字", spacing: 0) {
            LockHint(model: model, fields: Self.fields)
            ForEach(Self.fields) { field in
                let row = model.row(field.path)
                switch field.kind {
                case .fonts: FontRow(model: model, field: field, row: row)
                case .candidateFormat: FormatRow(model: model, field: field, row: row)
                default: NumberRow(model: model, field: field, row: row)
                }
            }
        }
    }
}

struct SizeSection: View {
    static let fields = LooksField.all.filter { field in
        !WindowSection.fields.contains(field) && !TextSection.fields.contains(field)
    }

    var model: LooksModel
    @Binding var isExpanded: Bool

    var body: some View {
        SettingsDisclosure(title: "间距与细节", subtitle: "圆角、内边距、阴影和透明度", spacing: 0, expansion: $isExpanded) {
            LockHint(model: model, fields: Self.fields)
            ForEach(Self.fields) { field in
                let row = model.row(field.path)
                if field.path == "appearance/alpha" {
                    AlphaRow(model: model, field: field, row: row)
                } else {
                    NumberRow(model: model, field: field, row: row)
                }
            }
        }
    }
}

/// Why some rows of a card cannot be changed, once instead of at every row.
private struct LockHint: View {
    var model: LooksModel
    var fields: [LooksField]

    var body: some View {
        if fields.contains(where: { model.row($0.path).lockReason != nil }) {
            SettingsHint(text: "带锁的设置由当前方案「\(model.schemaName ?? model.schemaID ?? "")」决定，在这里不能修改", icon: "lock.fill")
                .padding(.bottom, 10)
        }
    }
}
