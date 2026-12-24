import Foundation
import Observation
import ScribeConfig

/// 外观: the candidate window settings in scribe.custom.yaml. Never writes
/// squirrel.custom.yaml.
///
/// `AppearanceEditor` decides where an edit goes; this adds typed text, what
/// the page says, loading and saving. Everything a view reads is stored and
/// changes at most once per edit.
@MainActor @Observable
final class LooksModel {
    let directories: SettingsDirectories
    /// Nil until loaded, or when loading failed and there were no edits to keep.
    private(set) var settings: AppearanceSettings?
    private(set) var loadError: String?
    /// Why changes cannot be saved, or nil.
    private(set) var readOnlyReason: String?
    /// The file that keeps them from being saved, where it is one file.
    private(set) var readOnlyFile: URL?
    /// The files the page shows, as they were when read.
    @ObservationIgnored private var stamps: FileStamps?
    private(set) var schemaID: String?
    private(set) var schemaName: String?
    private(set) var status: SaveStatus?
    /// Set when a conversion found the file changed: the page reloads when it opens again.
    private(set) var needsReload = false
    /// The selected themes that do not exist, for light and for dark mode, as
    /// the files have them. They stay to be chosen while the page is edited.
    private(set) var missingThemes: [Bool: String] = [:]

    /// The light and dark looks with the edits applied, as a save gives them.
    private(set) var preview: Appearance?
    /// By path: `LooksField.all`, "appearance/theme" and "appearance/dark_theme".
    private(set) var rows: [String: LooksRow] = [:]
    /// The themes to choose from, unsaved copies included.
    private(set) var themes: [ThemeInfo] = []
    /// Their short names, by ID.
    private(set) var themeNames: [String: String] = [:]
    /// That an edit just made copies of themes, until it is dismissed, saved
    /// or another theme is selected. `undoCopies` takes them back.
    private(set) var copyNotice: String?
    private(set) var hasEdits = false
    /// Whether an unsaved edit is about the themes and shows in no row: other
    /// ones are selected, or a copy that is not selected is deleted.
    private(set) var isThemeEdited = false
    /// The fields whose text cannot be saved, in page order.
    private(set) var invalidFields: [LooksField] = []
    /// The offer when Squirrel-format settings could move to scribe.custom.yaml.
    private(set) var conversionOffer: ConversionOffer?

    /// Each theme's looks as if it were selected; see `updateThumbnails`.
    private(set) var thumbnails: [String: Appearance] = [:]
    /// Changes when the thumbnails are out of date, not when another theme is selected.
    private(set) var thumbnailVersion = 0
    @ObservationIgnored private var drawnThumbnailVersion = 0
    /// The drawn thumbnails, kept for the next time the page opens.
    @ObservationIgnored let themePictures = ThemePictures()

    private var editor: AppearanceEditor?
    /// What was typed, where it is not simply the value: text that cannot be
    /// saved, or another way to write it such as "16.".
    private(set) var fieldDrafts: [String: SettingsFieldDraft] = [:]
    /// The rows with a menu whose text field was opened or typed in; see
    /// `LooksRow.isFieldOpen`.
    @ObservationIgnored private var openFields: Set<String> = []
    /// Counts the edits made below the gallery, which may give it another
    /// tile; see `PinnedScroll`.
    private(set) var rowEdits = 0
    /// The typed text from before the edit that made the latest copies.
    @ObservationIgnored private var draftsBeforeCopies: [String: SettingsFieldDraft] = [:]
    /// Whether `status` is about `invalidFields`, and goes when they do.
    @ObservationIgnored private var statusIsAboutFields = false
    @ObservationIgnored private var gallery: ThemeGallery?

    static let themePath = "appearance/theme"
    static let darkThemePath = "appearance/dark_theme"
    private static let formatPath = "appearance/candidate_format"

    init(directories: SettingsDirectories) {
        self.directories = directories
    }

    var edits: AppearanceEdits { editor?.edits ?? AppearanceEdits() }
    var hasInvalidFields: Bool { !invalidFields.isEmpty }

    func load(activeSchema: String?, schemaName: String?) {
        schemaID = activeSchema
        self.schemaName = schemaName
        needsReload = false
        status = nil
        statusIsAboutFields = false
        fieldDrafts = [:]
        openFields = []
        missingThemes = [:]
        editor = nil
        settings = nil
        conversionOffer = nil
        readOnlyFile = nil
        // Before anything is read: a change while this reads is one more reason to read again.
        stamps = FileStamps(of: files)
        defer { refresh() }
        guard let shared = directories.shared else {
            loadError = "找不到中书，没法读取和校验外观"
            readOnlyReason = loadError
            emit("Appearance load failed: Scribe not found")
            return
        }
        do {
            let settings = try AppearanceSettings.load(userDirectory: directories.user, sharedDirectory: shared, schemaID: activeSchema)
            self.settings = settings
            let editor = AppearanceEditor(settings: settings)
            self.editor = editor
            for (isDark, id) in [(false, editor.lightThemeID), (true, editor.darkThemeID)] {
                if let id, !editor.themes.contains(where: { $0.id == id }) { missingThemes[isDark] = id }
            }
            conversionOffer = settings.conversion.flatMap {
                $0.isEmpty ? nil : ConversionOffer(conversion: $0, themes: settings.themes)
            }
            loadError = nil
            readOnlyReason = settings.editProblem.map { DefaultsModel.message(for: $0, file: "scribe.custom.yaml") }
            readOnlyFile = settings.editProblem.flatMap { DefaultsModel.file(for: $0, named: "scribe.custom.yaml", in: directories.user) }
            let appearance = editor.appearance
            emit(
                "Appearance loaded: \(settings.themes.count) themes; light \(appearance.light.colorSchemeID ?? "native")"
                    + "; dark \(appearance.dark?.colorSchemeID ?? "none"); diagnostics \(settings.diagnostics.count)"
                    + "; schema \(activeSchema ?? "none")\(settings.schemaStyle == nil ? "" : " with style")"
                    + "; scribe.custom.yaml \(settings.customText == nil ? "absent" : "\(settings.customKeys.count) entries")"
                    + "; conversion \(settings.conversion.map { $0.isEmpty ? "none" : "\($0.entries.count) entries" } ?? "unavailable")"
                    + (readOnlyReason.map { "; read-only: \($0)" } ?? "")
                    + "; live \(directories.isLive)")
        } catch {
            loadError = DefaultsModel.message(for: error, file: "scribe.custom.yaml")
            readOnlyReason = loadError
            readOnlyFile = DefaultsModel.file(for: error, named: "scribe.custom.yaml", in: directories.user)
            emit("Appearance load failed: \(error)")
        }
    }

    /// Reads the files again, for 重新读取 and after another program changed
    /// them. Unsaved edits stay, and so does what the last save said, unless
    /// it was an error that reading again settles.
    func reload(activeSchema: String?, schemaName: String?) {
        let said = status.flatMap { $0.isError ? nil : $0 }
        let (draft, open, before) = (draft(), openFields, settings)
        load(activeSchema: activeSchema, schemaName: schemaName)
        if let draft {
            // Edits that stay are edits only beside what they began from.
            if settings == nil { settings = before }
            try? restore(draft)
        }
        openFields.formUnion(open)
        refresh()
        if !hasEdits { status = said }
    }

    func reload() {
        reload(activeSchema: schemaID, schemaName: schemaName)
    }

    /// Whether what the page shows may no longer be what the files hold.
    var isOutdated: Bool { stamps.map { $0 != FileStamps(of: files) } == true }

    private var files: [URL] {
        let own = ["scribe.custom.yaml", "squirrel.custom.yaml"] + (schemaID.map { ["build/\($0).schema.yaml"] } ?? [])
        return own.map { directories.user.appending(path: $0) }
            + [directories.user, directories.shared].compactMap(\.self).flatMap { root in
                ["squirrel.yaml", "scribe.yaml"].map { root.appending(path: $0) }
            }
    }

    // MARK: - What the page shows

    func row(_ path: String) -> LooksRow {
        rows[path] ?? LooksRow(value: "", text: "", isEdited: false, canReset: false, notes: [])
    }

    /// The light theme's ID.
    var lightThemeID: String { row(Self.themePath).value }
    /// The dark theme's ID; nil when it follows the light theme.
    var darkThemeID: String? {
        let id = row(Self.darkThemePath).value
        return id.isEmpty ? nil : id
    }

    /// Whether a theme is the light or the dark one.
    func isSelected(_ id: String) -> Bool { id == lightThemeID || id == darkThemeID }

    /// What the gallery calls a theme.
    func themeName(_ id: String) -> String {
        themeNames[id] ?? id
    }

    /// Works out what the views read, after every change.
    private func refresh() {
        guard let editor else {
            preview = nil
            rows = [:]
            themes = []
            themeNames = [:]
            copyNotice = nil
            hasEdits = false
            isThemeEdited = false
            invalidFields = []
            gallery = nil
            thumbnails = [:]
            return
        }
        var rows: [String: LooksRow] = [:]
        for path in LooksField.all.map(\.path) + [Self.themePath, Self.darkThemePath] {
            let state = editor.row(path)
            var row = LooksRow(value: state.value, darkValue: state.darkValue, text: state.value,
                               isEdited: state.isEdited, canReset: state.canReset && readOnlyReason == nil, notes: notes(for: path, state))
            row.lockReason = state.lock.map(lockReason)
            if let field = LooksField.field(path) {
                row.text = field.text(for: state.value)
                if let draft = fieldDrafts[path] {
                    switch field.read(draft.text) {
                    case .problem(let problem):
                        row.problem = problem
                        row.text = draft.text
                        row.isEdited = true
                        row.canReset = true
                    case .value(let value) where state.darkValue == nil && Self.isSame(value, state.value, in: field):
                        row.text = draft.text
                    case .value:
                        // Never a number that is not in effect.
                        fieldDrafts.removeValue(forKey: path)
                    }
                }
            }
            row.isFieldOpen = openFields.contains(path) || path == Self.formatPath && (row.problem != nil || FormatMenu.preset(for: row.value) == nil)
            rows[path] = row
        }
        self.rows = rows
        preview = editor.appearance
        if themes != editor.themes {
            themes = editor.themes
            themeNames = ThemeTiles.names(of: themes)
        }
        invalidFields = LooksField.all.filter { rows[$0.path]?.problem != nil }
        hasEdits = !editor.edits.isEmpty || !invalidFields.isEmpty
        isThemeEdited = row(Self.themePath).isEdited || row(Self.darkThemePath).isEdited || editor.edits.pending.keys.contains { path in
            let parts = path.split(separator: "/")
            return parts.count > 1 && parts[0] == "themes" && !isSelected(String(parts[1]))
        }
        if editor.newCopies == nil { copyNotice = nil }
        if statusIsAboutFields, invalidFields.isEmpty {
            status = nil
            statusIsAboutFields = false
        }
        // 已保存 is about the last save; an error stays until the next one.
        if hasEdits, status?.isError == false { status = nil }
        if gallery != editor.gallery {
            gallery = editor.gallery
            thumbnailVersion += 1
        }
    }

    private static func isSame(_ a: String, _ b: String, in field: LooksField) -> Bool {
        if case .candidateFormat = field.kind { return CandidateFormat(a) == CandidateFormat(b) }
        return a == b
    }

    private func lockReason(_ lock: AppearanceEditor.Lock) -> String {
        let schema = schemaName ?? schemaID ?? ""
        return switch lock {
        case .schemaSetsKey: "当前方案「\(schema)」自己设了这一项"
        case .schemaChoosesTheme: "当前方案「\(schema)」指定了主题，主题自己设了这一项"
        }
    }

    private func notes(for path: String, _ row: AppearanceEditor.Row) -> [String] {
        var notes: [String] = []
        if case .insideEntry(let entry)? = settings?.provenance(of: path) {
            notes.append("在 scribe.custom.yaml 的 \(entry) 里设置")
        }
        if row.lock == nil, !row.copiesFirst.isEmpty {
            notes.append("当前主题\(Self.quoted(row.copiesFirst))自己设了这一项，修改时会自动建立自定义副本，原主题不变")
        }
        return notes
    }

    private static func quoted(_ names: [String]) -> String {
        names.map { "「\($0)」" }.joined(separator: "和")
    }

    // MARK: - Edits

    /// Everything that changes the editor goes through here, with the text
    /// that was typed, if any.
    private func edit(typing draft: (path: String, text: SettingsFieldDraft)? = nil, _ change: (inout AppearanceEditor) -> Void) {
        guard var editor, readOnlyReason == nil else { return }
        let copies = editor.newCopies
        change(&editor)
        self.editor = editor
        if let made = editor.newCopies, made != copies {
            draftsBeforeCopies = fieldDrafts
            noteCopies(of: made.originals)
        }
        if let draft { fieldDrafts[draft.path] = draft.text }
        refresh()
    }

    private func noteCopies(of originals: [String]) {
        copyNotice = "已为\(Self.quoted(originals))建立自定义副本，原主题不变"
    }

    /// Sets a style setting to a config value, or a theme by its ID. The edit
    /// shows at once in both looks: what a selected theme sets itself is
    /// changed in a copy of it. Values the page does not offer are ignored.
    func set(_ path: String, _ value: ConfigNode) {
        guard case .scalar(let text) = value else { return }
        switch path {
        case Self.themePath: selectTheme(text)
        case Self.darkThemePath: selectDarkTheme(text.isEmpty ? nil : text)
        default:
            guard let field = LooksField.field(path), field.accepts(text), row(path).lockReason == nil else { return }
            fieldDrafts.removeValue(forKey: path)
            openFields.remove(path)
            rowEdits += 1
            edit { $0.set(path, to: value) }
        }
    }

    /// Shows or hides the text field of a row with a menu, for 其他… and
    /// 自定义…. Hidden, it leaves the value as it is in effect.
    func setFieldOpen(_ path: String, _ isOpen: Bool) {
        guard readOnlyReason == nil else { return }
        rowEdits += 1
        if isOpen { openFields.insert(path) } else {
            openFields.remove(path)
            fieldDrafts.removeValue(forKey: path)
        }
        refresh()
    }

    /// Takes what is in a text field, finished or not. Text that stands for
    /// nothing stays in the field, with `LooksRow.problem`, and changes no value.
    func setField(_ path: String, text: String) {
        guard let field = LooksField.field(path), row(path).lockReason == nil, readOnlyReason == nil else { return }
        var draft = SettingsFieldDraft(text: text)
        if case .number(let range) = field.kind { (draft.minimum, draft.maximum) = (range.lowerBound, range.upperBound) }
        fieldDrafts.removeValue(forKey: path)
        openFields.insert(path)
        rowEdits += 1
        edit(typing: (path, draft)) { editor in
            if case .value(let value) = field.read(text) { editor.set(path, to: .scalar(value)) }
        }
    }

    /// 恢复默认: without the user's own value, also one only typed.
    func reset(_ path: String) {
        guard readOnlyReason == nil else { return }
        let isTheme = path == Self.themePath || path == Self.darkThemePath
        if isTheme { closeFields() } else {
            fieldDrafts.removeValue(forKey: path)
            openFields.remove(path)
            rowEdits += 1
        }
        edit { $0.reset(path) }
    }

    /// Another theme has values of its own.
    private func closeFields() {
        fieldDrafts = [:]
        openFields = []
    }

    func selectTheme(_ id: String) {
        guard id != lightThemeID, readOnlyReason == nil else { return }
        closeFields()
        edit { $0.selectTheme(id) }
    }

    /// Nil is 跟随浅色主题.
    func selectDarkTheme(_ id: String?) {
        guard id == nil || id != darkThemeID, readOnlyReason == nil else { return }
        closeFields()
        edit { $0.selectDarkTheme(id) }
    }

    /// 撤销 in the notice: as before the edit that made the copies.
    func undoCopies() {
        guard copyNotice != nil, readOnlyReason == nil else { return }
        fieldDrafts = draftsBeforeCopies
        openFields = Set(fieldDrafts.keys)
        rowEdits += 1
        edit { $0.undoCopies() }
    }

    func dismissCopyNotice() {
        copyNotice = nil
    }

    /// Whether 删除 applies to a theme: a copy the user's edits made.
    func canDeleteCopy(_ id: String) -> Bool {
        readOnlyReason == nil && editor?.canDeleteCopy(id) == true
    }

    /// Deletes a copy when saved; where it is selected, its original is again.
    func deleteCopy(_ id: String) {
        guard canDeleteCopy(id) else { return }
        closeFields()
        edit { $0.deleteCopy(id) }
    }

    /// Whether `thumbnails` are not of the current settings.
    var needsThumbnails: Bool { drawnThumbnailVersion != thumbnailVersion }

    /// Fills `thumbnails` away from the main thread. For a view's
    /// `.task(id: model.thumbnailVersion)`: a newer call replaces an older one.
    func updateThumbnails() async {
        guard let gallery else { return }
        let version = thumbnailVersion
        let ids = Set(themes.map(\.id) + [lightThemeID, darkThemeID].compactMap(\.self) + missingThemes.values)
        let work = Task.detached(priority: .userInitiated) {
            var looks: [String: Appearance] = [:]
            for id in ids where !Task.isCancelled { looks[id] = gallery.appearance(of: id) }
            return looks
        }
        let looks = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, version == thumbnailVersion else { return }
        thumbnails = looks
        drawnThumbnailVersion = version
    }

    /// What dark mode shows while it follows the light theme, for the picture
    /// of that choice. Worked out away from the main thread.
    func followingLook() async -> Appearance? {
        guard let editor, darkThemeID != nil else { return preview }
        return await Task.detached(priority: .userInitiated) {
            var editor = editor
            editor.selectDarkTheme(nil)
            return editor.appearance
        }.value
    }

    // MARK: - Saving

    func revert() {
        load(activeSchema: schemaID, schemaName: schemaName)
    }

    func save() {
        guard let settings, let editor, let shared = directories.shared, readOnlyReason == nil, hasEdits else { return }
        guard !hasInvalidFields else {
            let problems = invalidFields.compactMap { row($0.path).problem }.joined(separator: "；")
            status = SaveStatus(message: "还没有保存：\(problems)", isError: true)
            statusIsAboutFields = true
            return
        }
        let (changes, unusedCopies) = editor.changesToSave
        let leftOut = unusedCopies.isEmpty ? "" : "没有选用的\(Self.quoted(unusedCopies))没有保留"
        guard !changes.isEmpty else {
            revert()
            if !leftOut.isEmpty { status = SaveStatus(message: leftOut, isError: false) }
            return
        }
        let writer = CustomPatchWriter(userDirectory: directories.user, sharedDirectory: shared)
        do {
            var result = try writer.save("scribe", changes: changes, expectedOriginal: settings.customText)
            // A copy is one entry, whatever entries it was written with before.
            result.supersededKeys.removeAll { $0.hasPrefix("themes/") }
            var (message, posted) = directories.announce(result, reload: .frontend)
            if !leftOut.isEmpty { message += "。\(leftOut)" }
            let summary = changes.map { change -> String in
                switch change {
                case .set(let key, _): "set \(key)"
                case .remove(let key): "remove \(key)"
                }
            }
            emit(
                "Appearance saved scribe.custom.yaml: \(summary.joined(separator: ", ")); file \(result.file.path(percentEncoded: false)); posted reload \(posted)"
            )
            load(activeSchema: schemaID, schemaName: schemaName)
            status = SaveStatus(message: message, isError: false)
        } catch {
            emit("Appearance save failed: \(error)")
            status = SaveStatus(
                message: DefaultsModel.message(for: error, file: "scribe.custom.yaml"), isError: true,
                file: directories.user.appending(path: "scribe.custom.yaml").resolvingSymlinksInPath())
        }
    }

    // MARK: - Handing over to another window

    func draft() -> LooksDraft? {
        guard hasEdits, let editor else { return nil }
        return LooksDraft(original: editor.settings.customText, edits: editor.edits, fields: fieldDrafts, format: LooksDraft.currentFormat)
    }

    func restore(_ draft: LooksDraft) throws {
        guard let settings else { throw SettingsHandoffError.cannotRestore }
        var editor = AppearanceEditor(settings: settings, edits: draft.edits)
        if draft.format == nil { editor.adoptOlderEdits() }
        // A save compares the file with what these edits began from.
        editor.expectFile(draft.original)
        fieldDrafts = draft.fields.filter { LooksField.field($0.key) != nil }
        openFields = Set(fieldDrafts.keys)
        self.settings?.customText = draft.original
        self.editor = editor
        if let made = editor.newCopies {
            draftsBeforeCopies = [:]
            noteCopies(of: made.originals)
        }
        refresh()
    }

    // MARK: - Converting

    /// Why 查看并转换 is not available now, or nil.
    var conversionUnavailableReason: String? {
        ConversionOffer.unavailableReason(conversion: settings?.conversion, hasEdits: hasEdits, readOnlyReason: readOnlyReason)
    }

    /// Whether the user directory has its own squirrel.yaml besides squirrel.custom.yaml.
    var hasUserSquirrelYAML: Bool {
        FileManager.default.fileExists(atPath: directories.user.appending(path: "squirrel.yaml").path(percentEncoded: false))
    }

    /// Writes the conversion to scribe.custom.yaml. The Squirrel files stay as they are.
    func convert() {
        guard let settings, let shared = directories.shared, let offer = conversionOffer, conversionUnavailableReason == nil
        else { return }
        let writer = CustomPatchWriter(userDirectory: directories.user, sharedDirectory: shared)
        do {
            let result = try writer.save(
                "scribe", changes: offer.conversion.entries.map { .set($0.key, $0.value) },
                expectedOriginal: settings.customText)
            let (message, posted) = directories.announce(result, reload: .frontend)
            emit(
                "Appearance converted scribe.custom.yaml: \(offer.conversion.entries.count) entries"
                    + " (global \(offer.count(.general)), appearance \(offer.count(.appearance)), apps \(offer.count(.apps)), themes \(offer.count(.themes)))"
                    + "; unconverted \(offer.unconverted.count); file \(result.file.path(percentEncoded: false)); posted reload \(posted)")
            load(activeSchema: schemaID, schemaName: schemaName)
            status = SaveStatus(message: message, isError: false)
        } catch {
            emit("Appearance conversion failed: \(error)")
            var message = DefaultsModel.message(for: error, file: "scribe.custom.yaml")
            if error == .changedOnDisk {
                message = "scribe.custom.yaml 在读取之后被改过了，没有转换。请重新打开外观页再试。"
                needsReload = true
            }
            status = SaveStatus(
                message: message, isError: true,
                file: directories.user.appending(path: "scribe.custom.yaml").resolvingSymlinksInPath())
        }
    }

    /// -ScribeConvertOnLaunch: converts once without the sheet, only in an
    /// overridden user directory.
    func convertOnLaunch() {
        guard !directories.isLive else {
            emit("Convert on launch ignored: live directory")
            return
        }
        guard conversionOffer != nil else {
            emit("Convert on launch: nothing to convert")
            return
        }
        convert()
    }

    /// Reloads after a conversion found the file changed. Not over edits: a
    /// save finds out about the file by itself.
    func reloadIfNeeded() {
        guard needsReload, !hasEdits else { return }
        load(activeSchema: schemaID, schemaName: schemaName)
    }

    // MARK: - Messages

    static func message(for diagnostic: ConfigDiagnostic) -> String {
        switch diagnostic.problem {
        case .missingColor:
            "\(diagnostic.path) 没有值：# 开头的颜色要加引号"
        case .invalidColor(let value):
            "\(diagnostic.path) 的 \(value ?? "（列表或映射）") 不是 #RRGGBB 或 #RRGGBBAA 颜色"
        case .unknownTheme(let id):
            "\(diagnostic.path) 指定的主题 \(id) 不存在"
        case .invalidThemeID:
            "\(diagnostic.path) 这个主题 ID 中书不会使用（native、含 / 或 :，或以 @ 开头）"
        }
    }

    private func emit(_ line: String) {
        Log.settings.notice("\(line, privacy: .public)")
        print(line)
        fflush(nil)
    }
}
