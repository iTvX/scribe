/// What a gallery of themes shows: each theme with the current general style,
/// as if it were selected for light and dark mode. A plain value, so the looks
/// can be worked out away from the main thread.
public struct ThemeGallery: Equatable, Sendable {
    private var settings: AppearanceSettings
    /// scribe.yaml with the edits, but no theme selected: selecting another
    /// theme changes no thumbnail.
    private var scribe: ConfigNode

    init(settings: AppearanceSettings, scribe: ConfigNode) {
        self.settings = settings
        // The current schema's other style values still apply.
        self.settings.schemaStyle = settings.schemaStyle?.removing("color_scheme").removing("color_scheme_dark")
        self.scribe = scribe.setting("appearance/theme", to: .null).setting("appearance/dark_theme", to: .null)
    }

    /// The light look and the dark one, which is the theme's own dark palette
    /// where it has one.
    public func appearance(of id: String) -> Appearance {
        settings.appearance(ofEdited: scribe.setting("appearance/theme", to: .scalar(id))
            .setting("appearance/dark_theme", to: .scalar(id)))
    }
}
