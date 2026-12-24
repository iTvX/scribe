/// A theme the Settings app can offer for `appearance/theme`.
public struct ThemeInfo: Equatable, Sendable, Identifiable {
    public enum Origin: Sendable {
        /// "native": system colours that follow the appearance.
        case native
        /// A theme under `themes` in scribe.yaml.
        case scribe
        /// A preset under `preset_color_schemes` in squirrel.yaml.
        case squirrel
    }

    public var id: String
    public var name: String?
    public var author: String?
    /// Whether choosing it also sets a dark theme: a Scribe theme with a dark
    /// palette, or native.
    public var hasDark: Bool
    public var origin: Origin
    /// Whether the Settings app made it as the user's own copy of a theme.
    public var isCopy: Bool
    /// The theme a copy was made from; nil when that is not known.
    public var copiedFrom: String?

    public init(id: String, name: String?, author: String?, hasDark: Bool, origin: Origin,
                isCopy: Bool = false, copiedFrom: String? = nil) {
        self.id = id
        self.name = name
        self.author = author
        self.hasDark = hasDark
        self.origin = origin
        self.isCopy = isCopy
        self.copiedFrom = copiedFrom
    }
}

/// Native first, then the Scribe themes, then the Squirrel presets, each in
/// librime's key order. A Scribe theme replaces a Squirrel preset with the
/// same ID, and the dark presets Scribe serves ("{id}:dark") are not listed.
public func availableThemes(scribe: some ConfigSource, squirrel: some ConfigSource) -> [ThemeInfo] {
    availableThemes(scribe: scribe, presets: presetThemes(in: squirrel))
}

/// Native and every Squirrel preset, which no edit in Settings changes.
func presetThemes(in squirrel: some ConfigSource) -> [ThemeInfo] {
    [ThemeInfo(
        id: "native",
        name: squirrel.string(at: "preset_color_schemes/native/name"),
        author: nil,
        hasDark: true,
        origin: .native
    )] + PresetColorScheme.ids(in: squirrel).filter { $0 != "native" }.map { id in
        ThemeInfo(
            id: id,
            name: squirrel.string(at: "preset_color_schemes/\(id)/name"),
            author: squirrel.string(at: "preset_color_schemes/\(id)/author"),
            hasDark: false,
            origin: .squirrel
        )
    }
}

/// As `availableThemes(scribe:squirrel:)`, with the presets already listed.
func availableThemes(scribe: some ConfigSource, presets: [ThemeInfo]) -> [ThemeInfo] {
    let scribeThemes = ScribeConfigSource.themes(in: scribe)
    let served = (scribe.mapKeys(at: "themes") ?? []).compactMap { id in
        scribeThemes[id].map { hasDark in
            ThemeInfo(
                id: id,
                name: scribe.string(at: "themes/\(id)/name"),
                author: scribe.string(at: "themes/\(id)/author"),
                hasDark: hasDark,
                origin: .scribe,
                isCopy: scribe.bool(at: "themes/\(id)/\(ThemeCopy.markKey)") == true,
                copiedFrom: scribe.string(at: "themes/\(id)/\(ThemeCopy.sourceKey)")
            )
        }
    }
    func isServedByScribe(_ id: String) -> Bool {
        scribeThemes[id] != nil || id.hasSuffix(":dark") && scribeThemes[String(id.dropLast(5))] == true
    }
    var themes = presets.prefix(1) + served + presets.dropFirst().filter { !isServedByScribe($0.id) }
    for index in themes.indices where themes[index].isCopy && themes[index].copiedFrom == nil {
        themes[index].copiedFrom = ThemeCopy.olderOriginal(of: themes[index].name, among: Array(themes))?.theme.id
    }
    return Array(themes)
}
