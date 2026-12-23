import Foundation
import RimeKit

/// Where an `appearance` value in scribe.yaml comes from.
public enum KeyProvenance: Equatable, Sendable {
    /// The scribe config has no value here.
    case squirrelOrDefault
    /// scribe.custom.yaml has exactly this patch key: 恢复默认 removes it.
    case ownEntry
    /// Set through an ancestor entry such as `appearance` or `appearance/font`.
    case insideEntry(String)
}

/// What the 外观 page shows and edits: the deployed squirrel.yaml and
/// scribe.yaml, the active schema's `style`, and scribe.custom.yaml.
public struct AppearanceSettings: Equatable, Sendable {
    /// The deployed squirrel.yaml.
    public var squirrel: ConfigNode
    /// The deployed scribe.yaml.
    public var scribe: ConfigNode
    /// The active schema's `style` map, if it has one.
    public var schemaStyle: ConfigNode?
    /// scribe.custom.yaml if it is valid UTF-8; a save passes it as `expectedOriginal`.
    public var customText: String?
    /// The patch keys of scribe.custom.yaml; empty without a file.
    public var customKeys: [String]
    /// The values those keys were written with, where the file could be read
    /// entry by entry: what removing a more specific entry uncovers.
    var customEntries: [String: ConfigNode]
    /// Why scribe.custom.yaml cannot be edited, such as `.notUTF8`.
    public var editProblem: PatchSaveError?
    public var themes: [ThemeInfo]
    /// The themes in Scribe's own scribe.yaml and squirrel.yaml; any other is
    /// the user's.
    public var shippedThemeIDs: Set<String>
    public var diagnostics: [ConfigDiagnostic]
    /// The Squirrel-format settings that could move to scribe.custom.yaml;
    /// nil when Scribe's own squirrel.yaml is missing or unreadable.
    public var conversion: ScribeConversion?

    /// `written` is scribe.yaml as the user wrote it, for the diagnostics;
    /// it defaults to `scribe`.
    public init(squirrel: ConfigNode, scribe: ConfigNode, schemaStyle: ConfigNode? = nil, customText: String? = nil,
                customKeys: [String] = [], customEntries: [String: ConfigNode] = [:], editProblem: PatchSaveError? = nil,
                written: ConfigNode? = nil, conversion: ScribeConversion? = nil, shippedThemeIDs: Set<String> = []) {
        self.conversion = conversion
        self.shippedThemeIDs = shippedThemeIDs
        self.squirrel = squirrel
        self.scribe = scribe
        self.schemaStyle = schemaStyle
        self.customText = customText
        self.customKeys = customKeys
        self.customEntries = customEntries
        self.editProblem = editProblem
        themes = availableThemes(scribe: scribe, squirrel: squirrel)
        diagnostics = ConfigDiagnostics.check(scribe: written ?? scribe, squirrel: squirrel)
    }

    /// Reads everything from a deploy of a temporary copy of the user
    /// directory, so it is right even before Scribe has deployed it.
    @MainActor
    public static func load(userDirectory: URL, sharedDirectory: URL, schemaID: String?,
                            engine: LibrimeEngine = .shared) throws(PatchSaveError) -> AppearanceSettings {
        let custom = CustomFile(userDirectory: userDirectory, configID: "scribe")
        let deploy = TemporaryDeploy(engine: engine, userDirectory: userDirectory, sharedDirectory: sharedDirectory)
        let deployed = try deploy.run(["squirrel", "scribe"], schemaID: schemaID) { engine throws(PatchSaveError) in
            guard let squirrel = engine.withConfig(.deployed("squirrel"), { ConfigNode(snapshotOf: $0) }),
                  let scribe = engine.withConfig(.deployed("scribe"), { ConfigNode(snapshotOf: $0) })
            else { throw .deployFailed("librime 打不开部署后的 squirrel.yaml 或 scribe.yaml") }
            func shipped(_ name: String) -> String? {
                FileManager.default.contents(atPath: sharedDirectory.appending(path: name).path(percentEncoded: false))
                    .flatMap(CustomPatchWriter.utf8Text)
            }
            // Converted against Scribe's own squirrel.yaml, keeping what the
            // deployed scribe.yaml already sets.
            let baseline = shipped("squirrel.yaml")
            let conversion = baseline.flatMap { ScribeConversion.load(from: engine, baselineYAML: $0) }
            let ownThemes = [(baseline, "preset_color_schemes"), (shipped("scribe.yaml"), "themes")].flatMap { yaml, key in
                yaml.flatMap { engine.withConfig(.yaml($0)) { $0.mapKeys(at: key) } ?? nil } ?? []
            }
            var style: ConfigNode?
            if let schemaID, !schemaID.isEmpty, !schemaID.hasPrefix(".") {
                style = engine.withConfig(.schema(schemaID)) { schema in
                    schema.mapKeys(at: "style") == nil ? nil : ConfigNode(snapshotOf: schema, at: "style")
                } ?? nil
            }
            return (squirrel, scribe, style, conversion, Set(ownThemes))
        }
        // librime drops null values when it applies a patch, so an unquoted
        // "#RRGGBB" (a YAML comment) leaves no trace in the deployed config.
        // The diagnostics see the entries as written.
        let entries = writtenEntries(of: custom.text ?? "", engine: engine)
        let written = entries.filter { !$0.key.hasSuffix("/+") && !$0.key.hasSuffix("/=") }.reduce(deployed.1) { config, entry in
            config.setting(entry.key, to: entry.value)
        }
        return AppearanceSettings(squirrel: deployed.0, scribe: deployed.1, schemaStyle: deployed.2, customText: custom.text,
                                  customKeys: custom.keys,
                                  customEntries: Dictionary(entries.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last }),
                                  editProblem: custom.problem ?? CustomFile.syntaxError(userDirectory: userDirectory, configID: "squirrel", engine: engine),
                                  written: written, conversion: deployed.3, shippedThemeIDs: deployed.4)
    }

    /// The patch entries of a custom file with map paths, "/+" and "/="
    /// included, each value parsed from its own lines: librime paths cannot
    /// address a patch key that contains "/".
    @MainActor
    static func writtenEntries(of text: String, engine: LibrimeEngine) -> [(key: String, value: ConfigNode)] {
        guard let document = try? PatchDocument(parsing: text) else { return [] }
        return document.entries.compactMap { entry in
            guard !entry.key.hasPrefix("__"), !entry.key.contains("@") else { return nil }
            let keyLine = document.lines[entry.start].content
            var lines = ["v" + keyLine.dropFirst(entry.indent + entry.rawKey.count)]
            if entry.end > entry.start {
                lines += document.lines[(entry.start + 1)...entry.end].map(\.content)
            }
            return engine.withConfig(.yaml(lines.joined(separator: "\n") + "\n")) { reader in
                (entry.key, ConfigNode(snapshotOf: reader, at: "v"))
            }
        }
    }

    /// scribe.yaml with pending edits applied at their Scribe paths, as saving
    /// them deploys it. A nil value removes the entry, which uncovers what a
    /// wider entry such as `appearance` says there; scribe.yaml itself sets no
    /// `appearance` value, so otherwise Squirrel's applies again.
    public func scribe(with pending: [String: ConfigNode?]) -> ConfigNode {
        pending.keys.sorted().reduce(scribe) { config, path in
            if let value = (pending[path] ?? nil) ?? uncoveredValue(at: path, with: pending) {
                config.setting(path, to: value)
            } else {
                config.removing(path)
            }
        }
    }

    /// What the nearest wider entry of scribe.custom.yaml has at a path.
    /// librime applies the entries in key order, so the longest key wins, and
    /// of the same map first "/=", then "/+", then the plain key.
    private func uncoveredValue(at path: String, with pending: [String: ConfigNode?]) -> ConfigNode? {
        /// Nil also for an entry that is itself about to be removed.
        func entry(_ key: String) -> ConfigNode? { pending[key] ?? customEntries[key] }
        var ancestor = path[...]
        while let slash = ancestor.lastIndex(of: "/") {
            ancestor = ancestor[..<slash]
            let rest = String(path[path.index(after: slash)...])
            if let replaced = entry("\(ancestor)/=") { return replaced.node(at: rest) }
            if let merged = entry("\(ancestor)/+")?.node(at: rest) { return merged }
            if let plain = entry(String(ancestor)) { return plain.node(at: rest) }
        }
        return nil
    }

    /// The themes with pending edits applied at Scribe paths (nil value = remove), schema style on top.
    public func appearance(with pending: [String: ConfigNode?] = [:]) -> Appearance {
        appearance(ofEdited: scribe(with: pending))
    }

    /// The themes of an edited scribe.yaml, reading only the themes selected:
    /// serving all of them as presets is most of the work.
    func appearance(ofEdited scribe: ConfigNode) -> Appearance {
        var used: [String: ConfigNode] = ["appearance": scribe.node(at: "appearance") ?? .null]
        let selected = ["color_scheme", "color_scheme_dark"].flatMap { key in
            [squirrel.string(at: "style/\(key)"), schemaStyle?.string(at: key)]
        } + [scribe.string(at: "appearance/theme"), scribe.string(at: "appearance/dark_theme")]
        if case .map(let themes)? = scribe.node(at: "themes") {
            let ids = Set(selected.compactMap(\.self).map { $0.hasSuffix(":dark") ? String($0.dropLast(5)) : $0 })
            used["themes"] = .map(themes.filter { ids.contains($0.key) })
        }
        guard let schemaStyle else { return Appearance(squirrel: squirrel, scribe: ConfigNode.map(used)) }
        return Appearance(squirrel: squirrel, scribe: ConfigNode.map(used), schema: ConfigNode.map(["style": schemaStyle]))
    }

    public func provenance(of scribePath: String) -> KeyProvenance {
        if customKeys.contains(where: { $0.utf8.elementsEqual(scribePath.utf8) }) {
            return .ownEntry
        }
        if let ancestor = customKeys.first(where: { scribePath.utf8.starts(with: ($0 + "/").utf8) }) {
            return .insideEntry(ancestor)
        }
        return .squirrelOrDefault
    }
}

/// Edits to scribe.custom.yaml waiting to be saved, by Scribe path.
public struct AppearanceEdits: Equatable, Sendable, Codable {
    private enum Edit: Equatable, Sendable, Codable {
        case set(ConfigNode)
        case remove
    }

    private var edits: [String: Edit] = [:]

    public init() {}

    public var isEmpty: Bool { edits.isEmpty }

    /// For `AppearanceSettings.appearance(with:)`: nil removes the entry.
    public var pending: [String: ConfigNode?] {
        edits.mapValues { if case .set(let value) = $0 { value } else { nil } }
    }

    /// Whether the path itself has an edit.
    func contains(_ path: String) -> Bool { edits[path] != nil }

    /// Whether the path has a value waiting, not a removal.
    func sets(_ path: String) -> Bool {
        if case .set = edits[path] { true } else { false }
    }

    mutating func stage(_ path: String, _ value: ConfigNode) { edits[path] = .set(value) }
    mutating func stageRemoval(_ path: String) { edits[path] = .remove }
    mutating func drop(_ path: String) { edits.removeValue(forKey: path) }

    /// Puts one path back to its state in `other`.
    mutating func restore(_ path: String, from other: AppearanceEdits) { edits[path] = other.edits[path] }

    /// 恢复默认: stages removing the path's own entry, or drops a pending value.
    mutating func reset(_ path: String, loaded settings: AppearanceSettings) {
        if settings.provenance(of: path) == .ownEntry {
            edits[path] = .remove
        } else {
            edits.removeValue(forKey: path)
        }
    }

    /// One change per path, in path order.
    public var changes: [PatchChange] {
        edits.keys.sorted().map { path in
            if case .set(let value) = edits[path] { .set(path, value) } else { .remove(path) }
        }
    }

    /// A number written minimally: "16", "0.85".
    public static func number(_ value: Double) -> ConfigNode {
        if value.isFinite, value == value.rounded(), abs(value) < 1e15 {
            return .scalar(String(Int(value)))
        }
        return .scalar("\(value)")
    }

    public static func flag(_ value: Bool) -> ConfigNode {
        .scalar(value ? "true" : "false")
    }
}
