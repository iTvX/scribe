import ScribeConfig
import SwiftUI

enum LooksRowStyle {
    static let height: CGFloat = 36
    static let wideControl: CGFloat = 220
    /// A text field draws its border this far outside its frame.
    static let fieldBorder: CGFloat = 1
}

/// Which field to put the insertion point in: one that kept a save from
/// happening, or that a menu has just opened.
@MainActor @Observable
final class LooksFocus {
    private(set) var path: String?
    /// So that the same field can be asked for twice.
    private(set) var turn = 0
    /// Whether the field is right below the pointer: the page moves only as
    /// far as it takes to see all of it.
    private(set) var isOpening = false

    /// Once the views have the field, in case this is what made it.
    func request(_ path: String, isOpening: Bool = false) {
        Task {
            self.path = path
            self.isOpening = isOpening
            turn += 1
        }
    }
}

/// One setting on one line: its name, whether it is edited, what differs in
/// dark mode, where it comes from, 恢复默认 and its control. What else needs
/// saying goes below. The row views take `LooksRow` as a value, so one is
/// drawn again only when its own row changed.
struct LooksRowFrame<Control: View, Below: View>: View {
    var model: LooksModel
    var field: LooksField
    var row: LooksRow
    @ViewBuilder var control: () -> Control
    @ViewBuilder var below: () -> Below

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                // The control says it again, and what it is set to.
                Text(field.title).accessibilityHidden(true)
                if row.isEdited { UnsavedDot() }
                Spacer(minLength: 12)
                if let dark = row.darkValue {
                    Text(verbatim: "深色：\(field.words(for: dark))").font(.callout).foregroundStyle(SettingsStyle.secondary)
                        .lineLimit(1).truncationMode(.middle).help("深色模式的主题自己设了这一项。修改后两种模式都用新的值。")
                }
                LooksRowButtons(model: model, path: field.path, title: field.title, row: row)
                control().disabled(isDisabled).layoutPriority(1)
            }
            .frame(minHeight: LooksRowStyle.height)
            below().disabled(isDisabled).padding(.bottom, 9)
            if let problem = row.problem {
                SettingsNotice(text: problem, color: .red).font(.callout).padding(.bottom, 9)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { SettingsHairline() }
        .accessibilityElement(children: .contain)
        .id(field.path)
    }

    private var isDisabled: Bool { row.lockReason != nil || model.readOnlyReason != nil }
}

extension LooksRowFrame where Below == EmptyView {
    init(model: LooksModel, field: LooksField, row: LooksRow, @ViewBuilder control: @escaping () -> Control) {
        self.init(model: model, field: field, row: row, control: control, below: { EmptyView() })
    }
}

/// What comes before a row's control: ⓘ, ↺ or a lock, where they apply.
struct LooksRowButtons: View {
    var model: LooksModel
    var path: String
    var title: String
    var row: LooksRow
    var showsLock = true

    var body: some View {
        if !row.notes.isEmpty {
            NoteButton(symbol: "info.circle", label: "「\(title)」的来源", heading: "这项设置由哪里决定", notes: row.notes)
        }
        if row.canReset {
            RowSymbolButton(symbol: "arrow.counterclockwise", label: "恢复「\(title)」的默认值", help: "恢复默认") { model.reset(path) }
                .disabled(model.readOnlyReason != nil)
        }
        if showsLock, let reason = row.lockReason {
            NoteButton(symbol: "lock.fill", label: "「\(title)」不能修改", help: reason, heading: "这里不能修改", notes: [reason])
        }
    }
}

private struct NoteButton: View {
    var symbol: String
    var label: String
    var help = "这项设置由哪里决定"
    var heading: String
    var notes: [String]
    @State private var isShown = false

    var body: some View {
        RowSymbolButton(symbol: symbol, label: label, help: help) { isShown.toggle() }
            .popover(isPresented: $isShown) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(heading).font(.headline)
                    ForEach(notes, id: \.self) { Text($0).font(.callout).fixedSize(horizontal: false, vertical: true) }
                }.padding(18).frame(width: 320, alignment: .leading)
            }
    }
}

struct RowSymbolButton: View {
    var symbol: String
    var label: String
    var help: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(SettingsStyle.secondary).help(help).accessibilityLabel(label)
    }
}

struct ChoiceRow: View {
    var model: LooksModel
    var field: LooksField
    var row: LooksRow

    var body: some View {
        LooksRowFrame(model: model, field: field, row: row) {
            Picker(field.title, selection: Binding(get: { row.value }, set: { model.set(field.path, .scalar($0)) })) {
                ForEach(field.options, id: \.value) { Text($0.title).tag($0.value) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }
}

struct FlagRow: View {
    var model: LooksModel
    var field: LooksField
    var row: LooksRow
    /// Quiet words about what the switch does now, or nil.
    var hint: String?

    var body: some View {
        LooksRowFrame(model: model, field: field, row: row) {
            Toggle(field.title, isOn: Binding(get: { row.value == "true" }, set: { model.set(field.path, AppearanceEdits.flag($0)) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(SettingsStyle.fill)
                .accessibilityLabel(field.title)
        } below: {
            if let hint { Text(hint).font(.callout).foregroundStyle(SettingsStyle.secondary) }
        }
    }
}

/// Raw text is kept in the model, including incomplete or invalid input.
struct NumberRow: View {
    var model: LooksModel
    var field: LooksField
    var row: LooksRow

    var body: some View {
        if case .number(let range) = field.kind {
            LooksRowFrame(model: model, field: field, row: row) {
                HStack(spacing: 4) {
                    TypedField(model: model, field: field, row: row).multilineTextAlignment(.trailing).frame(width: 60)
                    Stepper(field.title, value: Binding(
                        get: { (Double(row.value) ?? 0).clamped(to: range) },
                        set: { model.set(field.path, AppearanceEdits.number($0)) }), in: range, step: 1)
                        .labelsHidden().accessibilityLabel("调整\(field.title)")
                }
            }
        }
    }
}

/// The text field of a row, with a red border while its text cannot be saved.
struct TypedField: View {
    var model: LooksModel
    var field: LooksField
    var row: LooksRow
    var prompt = ""
    @FocusState private var isFocused: Bool
    @Environment(LooksFocus.self) private var focus: LooksFocus?

    var body: some View {
        TextField(field.title, text: Binding(
            get: { row.text }, set: write), prompt: Text(verbatim: prompt))
            .textFieldStyle(.roundedBorder).labelsHidden().focused($isFocused)
            .overlay {
                if row.problem != nil { RoundedRectangle(cornerRadius: 6).strokeBorder(.red, lineWidth: 1.5) }
            }
            .accessibilityLabel(field.title)
            .onChange(of: focus?.turn) { if focus?.path == field.path { isFocused = true } }
    }

    private func write(_ text: String) {
        let row = model.row(field.path)
        // SwiftUI writes a focused field's text once more while it takes the
        // field away, which would undo the choice that closed it.
        let isGone = (field.kind == .fonts || field.kind == .candidateFormat) && !row.isFieldOpen
        if !isGone, text != row.text { model.setField(field.path, text: text) }
    }
}

struct AlphaRow: View {
    /// A window nobody can see is no choice; a value below this from the file stays.
    nonisolated static let range = 0.2...1.0

    var model: LooksModel
    var field: LooksField
    var row: LooksRow

    var body: some View {
        LooksRowFrame(model: model, field: field, row: row) {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { (Double(row.value) ?? 1).clamped(to: Self.range) },
                        set: { model.set(field.path, AppearanceEdits.number(($0 * 100).rounded() / 100)) }), in: Self.range)
                    .tint(.gray).frame(width: 150).accessibilityLabel(field.title)
                Text(verbatim: LooksField.percent(row.value)).monospacedDigit().frame(width: 38, alignment: .trailing)
            }
        }
    }
}
