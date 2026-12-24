import ScribeConfig
import SwiftUI

/// The ready-made ways to lay out a candidate.
enum FormatMenu {
    struct Preset: Equatable {
        var title: String
        var template: String
    }

    static let presets = [
        Preset(title: "1. 你好", template: "[label]. [candidate] [comment]"),
        Preset(title: "1 你好", template: "[label] [candidate] [comment]"),
        Preset(title: "你好", template: "[candidate] [comment]"),
    ]

    /// Nil for a format of the user's own. Many files have no-break spaces in
    /// theirs, which look the same here; they are not written anew.
    static func preset(for value: String) -> Preset? {
        let format = CandidateFormat(value.replacing("\u{00A0}", with: " "))
        return presets.first { CandidateFormat($0.template) == format }
    }
}

/// 候选格式: a menu, and for 自定义 the field with the template.
struct FormatRow: View {
    static let customTag = "custom"

    var model: LooksModel
    var field: LooksField
    var row: LooksRow
    @Environment(LooksFocus.self) private var focus: LooksFocus?

    var body: some View {
        let preset = FormatMenu.preset(for: row.value)
        LooksRowFrame(model: model, field: field, row: row) {
            Picker(field.title, selection: Binding(
                get: { row.isFieldOpen ? Self.customTag : preset?.template ?? Self.customTag },
                set: { choice in
                    if choice == Self.customTag {
                        model.setFieldOpen(field.path, true)
                        focus?.request(field.path, isOpening: true)
                    } else if choice == preset?.template {
                        model.setFieldOpen(field.path, false)
                    } else {
                        model.set(field.path, .scalar(choice))
                    }
                })
            ) {
                ForEach(FormatMenu.presets, id: \.template) { Text(verbatim: $0.title).tag($0.template) }
                Divider()
                Text("自定义…").tag(Self.customTag)
            }
            .labelsHidden().fixedSize()
        } below: {
            if row.isFieldOpen {
                HStack(spacing: 12) {
                    Text("[label] 是序号，[candidate] 是候选字，[comment] 是注释")
                        .font(.caption).foregroundStyle(SettingsStyle.secondary).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    TypedField(model: model, field: field, row: row, prompt: FormatMenu.presets[0].template)
                        .font(.callout.monospaced()).frame(width: 250).padding(.trailing, LooksRowStyle.fieldBorder)
                }
            }
        }
    }
}
