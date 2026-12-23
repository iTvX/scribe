import AppKit
import ScribeConfig
import SwiftUI

/// 外观: the candidate window's themes, layout, text and sizes, saved to
/// scribe.custom.yaml. Each control shows the effective value with the
/// pending edits applied, and is disabled where the current schema decides.
struct LooksView: View {
    var model: LooksModel
    @State private var showingConversion = false

    var body: some View {
        SettingsPageView(title: "外观", subtitle: "选一个喜欢的主题，或把细节调成自己的样子。") {
            if let settings = model.settings, let preview = model.preview {
                VStack(spacing: 0) {
                AppearancePreview(appearance: preview)
                    .inSettingsColumn().padding(.bottom, 16)
                SettingsScroll {
                    if !settings.diagnostics.isEmpty {
                        SettingsCard(title: "有设置需要检查") {
                            ForEach(settings.diagnostics, id: \.path) { diagnostic in
                                Text(LooksModel.message(for: diagnostic)).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                            }
                        }
                    }
                    ThemeSection(model: model)
                    WindowSection(model: model)
                    TextSection(model: model)
                    SizeSection(model: model)
                    if let offer = model.conversionOffer {
                        ConversionBanner(model: model, offer: offer) { showingConversion = true }
                    }
                }
                .disabled(model.readOnlyReason != nil)
                }
            } else if let error = model.loadError {
                LoadErrorView(message: error, file: model.readOnlyFile, reload: model.reload)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } bar: {
            if model.settings != nil {
                SaveBar(
                    status: model.status, readOnlyReason: model.readOnlyReason, readOnlyFile: model.readOnlyFile,
                    hasEdits: model.hasEdits, reload: model.reload, revert: model.revert, save: model.save)
            }
        }
        .onAppear(perform: model.reloadIfNeeded)
        .sheet(isPresented: $showingConversion) {
            if let offer = model.conversionOffer {
                ConversionSheet(
                    offer: offer, cancel: { showingConversion = false },
                    convert: {
                        showingConversion = false
                        model.convert()
                    })
            }
        }
    }
}

/// The offer at the top of the page while settings are in Squirrel's format.
private struct ConversionBanner: View {
    var model: LooksModel
    var offer: ConversionOffer
    var open: () -> Void

    var body: some View {
        SettingsDisclosure(title: "兼容与配置转换", subtitle: "已导入的鼠须管设置可继续使用，也可转换为中书格式") {
            VStack(alignment: .leading, spacing: 8) {
                Text("鼠须管格式的设置")
                    .font(.headline)
                let files = model.hasUserSquirrelYAML ? "squirrel.yaml 和 squirrel.custom.yaml" : "squirrel.custom.yaml"
                Text(
                    verbatim: "\(files) 里有 \(offer.conversion.entries.count) 项设置，中书照常读取。"
                        + "转换会把它们写进 scribe.custom.yaml，以后都在这里修改。鼠须管的文件不会改动，删掉这些条目就回到原样。"
                )
                .fixedSize(horizontal: false, vertical: true)
                Button("查看并转换…", action: open)
                    .disabled(model.conversionUnavailableReason != nil)
                    .help(model.conversionUnavailableReason ?? "")
            }
            .padding(.vertical, 4)
        }
    }
}

/// What the conversion writes, before it writes it.
private struct ConversionSheet: View {
    var offer: ConversionOffer
    var cancel: () -> Void
    var convert: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("转换成中书的格式")
                .font(.title2)
            List {
                ForEach(offer.sections) { section in
                    Section(section.group.title) {
                        ForEach(section.rows) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                LabeledContent {
                                    Text(verbatim: row.value)
                                        .textSelection(.enabled)
                                } label: {
                                    Text(verbatim: row.path)
                                        .font(.callout.monospaced())
                                }
                                if let note = row.note {
                                    Text(verbatim: note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !offer.unconverted.isEmpty {
                    Section("仍由鼠须管的文件决定") {
                        ForEach(offer.unconverted, id: \.self) { path in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: path)
                                    .font(.callout.monospaced())
                                Text("中书的格式没法写“不设置”，保留鼠须管的文件它就照常生效")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Text("转换后 scribe.custom.yaml 优先。之后再改 squirrel.custom.yaml 里的同一项不会生效，请在这里改。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("转换", action: convert)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 600, minHeight: 520)
    }
}

/// One setting with its markers: edited, 恢复默认, what is wrong with it or
/// locks it, and where its value comes from.
private struct SettingRow<Content: View>: View {
    var model: LooksModel
    var path: String
    @ViewBuilder var content: (LooksRow) -> Content
    @State private var showingDetails = false

    var body: some View {
        let row = model.row(path)
        VStack(alignment: .leading, spacing: 7) {
            content(row).frame(maxWidth: .infinity).disabled(row.lockReason != nil)
            if let problem = row.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
            }
            if let reason = row.lockReason {
                Label(reason, systemImage: "lock").font(.caption).foregroundStyle(.secondary)
            }
            if row.isEdited || row.canReset || !row.notes.isEmpty {
                HStack(spacing: 9) {
                    if row.isEdited { SettingsBadge(title: "已修改") }
                    if !row.notes.isEmpty {
                        Button {
                            showingDetails.toggle()
                        } label: {
                            Label("配置来源", systemImage: "info.circle").font(.caption)
                        }.buttonStyle(.link).foregroundStyle(.secondary)
                            .popover(isPresented: $showingDetails) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("这项设置由哪里决定").font(.headline)
                                    ForEach(row.notes, id: \.self) { Text($0).font(.callout) }
                                }.padding(18).frame(width: 320)
                            }
                    }
                    if row.canReset {
                        Button("恢复默认") { model.reset(path) }.buttonStyle(.link).font(.caption)
                    }
                    Spacer()
                }
            }
        }
    }
}

private struct ThemeSection: View {
    var model: LooksModel
    @State private var deleting: ThemeInfo?

    var body: some View {
        SettingsCard(title: "主题配色") {
            SettingRow(model: model, path: LooksModel.themePath) { row in
                SettingsFieldRow(title: "浅色主题") {
                    Picker("浅色主题", selection: Binding(get: { row.value }, set: model.selectTheme)) {
                        options(including: row.value)
                    }
                    .labelsHidden().frame(width: 220)
                    .help(theme(row.value)?.author ?? "")
                }
            }
            if theme(model.lightThemeID)?.hasDark == true {
                Text("这个主题自带深色配色")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SettingRow(model: model, path: LooksModel.darkThemePath) { row in
                SettingsFieldRow(title: "深色主题") {
                    Picker("深色主题", selection: Binding(get: { row.value }, set: { model.selectDarkTheme($0.isEmpty ? nil : $0) })) {
                        Text("跟随浅色主题").tag("")
                        options(including: row.value)
                    }
                    .labelsHidden().frame(width: 220)
                    .help(theme(row.value)?.author ?? "")
                }
            }
            if let notice = model.copyNotice {
                HStack {
                    SettingsHint(text: notice)
                    Spacer(minLength: 12)
                    Button("撤销", action: model.undoCopies)
                    Button("知道了", action: model.dismissCopyNotice)
                }
            }
            ForEach(selectedCopies) { copy in
                SettingsFieldRow(title: "「\(title(copy))」是你的自定义副本") {
                    Button("删除…") { deleting = copy }
                }
            }
        }
        .confirmationDialog(
            deleting.map { "删除「\(title($0))」？" } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { copy in
            Button("删除", role: .destructive) { model.deleteCopy(copy.id) }
        } message: { _ in
            Text("会改回原来的主题，保存后生效。")
        }
    }

    private var selectedCopies: [ThemeInfo] {
        model.themes.filter { [model.lightThemeID, model.darkThemeID].contains($0.id) && model.canDeleteCopy($0.id) }
    }

    /// The listed themes, plus the current one if the list lacks it.
    @ViewBuilder private func options(including id: String) -> some View {
        ForEach(model.themes) { theme in
            Text(verbatim: title(theme)).tag(theme.id)
        }
        if !id.isEmpty, theme(id) == nil {
            Text(verbatim: id).tag(id)
        }
    }

    private func theme(_ id: String) -> ThemeInfo? {
        model.themes.first { $0.id == id }
    }

    private func title(_ theme: ThemeInfo) -> String {
        if case .native = theme.origin {
            return "系统"
        }
        return theme.name ?? theme.id
    }
}

private struct WindowSection: View {
    var model: LooksModel

    var body: some View {
        SettingsCard(title: "排列与显示") {
            choice("appearance/layout", [("纵向排列", "stacked"), ("横向排列", "linear")])
            choice("appearance/orientation", [("横写", "horizontal"), ("竖写", "vertical")])
            choice("appearance/status_message", [("完整", "long"), ("简短", "short"), ("混合", "mix")])
            ForEach(LooksField.all.filter { $0.kind == .flag }) { field in
                SettingRow(model: model, path: field.path) { row in
                    SettingsFieldRow(title: field.title) {
                        Toggle(
                            field.title,
                            isOn: Binding(get: { row.value == "true" }, set: { model.set(field.path, AppearanceEdits.flag($0)) })
                        )
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini).accessibilityLabel(field.title)
                    }
                }
            }
        }
    }

    private func choice(_ path: String, _ options: [(title: String, value: String)]) -> some View {
        let title = LooksField.field(path)?.title ?? ""
        return SettingRow(model: model, path: path) { row in
            SettingsFieldRow(title: title) {
                Picker(title, selection: Binding(get: { row.value }, set: { model.set(path, .scalar($0)) })) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
                }.labelsHidden().frame(width: 180)
            }
        }
    }
}

private struct TextSection: View {
    var model: LooksModel

    var body: some View {
        SettingsCard(title: "字体与文字") {
            TypedRow(model: model, path: "appearance/font/face", prompt: "系统字体")
            NumberRow(model: model, path: "appearance/font/size")
            NumberRow(model: model, path: "appearance/label_font/size")
            NumberRow(model: model, path: "appearance/comment_font/size")
            TypedRow(model: model, path: "appearance/candidate_format", prompt: "[label]. [candidate] [comment]")
        }
    }
}

private struct SizeSection: View {
    var model: LooksModel

    var body: some View {
        SettingsDisclosure(title: "间距与细节", subtitle: "圆角、内边距、阴影和透明度") {
            ForEach(
                ["corner_radius", "highlight_corner_radius", "line_spacing", "preedit_spacing", "padding/horizontal", "padding/vertical", "shadow_size"],
                id: \.self
            ) { NumberRow(model: model, path: "appearance/\($0)") }
            SettingRow(model: model, path: "appearance/alpha") { row in
                let alpha = Double(row.value) ?? 1
                SettingsFieldRow(title: "不透明度") {
                    HStack {
                        Slider(
                            value: Binding(
                                get: { alpha },
                                set: { value in
                                    model.set("appearance/alpha", AppearanceEdits.number((value * 100).rounded() / 100))
                                }), in: 0...1)
                        Text(verbatim: String(format: "%.2f", alpha))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
    }
}

/// Raw text is kept in the model, including incomplete or invalid input.
private struct NumberRow: View {
    var model: LooksModel
    var path: String

    var body: some View {
        if let field = LooksField.field(path), case .number(let range) = field.kind {
            SettingRow(model: model, path: path) { row in
                SettingsFieldRow(title: field.title) {
                    HStack(spacing: 4) {
                        TextField(field.title, text: Binding(
                            get: { row.text },
                            set: { if $0 != model.row(path).text { model.setField(path, text: $0) } }))
                            .labelsHidden().accessibilityLabel(field.title)
                            .multilineTextAlignment(.trailing).frame(width: 70)
                        Stepper(field.title, value: Binding(
                            get: { min(max(Double(row.value) ?? 0, range.lowerBound), range.upperBound) },
                            set: { model.set(path, AppearanceEdits.number($0)) }), in: range, step: 1)
                            .labelsHidden().accessibilityLabel("调整\(field.title)")
                    }.accessibilityElement(children: .contain)
                }
            }
        }
    }
}

private struct TypedRow: View {
    var model: LooksModel
    var path: String
    var prompt: String

    var body: some View {
        let title = LooksField.field(path)?.title ?? ""
        SettingRow(model: model, path: path) { row in
            SettingsFieldRow(title: title) {
                TextField(title, text: Binding(
                    get: { row.text },
                    set: { if $0 != model.row(path).text { model.setField(path, text: $0) } }), prompt: Text(verbatim: prompt))
                    .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 220)
                    .accessibilityLabel(title)
            }
        }
    }
}
