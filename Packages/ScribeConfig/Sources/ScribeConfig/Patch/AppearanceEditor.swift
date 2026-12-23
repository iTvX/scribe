/// Edits the 外观 page's settings so that every edit shows: a key that the
/// selected theme sets itself is written into the user's own copy of that
/// theme, made on the spot, and any other key to `appearance`. What the page
/// reads is worked out once per change.
///
/// A copy is edited as one whole patch entry, `themes/<id>`, so a key can also
/// be taken out of it again, and what is previewed is what a save writes.
public struct AppearanceEditor: Sendable {
    /// Why an edit of a key could not show.
    public enum Lock: Equatable, Sendable {
        /// The current schema's `style` sets it.
        case schemaSetsKey
        /// The current schema chooses the theme, and that theme sets the key.
        case schemaChoosesTheme
    }

    /// One setting as the page shows it.
    public struct Row: Equatable, Sendable {
        /// What the light look shows, as config text such as "18" or "true".
        /// For the themes, the ID; empty for a dark theme that follows the light one.
        public var value: String
        /// What dark mode shows, if not the same. An edit changes both.
        public var darkValue: String?
        /// Whether an unsaved edit changed it.
        public var isEdited: Bool
        /// Whether 恢复默认 would change it, or give up an unsaved edit of it.
        public var canReset: Bool
        public var lock: Lock?
        /// The names of the themes that an edit makes copies of first.
        public var copiesFirst: [String]
    }

    /// The copies one edit made.
    public struct NewCopies: Equatable, Sendable {
        /// The names of the originals.
        public var originals: [String]
        /// The copies as made, before any edit, by ID.
        fileprivate var untouched: [String: ConfigNode] = [:]
        /// The edits before.
        fileprivate var before: AppearanceEdits
        /// The `appearance` paths whose edits moved into the copies.
        fileprivate var moved: Set<String> = []
    }

    public private(set) var settings: AppearanceSettings
    public private(set) var edits: AppearanceEdits
    /// The themes to choose from, unsaved copies included.
    public private(set) var themes: [ThemeInfo] = []
    /// The latest copies, until another theme is selected; `undoCopies` takes them back.
    public private(set) var newCopies: NewCopies?
    private var state: AppearanceState
    /// Whether dark mode is to have whatever theme is the light one. Kept
    /// apart from the state, where it also looks so for a moment when the user
    /// tries the dark theme as the light one.
    private var followsLight: Bool
    private let followedWhenLoaded: Bool
    /// Whether the dark theme was chosen since the page was loaded. Then it
    /// stays, even beside a light theme that brings a dark palette.
    private var hasChosenDark = false
    private let presets: [ThemeInfo]
    /// The copies made since the last save, as made, by ID.
    private var madeCopies: [String: ConfigNode] = [:]
    /// What 恢复默认 goes back to, for the copies selected so far.
    private var originals: [String: ConfigNode] = [:]

    private static let themePath = "appearance/theme"
    private static let darkThemePath = "appearance/dark_theme"

    /// `edits` are those of an earlier window, to go on with.
    public init(settings: AppearanceSettings, edits: AppearanceEdits = AppearanceEdits()) {
        self.settings = settings
        self.edits = edits
        presets = presetThemes(in: settings.squirrel)
        state = AppearanceState(settings: settings, edits: edits)
        followedWhenLoaded = edits.isEmpty ? state.followsLight : AppearanceState(settings: settings, edits: AppearanceEdits()).followsLight
        followsLight = state.followsLight && (edits.contains(Self.darkThemePath) || followedWhenLoaded)
        refresh()
        for theme in themes where theme.isCopy && settings.scribe.node(at: "themes/\(theme.id)") == nil {
            guard let source = theme.copiedFrom, let name = theme.name else { continue }
            madeCopies[theme.id] = newCopy(of: source, name: name, withDark: copy(theme.id).node(at: "dark") != nil)
        }
    }

    private mutating func refresh() {
        state = AppearanceState(settings: settings, edits: edits)
        themes = availableThemes(scribe: state.scribe, presets: presets)
        for look in state.looks where originals[look.id] == nil && look.origin == .scribe && state.isCopy(look.id) {
            originals[look.id] = original(ofCopy: look.id)
        }
    }

    // MARK: - What the page shows

    /// The looks with the edits applied, exactly as a save gives them.
    public var appearance: Appearance { state.appearance }

    /// The light theme.
    public var lightThemeID: String { state.looks[0].isForced ? state.looks[0].id : state.lightID }

    /// The dark theme; nil when dark mode follows the light theme, also
    /// through the light theme's own dark palette.
    public var darkThemeID: String? {
        if let dark = state.looks.dropFirst().first, dark.isForced { return dark.id }
        // Nothing follows a light theme that only the current schema chooses.
        if state.looks[0].isForced { return state.darkID }
        return followsLight || state.hasPaletteOfLight ? nil : state.darkID
    }

    /// The gallery's looks, whichever themes are selected.
    public var gallery: ThemeGallery { ThemeGallery(settings: settings, scribe: state.scribe) }

    /// A row of the page by its `appearance` path.
    public func row(_ path: String) -> Row {
        if path == Self.themePath || path == Self.darkThemePath { return themeRow(path) }
        guard let (key, _) = ScribeKeyMap.appearanceKeys[path] else {
            return Row(value: "", isEdited: false, canReset: false, copiesFirst: [])
        }
        func text(_ look: AppearanceState.Look) -> String {
            if case .scalar(let text)? = look.theme.value(for: key) { text } else { "" }
        }
        let value = text(state.looks[0])
        let darkValue = state.looks.dropFirst().first.map(text)
        let targets = targets(for: path)
        var row = Row(value: value, darkValue: darkValue == value ? nil : darkValue,
                      isEdited: false, canReset: false, lock: Self.lock(in: targets), copiesFirst: [])
        for target in targets {
            switch target {
            case .general:
                row.isEdited = row.isEdited || edits.contains(path)
                row.canReset = row.canReset || canResetGeneral(path)
            case .copy(let id):
                let saved = settings.scribe.node(at: "themes/\(id)") ?? originals[id]
                row.isEdited = row.isEdited || edits.contains("themes/\(id)") && !hasSameValues(copy(id), saved, for: key)
                row.canReset = row.canReset || !hasSameValues(copy(id), originals[id], for: key)
            case .newCopy(let id):
                row.copiesFirst.append(name(of: id))
            case .locked:
                break
            }
        }
        if row.lock != nil { row.canReset = false }
        return row
    }

    private func themeRow(_ path: String) -> Row {
        let isDark = path == Self.darkThemePath
        let isLocked = settings.schemaStyle?.string(at: isDark ? "color_scheme_dark" : "color_scheme") != nil
        // Going along with the light theme is no edit of its own.
        let stillFollows = isDark && darkThemeID == nil && followedWhenLoaded
        return Row(value: isDark ? darkThemeID ?? "" : lightThemeID, isEdited: edits.contains(path) && !stillFollows,
                   canReset: !isLocked && canResetGeneral(path), lock: isLocked ? .schemaSetsKey : nil, copiesFirst: [])
    }

    private func canResetGeneral(_ path: String) -> Bool {
        edits.sets(path) || settings.provenance(of: path) == .ownEntry && !edits.contains(path)
    }

    private func name(of id: String) -> String {
        info(id).map { ThemeCopy.shortName(of: $0, among: themes) } ?? id
    }

    /// A theme by its ID, or by its dark palette's, "wechat:dark".
    private func info(_ id: String) -> ThemeInfo? {
        themes.first { $0.id == id } ?? themes.first { $0.hasDark && "\($0.id):dark" == id }
    }

    // MARK: - Where an edit goes

    private enum Target: Equatable {
        /// `appearance`, which the look reads for this key.
        case general
        /// The user's copy the look uses.
        case copy(String)
        /// The look's theme sets the key: a copy of it has to be made.
        case newCopy(String)
        case locked(Lock)
    }

    private func target(of look: AppearanceState.Look, for path: String) -> Target {
        guard let (key, perTheme) = ScribeKeyMap.appearanceKeys[path] else { return .general }
        let isSetBySchema = settings.schemaStyle?.node(at: key.squirrel) != nil
        if perTheme {
            if look.origin == .scribe, state.isCopy(look.id) {
                // What neither the copy nor its original sets is no matter of
                // the theme, unless only the theme beats the schema.
                let copy = copy(look.id), original = originals[look.id] ?? .map([:])
                let isOfTheme = Self.places(of: key, in: copy, or: original)
                    .contains { copy.node(at: $0) != nil || original.node(at: $0) != nil }
                return isOfTheme || isSetBySchema ? .copy(look.id) : .general
            }
            if state.ownValue(of: look, for: key, in: settings) != nil {
                return look.isForced ? .locked(.schemaChoosesTheme) : .newCopy(originalID(of: look))
            }
        }
        return isSetBySchema ? .locked(.schemaSetsKey) : .general
    }

    /// What a copy for a look is made from: its theme, or only the dark
    /// palette where that is the light theme.
    private func originalID(of look: AppearanceState.Look) -> String {
        look.isDarkPalette && state.lightID == "\(look.id):dark" ? state.lightID : look.id
    }

    /// Where an edit of a key has to go to show in both looks, without repeats.
    private func targets(for path: String) -> [Target] {
        state.looks.reduce(into: []) { targets, look in
            let target = target(of: look, for: path)
            if !targets.contains(target) { targets.append(target) }
        }
    }

    private static func lock(in targets: [Target]) -> Lock? {
        for case .locked(let lock) in targets { return lock }
        return nil
    }

    /// The looks that an edit at `target` is for, as indices.
    private func looks(at target: Target, for path: String) -> [Int] {
        state.looks.indices.filter { self.target(of: state.looks[$0], for: path) == target }
    }

    private func isShown(_ value: ConfigNode, _ key: ScribeKeyMap.StyleKey, in looks: [Int]) -> Bool {
        looks.allSatisfy { state.looks[$0].theme.shows(value, for: key) }
    }

    // MARK: - Editing

    /// Sets what `appearance` calls `path`, in both looks. Does nothing where
    /// the row is locked. The two themes have their own functions below.
    public mutating func set(_ path: String, to value: ConfigNode) {
        setStyle(path, to: value)
        dropUntouchedCopies()
    }

    private mutating func setStyle(_ path: String, to value: ConfigNode) {
        guard let (key, _) = ScribeKeyMap.appearanceKeys[path] else { return }
        let targets = targets(for: path)
        guard Self.lock(in: targets) == nil else { return }
        // A theme that shows the value already needs no copy.
        let originals = targets.compactMap { target -> String? in
            guard case .newCopy(let id) = target, !isShown(value, key, in: looks(at: target, for: path)) else { return nil }
            return id
        }
        if !originals.isEmpty { makeCopies(of: originals, movingEditOf: path) }
        for (target, looks) in self.targets(for: path).map({ ($0, looks(at: $0, for: path)) }) {
            switch target {
            case .general:
                // Back at what it is without an edit, there is none.
                edits.drop(path)
                refresh()
                if !isShown(value, key, in: looks) {
                    edits.stage(path, value)
                    refresh()
                }
            case .copy(let id):
                let saved = settings.scribe.node(at: "themes/\(id)") ?? self.originals[id]
                stageCopy(id, taking(key, from: saved, in: copy(id)))
                if !isShown(value, key, in: looks) {
                    stageCopy(id, Self.places(of: key, in: copy(id)).reduce(copy(id)) { $0.setting($1, to: value) })
                }
            case .newCopy, .locked:
                break
            }
        }
    }

    /// 恢复默认: what the row shows without the user's own value. In a copy
    /// that is the original's value, or the general one if it sets none.
    public mutating func reset(_ path: String) {
        guard row(path).lock == nil else { return }
        if path == Self.themePath || path == Self.darkThemePath {
            newCopies = nil
            edits.reset(path, loaded: settings)
            refresh()
            if path == Self.darkThemePath {
                followsLight = state.followsLight
                hasChosenDark = false
            } else if followsLight {
                followLightTheme()
            }
            return
        }
        guard let (key, _) = ScribeKeyMap.appearanceKeys[path] else { return }
        for target in targets(for: path) {
            switch target {
            case .general:
                edits.reset(path, loaded: settings)
                refresh()
            case .copy(let id):
                stageCopy(id, taking(key, from: originals[id], in: copy(id)))
            case .newCopy, .locked:
                break
            }
        }
        dropUntouchedCopies()
    }

    // MARK: - Choosing themes

    /// Selects the light theme. Dark mode goes along if it follows it.
    public mutating func selectTheme(_ id: String) {
        guard row(Self.themePath).lock == nil, id != state.lightID else { return }
        newCopies = nil
        let dark = hasChosenDark ? state.darkID : nil
        stageTheme(id)
        if followsLight { followLightTheme() } else if let dark { stageDarkTheme(dark) }
    }

    /// Selects the dark theme; nil makes it follow the light one. The theme
    /// that is the light one too can be chosen like any other.
    public mutating func selectDarkTheme(_ id: String?) {
        guard row(Self.darkThemePath).lock == nil else { return }
        newCopies = nil
        guard let id else { return followLightTheme() }
        followsLight = false
        hasChosenDark = true
        stageDarkTheme(id)
    }

    private mutating func stageDarkTheme(_ id: String) {
        edits.drop(Self.darkThemePath)
        refresh()
        // Not named, the light theme would only be followed, or lend its palette.
        if state.darkID != id || !state.namesDark && (state.followsLight || state.hasPaletteOfLight) {
            edits.stage(Self.darkThemePath, .scalar(id))
            refresh()
        }
    }

    private mutating func stageTheme(_ id: String) {
        edits.drop(Self.themePath)
        refresh()
        if state.lightID != id {
            edits.stage(Self.themePath, .scalar(id))
            refresh()
        }
    }

    /// Without a `dark_theme` dark mode follows the light theme, unless
    /// squirrel.yaml sets color_scheme_dark, as rime-ice's does. Scribe's
    /// format has no way to unset that, so then `dark_theme` names the light
    /// theme, and `selectTheme` moves it along. A light theme with a dark
    /// palette needs it as well, for the theme that comes after it.
    private mutating func followLightTheme() {
        func isDone() -> Bool {
            // Back at how both were loaded, there is no edit.
            state.followsLight || state.hasPaletteOfLight
                && !edits.contains(Self.themePath) && !edits.contains(Self.darkThemePath)
        }
        followsLight = true
        hasChosenDark = false
        edits.drop(Self.darkThemePath)
        refresh()
        if !isDone(), settings.provenance(of: Self.darkThemePath) == .ownEntry {
            edits.stageRemoval(Self.darkThemePath)
            refresh()
        }
        if !isDone(), !state.namesDark || state.darkID != state.lightID {
            edits.stage(Self.darkThemePath, .scalar(state.lightID))
            refresh()
        }
    }

    // MARK: - Copies

    private func copy(_ id: String) -> ConfigNode {
        state.scribe.node(at: "themes/\(id)") ?? .map([:])
    }

    private mutating func stageCopy(_ id: String, _ node: ConfigNode) {
        let path = "themes/\(id)"
        let node = node.withoutNulls
        if node == settings.scribe.node(at: path)?.withoutNulls { edits.drop(path) } else { edits.stage(path, node) }
        refresh()
    }

    /// Where a theme has a key: its `style`, and a palette's own `style`,
    /// which beats it.
    private static func places(of key: ScribeKeyMap.StyleKey, in theme: ConfigNode) -> [String] {
        ["style/\(key.scribe)"] + ["light/style/\(key.scribe)", "dark/style/\(key.scribe)"].filter { theme.node(at: $0) != nil }
    }

    /// The places either theme has a key, less those of a dark palette that
    /// the copy was made without.
    private static func places(of key: ScribeKeyMap.StyleKey, in copy: ConfigNode, or other: ConfigNode) -> [String] {
        Set(places(of: key, in: copy) + places(of: key, in: other)).sorted()
            .filter { !$0.hasPrefix("dark/") || copy.node(at: "dark") != nil }
    }

    /// `copy` with a key exactly as `other` has it.
    private func taking(_ key: ScribeKeyMap.StyleKey, from other: ConfigNode?, in copy: ConfigNode) -> ConfigNode {
        guard let other else { return copy }
        return Self.places(of: key, in: copy, or: other).reduce(copy) { node, place in
            other.node(at: place).map { node.setting(place, to: $0) } ?? node.removingValue(at: place)
        }
    }

    private func hasSameValues(_ copy: ConfigNode, _ other: ConfigNode?, for key: ScribeKeyMap.StyleKey) -> Bool {
        guard let other else { return true }
        return Self.places(of: key, in: copy, or: other).allSatisfy { place in
            guard let value = copy.node(at: place) else { return other.node(at: place) == nil }
            return value.sameValue(as: other.node(at: place))
        }
    }

    /// The theme a copy was made from, as it is now; without a known original,
    /// the copy as scribe.custom.yaml first wrote it.
    private func original(ofCopy id: String) -> ConfigNode? {
        guard let info = themes.first(where: { $0.id == id }) else { return nil }
        if let source = info.copiedFrom, let theme = theme(source) {
            guard state.scribe.string(at: "themes/\(id)/\(ThemeCopy.sourceKey)") == nil,
                  let older = ThemeCopy.olderOriginal(of: info.name, among: themes), older.theme.origin == .scribe
            else { return theme }
            // A copy from before 0.3.0 is of one palette, with the values of both levels.
            return ScribeConfigSource(scribe: ConfigNode.map(["themes": .map([source: theme])])).squirrelConfig
                .node(at: "preset_color_schemes/\(source)\(older.fromDarkPalette ? ":dark" : "")").flatMap(ThemeCopy.theme(fromPreset:))
        }
        return settings.customEntries["themes/\(id)"] ?? settings.scribe.node(at: "themes/\(id)")
    }

    /// A theme of either file as a Scribe theme.
    private func theme(_ id: String) -> ConfigNode? {
        if let theme = state.scribe.node(at: "themes/\(id)") { return theme }
        if id.hasSuffix(":dark"), let theme = state.scribe.node(at: "themes/\(id.dropLast(5))"), let dark = theme.node(at: "dark") {
            return theme.setting("light", to: dark).removing("dark")
        }
        return settings.squirrel.node(at: "preset_color_schemes/\(id)").flatMap(ThemeCopy.theme(fromPreset:))
    }

    /// A copy of a theme before any edit.
    private func newCopy(of id: String, name: String, withDark: Bool) -> ConfigNode? {
        guard let theme = theme(id)?.withoutNulls else { return nil }
        return (withDark ? theme : theme.removing("dark"))
            .setting("name", to: .scalar(name))
            .setting(ThemeCopy.markKey, to: "true")
            .setting(ThemeCopy.sourceKey, to: .scalar(id))
    }

    /// Copies themes and selects the copies wherever the originals are
    /// selected, which changes nothing to see. The caller writes the edit; an
    /// edit of the same key already waiting under `appearance` is part of it.
    private mutating func makeCopies(of ids: [String], movingEditOf path: String) {
        var copies = NewCopies(originals: ids.map(name(of:)), before: edits)
        for id in ids {
            guard let info = info(id) else { continue }
            let uses = state.looks.map { !$0.isForced && originalID(of: $0) == id }
            let (isLight, isDark) = (uses[0], uses.dropFirst().first == true)
            // Its own dark palette comes along with a light theme unless
            // `dark_theme` says otherwise: leave out one that is not in use.
            let withDark = isDark || state.scribe.string(at: Self.darkThemePath) != nil
            let (copyID, copyName) = ThemeCopy.identity(
                for: info, among: themes, savedIDs: Set(settings.scribe.mapKeys(at: "themes") ?? []))
            guard let node = newCopy(of: id, name: copyName, withDark: withDark) else { continue }
            copies.untouched[copyID] = node
            madeCopies[copyID] = node
            edits.stage("themes/\(copyID)", node)
            refresh()
            if isLight { stageTheme(copyID) }
            if isDark, state.darkID != copyID {
                edits.stage(Self.darkThemePath, .scalar(copyID))
                refresh()
            }
        }
        if edits.sets(path), !targets(for: path).contains(.general) {
            edits.drop(path)
            copies.moved.insert(path)
            refresh()
        }
        newCopies = copies
    }

    /// Takes the latest copies back, with every edit since that a theme can
    /// have: the page is as before the edit that made them.
    public mutating func undoCopies() {
        guard let copies = newCopies else { return }
        var restored = copies.before
        for (path, entry) in ScribeKeyMap.appearanceKeys where !entry.perTheme { restored.restore(path, from: edits) }
        edits = restored
        newCopies = nil
        refresh()
    }

    /// Going back to the original values leaves copies nobody needs. The
    /// latest ones go together, so that `undoCopies` works until then.
    private mutating func dropUntouchedCopies() {
        let latest = newCopies?.untouched ?? [:]
        let dropsLatest = latest.allSatisfy { copy($0.key) == $0.value }
        for (id, made) in madeCopies where copy(id) == made && (dropsLatest || latest[id] == nil) {
            guard let source = made.string(at: ThemeCopy.sourceKey) else { continue }
            edits.drop("themes/\(id)")
            refresh()
            if state.lightID == id { stageTheme(source) }
            guard state.darkID == id else { continue }
            if followsLight { followLightTheme() } else { stageDarkTheme(source) }
        }
        guard dropsLatest, let copies = newCopies else { return }
        for path in copies.moved { edits.restore(path, from: copies.before) }
        newCopies = nil
        refresh()
    }

    /// Whether the theme is a copy that Settings can delete: not one inside a
    /// larger entry of scribe.custom.yaml, or one the current schema chooses.
    public func canDeleteCopy(_ id: String) -> Bool {
        guard state.isCopy(id), !state.looks.contains(where: { $0.id == id && $0.isForced }) else { return false }
        if settings.scribe.node(at: "themes/\(id)") == nil { return true }
        if case .insideEntry = settings.provenance(of: "themes/\(id)") { return false }
        return !ownEntries(ofTheme: id).isEmpty
    }

    private func ownEntries(ofTheme id: String) -> [String] {
        settings.customKeys.filter { $0 == "themes/\(id)" || $0.hasPrefix("themes/\(id)/") }
    }

    /// Deletes a copy. Where it is selected, its original is again; without a
    /// known original, what squirrel.yaml selects.
    public mutating func deleteCopy(_ id: String) {
        guard canDeleteCopy(id) else { return }
        let source = info(id)?.copiedFrom.flatMap { info($0) == nil ? nil : $0 }
        let (isLight, isDark) = (state.lightID == id, state.darkID == id && darkThemeID != nil)
        newCopies = nil
        edits.drop("themes/\(id)")
        for entry in ownEntries(ofTheme: id) { edits.stageRemoval(entry) }
        refresh()
        if isLight {
            edits.reset(Self.themePath, loaded: settings)
            refresh()
            if let source, state.lightID != source { stageTheme(source) }
            if state.lightID == id { stageTheme("native") }
            if followsLight { followLightTheme() }
        }
        if isDark {
            edits.reset(Self.darkThemePath, loaded: settings)
            refresh()
            // Not named, the original would only be followed.
            if let source, state.darkID != source || isLight && state.followsLight {
                followsLight = false
                stageDarkTheme(source)
            }
            if state.darkID == id { followLightTheme() }
        }
        // Copies of both palettes of one theme are that one theme again. One
        // copy for both was chosen for dark mode, and so is its original.
        if !hasChosenDark, !(isLight && isDark), state.followsLight || state.namesDark && state.darkID == state.lightID {
            followLightTheme()
        }
    }

    // MARK: - Saving

    /// What to save, and the names of the copies left out: ones made since
    /// the last save that no longer are the light or the dark theme.
    public var changesToSave: (changes: [PatchChange], unusedCopies: [String]) {
        var saved = edits
        var unused: [String] = []
        for theme in themes where theme.isCopy && settings.scribe.node(at: "themes/\(theme.id)") == nil {
            guard theme.id != state.lightID, theme.id != state.darkID else { continue }
            saved.drop("themes/\(theme.id)")
            unused.append(theme.name ?? theme.id)
        }
        return (saved.changes, unused)
    }

    /// Takes the text a save compares the file with from an earlier window.
    public mutating func expectFile(_ text: String?) {
        settings.customText = text
    }

    /// Makes edits of a window before 0.3.0 what this one would have made of
    /// them. Those wrote single values into copies, and edits of a key that
    /// the theme sets had no effect: they get their copy now, unless the
    /// copy that is selected was given another value, which is what showed.
    public mutating func adoptOlderEdits() {
        var written: [String: ConfigNode] = [:]
        for path in edits.pending.keys.sorted() where path.hasPrefix("themes/") {
            let parts = path.split(separator: "/", maxSplits: 2).map(String.init)
            guard parts.count == 3 else { continue }
            let node = copy(parts[1])
            written[path] = edits.pending[path] ?? nil
            edits.drop(path)
            stageCopy(parts[1], node)
        }
        var all: NewCopies?
        for path in ScribeKeyMap.appearanceKeys.keys.sorted() where edits.sets(path) {
            let targets = targets(for: path)
            guard !targets.contains(.general), Self.lock(in: targets) == nil,
                  let (key, _) = ScribeKeyMap.appearanceKeys[path], let value = edits.pending[path] ?? nil,
                  !state.looks.allSatisfy({ $0.theme.shows(value, for: key) }) else { continue }
            if state.looks.contains(where: { written["themes/\($0.id)/style/\(key.scribe)"].map { $0 != value } == true }) {
                edits.drop(path)
                refresh()
                continue
            }
            let before = edits
            newCopies = nil
            setStyle(path, to: value)
            edits.drop(path)
            if all == nil, newCopies != nil { all = NewCopies(originals: [], before: before) }
            all?.originals += newCopies?.originals ?? []
            all?.untouched.merge(newCopies?.untouched ?? [:]) { $1 }
        }
        newCopies = all
        refresh()
    }
}

private extension ConfigNode {
    /// Without the keys that have no value librime can read, such as
    /// "font/size" in a theme written by hand: they do nothing, and a save
    /// that writes them fails its check.
    var withoutNulls: ConfigNode {
        guard case .map(let map) = self else { return self }
        return .map(map.filter { $0.value != .null }.mapValues(\.withoutNulls))
    }

    /// `removing` a style key, without leaving the maps on its way empty.
    func removingValue(at path: String) -> ConfigNode {
        guard node(at: path) != nil else { return self }
        let result = removing(path)
        guard let slash = path.lastIndex(of: "/") else { return result }
        let parent = String(path[..<slash])
        guard parent.contains("style"), case .map(let map)? = result.node(at: parent), map.isEmpty else { return result }
        return result.removingValue(at: parent)
    }
}
