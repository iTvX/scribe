import RimeKit
import ScribeConfig

/// The frontend's own config files, which librime's workspace deploy leaves
/// out.
@MainActor
enum FrontendConfig {
    static let files = ["squirrel.yaml", "scribe.yaml"]

    /// Deploys the frontend's config files with the user's patches and starts
    /// maintenance. Settings apps change scribe.custom.yaml and ask only for
    /// a reload, so every deploy goes through here. Returns whether
    /// maintenance started. `ready` runs in between, to read those files.
    ///
    /// Squirrel deploys them while maintenance runs. librime keeps its open
    /// configs in a map without a lock, so using one here while its
    /// maintenance thread does the same can crash.
    @discardableResult
    static func startMaintenance(_ engine: LibrimeEngine, fullCheck: Bool, ready: () -> Void = {}) -> Bool {
        engine.joinMaintenance()
        deploy(engine)
        ready()
        return engine.startMaintenance(fullCheck: fullCheck)
    }

    /// Deploys the frontend's config files with the user's patches, without
    /// the rest of a deploy: enough when only scribe.custom.yaml or
    /// squirrel.custom.yaml changed.
    static func deploy(_ engine: LibrimeEngine) {
        for file in files {
            _ = engine.deployConfigFile(file, versionKey: "config_version")
        }
    }

    /// The candidate window's themes and the sessions' configuration while
    /// `schemaID` is in use: squirrel.yaml and scribe.yaml, with the schema's
    /// style on top, as Squirrel loads them on a schema change. Nil if
    /// librime cannot open the configs.
    static func load(
        _ engine: LibrimeEngine,
        settings: ScribeSettings,
        schemaID: String,
        isDark: Bool
    ) -> (appearance: Appearance, configuration: SessionConfiguration)? {
        guard let appearance = Appearance.load(from: engine, schemaID: schemaID) else { return nil }
        return (appearance, SessionConfiguration(settings: settings, theme: appearance.theme(isDark: isDark)))
    }
}
