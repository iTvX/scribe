/// The settings with some edits applied: the merged config, the two looks it
/// gives, and which themes they come from. Built once per change.
struct AppearanceState: Equatable, Sendable {
    /// The light or the dark look, with the theme that decides it.
    struct Look: Equatable, Sendable {
        var theme: Theme
        /// The theme's ID, "native" for the system colours.
        var id: String
        var origin: ThemeInfo.Origin
        /// Which palette of a Scribe theme it is.
        var isDarkPalette: Bool
        /// The current schema chooses this theme, so no other can be selected.
        var isForced: Bool
    }

    /// scribe.yaml as saving the edits deploys it.
    let scribe: ConfigNode
    let appearance: Appearance
    /// The light look, then the dark one when dark mode has its own.
    let looks: [Look]
    /// The theme `appearance/theme` or Squirrel's color_scheme selects,
    /// whatever the schema says.
    let lightID: String
    /// The same for dark mode; nil without a dark theme.
    let darkID: String?
    /// Whether dark mode has the light theme's own dark palette because
    /// nothing in scribe.yaml names a dark theme.
    let hasPaletteOfLight: Bool
    /// Whether scribe.yaml itself names the dark theme.
    let namesDark: Bool
    /// Whether dark mode has the light theme, and is meant to have the next
    /// one too. Not if it only has it because of the theme that is selected,
    /// and squirrel.yaml's own dark theme would be back with squirrel.yaml's
    /// light one: one with a dark palette, or squirrel.yaml's dark theme. Nor
    /// if scribe.yaml names the light theme though following it needs no name:
    /// then the user chose it for dark mode, where it stays. Where
    /// squirrel.yaml has a dark theme of its own, following needs the name
    /// too; that counts as following.
    let followsLight: Bool

    init(settings: AppearanceSettings, edits: AppearanceEdits) {
        let scribe = settings.scribe(with: edits.pending)
        self.scribe = scribe
        appearance = settings.appearance(ofEdited: scribe)

        func hasDarkPalette(_ id: String) -> Bool { scribe.mapKeys(at: "themes/\(id)/dark") != nil }
        func isScribeTheme(_ id: String) -> Bool { ThemeID.isServable(id) && scribe.mapKeys(at: "themes/\(id)") != nil }
        func look(_ theme: Theme, forcedBy key: String) -> Look {
            let isForced = settings.schemaStyle?.string(at: key) != nil
            guard !theme.isNative, let id = theme.colorSchemeID else {
                return Look(theme: theme, id: "native", origin: .native, isDarkPalette: false, isForced: isForced)
            }
            if isScribeTheme(id) {
                return Look(theme: theme, id: id, origin: .scribe, isDarkPalette: false, isForced: isForced)
            }
            let base = id.hasSuffix(":dark") ? String(id.dropLast(5)) : ""
            if isScribeTheme(base), hasDarkPalette(base) {
                return Look(theme: theme, id: base, origin: .scribe, isDarkPalette: true, isForced: isForced)
            }
            return Look(theme: theme, id: id, origin: .squirrel, isDarkPalette: false, isForced: isForced)
        }
        looks = [look(appearance.light, forcedBy: "color_scheme")]
            + (appearance.dark.map { [look($0, forcedBy: "color_scheme_dark")] } ?? [])

        // See ScribeConfigSource for how the dark theme is found.
        let ownLight = scribe.string(at: "appearance/theme")
        let ownDark = scribe.string(at: "appearance/dark_theme")
        let squirrelLight = settings.squirrel.string(at: "style/color_scheme") ?? "native"
        let squirrelDark = settings.squirrel.string(at: "style/color_scheme_dark")
        lightID = ownLight ?? squirrelLight
        let lightHasPalette = ownLight.map { isScribeTheme($0) && hasDarkPalette($0) } == true
        let unnamedDark = lightHasPalette ? ownLight : squirrelDark
        hasPaletteOfLight = ownDark == nil && lightHasPalette
        darkID = ownDark ?? unnamedDark
        namesDark = ownDark != nil
        let squirrelHasOwnDark = squirrelDark != nil && squirrelDark != squirrelLight
        let needsName = squirrelHasOwnDark || unnamedDark != nil && unnamedDark != lightID
        followsLight = darkID == nil || darkID == lightID && namesDark == needsName
    }

    func isCopy(_ id: String) -> Bool {
        scribe.bool(at: "themes/\(id)/\(ThemeCopy.markKey)") == true
    }

    /// What a look's theme itself sets for a key; it beats every other value.
    func ownValue(of look: Look, for key: ScribeKeyMap.StyleKey, in settings: AppearanceSettings) -> String? {
        switch look.origin {
        case .native: nil
        case .scribe:
            scribe.string(at: "themes/\(look.id)/\(look.isDarkPalette ? "dark" : "light")/style/\(key.scribe)")
                ?? scribe.string(at: "themes/\(look.id)/style/\(key.scribe)")
        case .squirrel: settings.squirrel.string(at: "preset_color_schemes/\(look.id)/\(key.squirrel)")
        }
    }
}
