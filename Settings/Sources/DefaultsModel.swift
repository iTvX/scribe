import AppKit
import Foundation
import Observation
import ScribeConfig
import ScribeCore

/// The default.yaml settings the 方案 and 快捷键 pages edit. One model for
/// both, since both save to default.custom.yaml: a save on one page leaves
/// the other page's unsaved edits in place.
@MainActor @Observable
final class DefaultsModel {
    /// A selected schema. Its node keeps keys besides `schema`, such as `case`.
    struct SchemaItem: Identifiable, Equatable {
        let id = UUID()
        var node: ConfigNode

        var schemaID: String { node.string(at: "schema") ?? "" }

        static func == (lhs: SchemaItem, rhs: SchemaItem) -> Bool {
            lhs.node == rhs.node
        }
    }

    typealias Status = SaveStatus

    enum Page { case schemas, shortcuts }

    let directories: SettingsDirectories
    /// Nil until loaded, or when loading failed and there were no edits to keep.
    private(set) var loaded: RimeDefaults?
    /// Why the files could not be read, or nil.
    private(set) var loadError: String?
    /// Why changes cannot be saved, such as a missing Scribe, or nil.
    private(set) var readOnlyReason: String?
    /// The file that keeps them from being saved, where it is one file.
    private(set) var readOnlyFile: URL?
    /// The files both pages show, as they were when read.
    @ObservationIgnored private var stamps: FileStamps?
    private(set) var catalog: [SchemaInfo] = []
    private(set) var activeSchema: String?
    private(set) var overrides: [SchemaOverride] = []
    private(set) var statuses: [Page: Status] = [:]
    /// What the file held for a page's keys when its edits began, where
    /// that differs from what is loaded now: a page keeps its edits through
    /// a reload for the other page, a quit or an update, and must not then
    /// save over values another program wrote meanwhile.
    private var editBases: [Page: PageValues] = [:]
    /// Pages whose edits began on values no longer known, restored from an
    /// older draft after the file changed: they save only after 撤销修改.
    private var unknownBases: Set<Page> = []

    /// The values of one page's keys.
    enum PageValues: Equatable {
        case schemas(DefaultsDraft.Schemas)
        case shortcuts(DefaultsDraft.Shortcuts)
    }

    var schemaItems: [SchemaItem] = []
    var pageSize = DefaultsModel.defaultPageSize
    var hotkeys: [String] = []
    var switchKey: [String: String] = [:]

    /// librime's page size when default.yaml sets none.
    static let defaultPageSize = 5
    static let switchKeyNames = ["Shift_L", "Shift_R", "Control_L", "Control_R", "Caps_Lock", "Eisu_toggle"]

    /// plum's rime-install from the Scribe.app whose shared data Settings
    /// uses, installing into the user directory.
    var plum: PlumCommand? {
        directories.shared.flatMap { PlumCommand(sharedDirectory: $0, userDirectory: directories.user) }
    }

    init(directories: SettingsDirectories) {
        self.directories = directories
    }

    // MARK: - Loading

    /// Reads everything from the user directory, keeping the unsaved edits of
    /// `keeping` (the page that did not save), if it has any. A page without
    /// edits shows what the file holds now.
    func load(keeping page: Page? = nil) {
        load(keeping: page.map { [$0] } ?? [])
    }

    /// Reads the files again, for 重新读取 and after another program changed
    /// them. Unsaved edits stay, and so does what the last save said, unless
    /// it was an error that reading again settles.
    func reload() {
        let said = statuses.filter { !$0.value.isError || hasEdits($0.key) }
        load(keeping: [.schemas, .shortcuts])
        statuses = said
    }

    /// Whether what the pages show may no longer be what the files hold.
    var isOutdated: Bool {
        stamps.map { $0 != FileStamps(of: files) } == true
            || SchemaCatalog.activeSchema(userDirectory: directories.user) != activeSchema
    }

    /// Everything `load` reads but user.yaml, which changes all the time.
    private var files: [URL] {
        let manager = FileManager.default
        let roots = [directories.user, directories.shared].compactMap(\.self)
        let schemas = roots.flatMap { root in
            ((try? manager.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? [])
                .filter { $0.hasSuffix(".schema.yaml") }.map { root.appending(path: $0) }
        }
        let selected = (loaded?.schemaIDs ?? []).flatMap { ["\($0).custom.yaml", "build/\($0).schema.yaml"] }
        return roots.map { $0.appending(path: "default.yaml") } + schemas
            + (["default.custom.yaml", "build/default.yaml"] + selected).map { directories.user.appending(path: $0) }
    }

    private func load(keeping pages: Set<Page>) {
        let kept = (schemaItems, pageSize, hotkeys, switchKey)
        let keptPages = pages.filter(hasEdits)
        let keptBases = Dictionary(uniqueKeysWithValues: keptPages.map { ($0, base(of: $0)) })
        let keptUnknown = unknownBases.intersection(keptPages)
        editBases = [:]
        unknownBases = []
        statuses = statuses.filter { pages.contains($0.key) }
        readOnlyFile = nil
        // Before anything is read: a change while this reads is one more reason to read again.
        stamps = FileStamps(of: files)
        guard let shared = directories.shared else {
            loaded = nil
            loadError = "找不到中书，没法校验修改"
            readOnlyReason = loadError
            emit("Settings load failed: Scribe not found")
            return
        }
        catalog = SchemaCatalog.scan(userDirectory: directories.user, sharedDirectory: shared)
        activeSchema = SchemaCatalog.activeSchema(userDirectory: directories.user)
        do {
            let defaults = try RimeDefaults.load(userDirectory: directories.user, sharedDirectory: shared)
            loaded = defaults
            loadError = nil
            readOnlyReason = defaults.editProblem.map { Self.message(for: $0) }
            readOnlyFile = defaults.editProblem.flatMap { Self.file(for: $0, in: directories.user) }
        } catch {
            // Edits that stay are edits only beside what they began from.
            if keptPages.isEmpty { loaded = nil }
            loadError = Self.message(for: error)
            readOnlyReason = loadError
            readOnlyFile = Self.file(for: error, in: directories.user)
        }
        if let loaded {
            // The same schemas stay the same rows.
            if schemaItems.map(\.node) != loaded.schemaList.listItems {
                schemaItems = loaded.schemaList.listItems.map { SchemaItem(node: $0) }
            }
            pageSize = loaded.pageSize ?? Self.defaultPageSize
            hotkeys = loaded.switcherHotkeys
            switchKey = loaded.switchKey
        }
        for page in keptPages {
            switch page {
            case .schemas: (schemaItems, pageSize) = (kept.0, kept.1)
            case .shortcuts: (hotkeys, switchKey) = (kept.2, kept.3)
            }
            editBases[page] = keptBases[page] ?? nil
        }
        unknownBases = keptUnknown
        // The schemas selected now also have files.
        stamps = stamps?.covering(files)
        overrides = SchemaCatalog.overrides(
            for: schemaItems.map(\.schemaID), userDirectory: directories.user, sharedDirectory: shared)
        emit(loadSummary)
    }

    private var loadSummary: String {
        guard let loaded, loadError == nil else { return "Settings load failed: \(loadError ?? "")" }
        return "Settings loaded: schemas \(loaded.schemaIDs.joined(separator: ", "))"
            + "; page size \(loaded.pageSize.map(String.init) ?? "default")"
            + "; hotkeys \(loaded.switcherHotkeys.joined(separator: ", "))"
            + "; switch keys \(loaded.switchKey.count)"
            + "; catalog \(catalog.count) schemas; active \(activeSchema ?? "none"); overrides \(overrides.count)"
            + "; default.custom.yaml \(loaded.customText == nil ? "absent" : "present")"
            + (readOnlyReason.map { "; read-only: \($0)" } ?? "")
            + "; user \(directories.user.path(percentEncoded: false))"
            + "; shared \(directories.shared?.path(percentEncoded: false) ?? "none"); live \(directories.isLive)"
    }

    // MARK: - Edits

    var schemaList: ConfigNode { .list(schemaItems.map(\.node)) }

    /// Compares what the page shows: the file can have something else than a
    /// list there, or nothing, which shows no schemas either.
    private func hasEditedSchemas(_ loaded: RimeDefaults) -> Bool {
        schemaItems.map(\.node) != loaded.schemaList.listItems
    }

    func hasEdits(_ page: Page) -> Bool {
        guard let loaded else { return false }
        switch page {
        case .schemas:
            return hasEditedSchemas(loaded) || pageSize != (loaded.pageSize ?? Self.defaultPageSize)
        case .shortcuts:
            return hotkeys != loaded.switcherHotkeys || switchKey != loaded.switchKey
        }
    }

    func addSchema(_ id: String) {
        guard !schemaItems.contains(where: { $0.schemaID == id }) else { return }
        schemaItems.append(SchemaItem(node: ["schema": .scalar(id)]))
    }

    func removeSchema(_ item: SchemaItem) {
        guard schemaItems.count > 1 else { return }
        schemaItems.removeAll { $0.id == item.id }
    }

    /// Adds a recorded key; returns why not, if it cannot be added.
    func addHotkey(_ name: String) -> String? {
        guard !hotkeys.contains(name) else { return "\(KeySymbols.display(name)) 已经在列表里了" }
        hotkeys.append(name)
        return nil
    }

    func removeHotkey(_ name: String) {
        guard hotkeys.count > 1 else { return }
        hotkeys.removeAll { $0 == name }
    }

    /// Sets a switch key's action; "noop" for a key the file never had leaves it out.
    func setSwitchKey(_ key: String, to action: String) {
        if action == "noop" && loaded?.switchKey[key] == nil {
            switchKey.removeValue(forKey: key)
        } else {
            switchKey[key] = action
        }
    }

    /// The keys the 中英切换 section lists: the usual ones, then any others.
    var switchKeyRows: [String] {
        Self.switchKeyNames + switchKey.keys.filter { !Self.switchKeyNames.contains($0) }.sorted()
    }

    func name(ofSchema id: String) -> String {
        catalog.first { $0.id == id }?.name ?? id
    }

    // MARK: - Saving

    static func values(of page: Page, in defaults: RimeDefaults) -> PageValues {
        switch page {
        case .schemas:
            .schemas(.init(nodes: defaults.schemaList.listItems, pageSize: defaults.pageSize ?? defaultPageSize))
        case .shortcuts:
            .shortcuts(.init(hotkeys: defaults.switcherHotkeys, switchKey: defaults.switchKey))
        }
    }

    /// What a page's edits began on: its kept base, or what is loaded now.
    private func base(of page: Page) -> PageValues? {
        editBases[page] ?? loaded.map { Self.values(of: page, in: $0) }
    }

    func revert(_ page: Page) {
        load(keeping: page == .schemas ? .shortcuts : .schemas)
    }

    func save(_ page: Page) {
        guard let loaded, let shared = directories.shared, readOnlyReason == nil else { return }
        if unknownBases.contains(page) || editBases[page].map({ $0 != Self.values(of: page, in: loaded) }) == true {
            // Another program changed this page's keys after its edits began.
            emit("Settings save refused: \(page) changed on disk since its edits began")
            statuses[page] = Status(message: Self.message(for: .changedOnDisk), isError: true,
                                    file: directories.user.appending(path: "default.custom.yaml").resolvingSymlinksInPath())
            return
        }
        var changes: [PatchChange] = []
        switch page {
        case .schemas:
            if hasEditedSchemas(loaded) {
                changes.append(.set("schema_list", schemaList))
            }
            if pageSize != (loaded.pageSize ?? Self.defaultPageSize) {
                changes.append(.set("menu/page_size", .scalar(String(pageSize))))
            }
        case .shortcuts:
            if hotkeys != loaded.switcherHotkeys {
                changes.append(.set("switcher/hotkeys", .list(hotkeys.map { .scalar($0) })))
            }
            if switchKey != loaded.switchKey {
                changes.append(.set("ascii_composer/switch_key", .map(switchKey.mapValues { .scalar($0) })))
            }
        }
        guard !changes.isEmpty else { return }

        let writer = CustomPatchWriter(userDirectory: directories.user, sharedDirectory: shared)
        let keys = changes.map { if case .set(let key, _) = $0 { key } else { "" } }
        do {
            let result = try writer.save("default", changes: changes, expectedOriginal: loaded.customText)
            let (message, posted) = directories.announce(result, reload: .everything)
            emit("Settings saved default.custom.yaml: set \(keys.joined(separator: ", "))"
                 + "; superseded \(result.supersededKeys.joined(separator: ", ")); file \(result.file.path(percentEncoded: false))"
                 + "; posted reload \(posted)")
            load(keeping: page == .schemas ? .shortcuts : .schemas)
            statuses[page] = Status(message: message, isError: false)
        } catch {
            emit("Settings save failed: \(error)")
            statuses[page] = Status(message: Self.message(for: error), isError: true,
                                    file: directories.user.appending(path: "default.custom.yaml").resolvingSymlinksInPath())
        }
    }

    /// Capture only dirty pages; the other page is reloaded from disk by the receiver.
    func draft() -> DefaultsDraft? {
        guard let loaded, hasEdits(.schemas) || hasEdits(.shortcuts) else { return nil }
        func knownBase(_ page: Page) -> PageValues? {
            hasEdits(page) && !unknownBases.contains(page) ? base(of: page) : nil
        }
        var schemasBase: DefaultsDraft.Schemas?
        var shortcutsBase: DefaultsDraft.Shortcuts?
        if case .schemas(let values) = knownBase(.schemas) { schemasBase = values }
        if case .shortcuts(let values) = knownBase(.shortcuts) { shortcutsBase = values }
        return DefaultsDraft(
            original: loaded.customText,
            schemas: hasEdits(.schemas) ? .init(nodes: schemaItems.map(\.node), pageSize: pageSize) : nil,
            shortcuts: hasEdits(.shortcuts) ? .init(hotkeys: hotkeys, switchKey: switchKey) : nil,
            schemasBase: schemasBase, shortcutsBase: shortcutsBase, hasBases: true)
    }

    func restore(_ draft: DefaultsDraft) throws {
        guard let current = loaded else { throw SettingsHandoffError.cannotRestore }
        if let schemas = draft.schemas {
            schemaItems = schemas.nodes.map { SchemaItem(node: $0) }
            pageSize = schemas.pageSize
        }
        if let shortcuts = draft.shortcuts {
            hotkeys = shortcuts.hotkeys
            switchKey = shortcuts.switchKey
        }
        editBases = [:]
        unknownBases = []
        // The file can have these values by now.
        guard hasEdits(.schemas) || hasEdits(.shortcuts) else { return }
        // Keep the pre-update conflict baseline. Reloading it here would silently
        // authorize overwriting edits made by another program during installation.
        loaded?.customText = draft.original
        // And each page's, which outlives a 撤销修改 on the other page. A
        // draft without bases, from before 0.2.8, has them only if the file
        // is unchanged since.
        let unchanged = current.customText == draft.original
        let bases = [
            (Page.schemas, draft.schemasBase.map(PageValues.schemas)),
            (.shortcuts, draft.shortcutsBase.map(PageValues.shortcuts)),
        ]
        for (page, base) in bases where hasEdits(page) {
            if let base {
                editBases[page] = base
            } else if draft.hasBases == true || !unchanged {
                unknownBases.insert(page)
            }
        }
    }

    // MARK: - Messages

    static func message(for error: PatchSaveError, file: String = "default.custom.yaml") -> String {
        switch error {
        case .changedOnDisk:
            "\(file) 在读取之后被改过了，没有保存。点「撤销修改」重新读取。"
        case .externalLink(let target):
            "\(file) 链接到中书目录外的 \(target.path)，当前只读。请先把链接替换为独立文件，再重新读取，避免修改其他程序的配置。"
        case .concurrentWrite(let backup):
            "替换文件时检测到其他程序的修改，两个版本均已保留。请比较当前文件与 \(backup.path)，处理后再重新读取。"
        case .notUTF8:
            "\(file) 不是 UTF-8 编码，没法安全地修改"
        case .engineBusy:
            "librime 正在忙，稍后再试。"
        case .syntaxError(let broken):
            // Its own file name: on 外观 it can be squirrel.custom.yaml.
            "\(broken.name) \(broken.tabLine.map { "第 \($0) 行用了 Tab 缩进" } ?? "有语法错误")，整个文件没有生效，这里显示的是没有它时的设置。改好这个文件后，点「重新读取」。"
        case .unsupportedLayout(let line, let reason):
            "\(file) 第 \(line) 行\(reason.title)，没法安全地修改。"
        case .unreadable:
            "librime 读不了修改后的文件，没有保存。"
        case .unexpectedKeys(let expected, let actual):
            "修改后的补丁项不对：应为 \(expected.joined(separator: "、"))，实际是 \(actual.joined(separator: "、"))。"
        case .topLevelChanged(let key):
            "修改会改到 patch 以外的 \(key)，没有保存。"
        case .deployFailed(let reason):
            "部署检查失败：\(reason)"
        case .notEffective(let key, let expected, let actual):
            "\(key) 部署后不是想要的值：想要 \(expected.summary)，实际是 \(actual.summary)。没有保存。"
        case .writeFailed(let reason):
            "写入失败：\(reason)"
        }
    }

    /// The file that an error about reading or editing is about, if it is one
    /// that the user can change.
    static func file(for error: PatchSaveError, named name: String = "default.custom.yaml", in directory: URL) -> URL? {
        switch error {
        case .syntaxError(let broken): directory.appending(path: broken.name)
        case .externalLink, .notUTF8, .unsupportedLayout: directory.appending(path: name)
        default: nil
        }
    }

    /// Prints a line to stdout right away and logs it, so a smoke test can follow along.
    private func emit(_ line: String) {
        Log.settings.notice("\(line, privacy: .public)")
        print(line)
        fflush(nil)
    }
}

extension UnsupportedLayout {
    var title: String {
        switch self {
        case .flowPatch: "的 patch 写在一行的花括号里"
        case .tabIndentation: "用了 Tab 缩进"
        case .anchorOrAlias: "用了锚点或别名（& 或 *）"
        case .tag: "用了 ! 标签"
        case .duplicateKey: "的键重复了"
        case .complexKey: "用了 ? 复杂键"
        case .multipleDocuments: "开始了第二个 YAML 文档"
        case .indentedPatch: "的 patch 没有顶格写"
        case .inconsistentIndentation: "的缩进和其他补丁项不一致"
        case .invalidEntry: "不是「键: 值」的写法"
        }
    }
}

extension ConfigNode {
    var listItems: [ConfigNode] {
        if case .list(let items) = self { items } else { [] }
    }

    /// A short, readable rendering for messages.
    var summary: String {
        switch self {
        case .null: "（空）"
        case .scalar(let value): value
        case .list(let items): "[" + items.map(\.summary).joined(separator: ", ") + "]"
        case .map(let map):
            "{" + map.keys.sorted().map { "\($0): \(map[$0]?.summary ?? "")" }.joined(separator: ", ") + "}"
        }
    }
}
