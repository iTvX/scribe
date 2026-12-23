import Foundation
import RimeKit
import ScribeConfig

/// Finds the config files a deploy left out because librime could not parse
/// them. librime then goes on as if the file were not there and reports
/// success.
@MainActor
struct DeployCheck {
    private let directory: URL
    private let engine: LibrimeEngine
    private var frontendOnly: Bool
    /// The configs besides the schemas.
    private var configs: [String] { (frontendOnly ? [] : ["default"]) + ["squirrel", "scribe"] }
    /// The user's own default.yaml, squirrel.yaml and scribe.yaml that were
    /// broken when the deploy started. librime finds no version in such a
    /// file, takes it for an outdated copy and moves it to `trash`.
    private var brokenAtStart: [BrokenConfigFile]

    /// Make it before the deploy starts. `frontendOnly` is for deploying just
    /// squirrel.yaml and scribe.yaml.
    init(userDirectory: URL, engine: LibrimeEngine, frontendOnly: Bool = false) {
        directory = userDirectory
        self.engine = engine
        self.frontendOnly = frontendOnly
        brokenAtStart = []
        brokenAtStart = configs.compactMap {
            BrokenConfigFile(named: "\($0).yaml", in: userDirectory, engine: engine)
        }
    }

    /// Adds what a deploy just before this one may have moved to `trash`,
    /// where this one no longer sees it.
    mutating func include(_ earlier: DeployCheck) {
        frontendOnly = frontendOnly && earlier.frontendOnly
        brokenAtStart += earlier.brokenAtStart.filter { file in !brokenAtStart.contains { $0.name == file.name } }
    }

    /// Just squirrel.yaml and scribe.yaml, for when librime found nothing to
    /// deploy itself.
    var ofFrontend: DeployCheck {
        var check = self
        check.frontendOnly = true
        check.brokenAtStart.removeAll { $0.name == "default.yaml" }
        return check
    }

    /// What the deploy ignored, once it is done.
    func ignoredFiles() -> [DeployMessage.IgnoredFile] {
        let own = brokenAtStart.compactMap { file -> DeployMessage.IgnoredFile? in
            let isGone = !exists(file.name)
            // Fixed since, or moved elsewhere by someone else: say nothing.
            guard isGone ? exists("trash/\(file.name)")
                : BrokenConfigFile(named: file.name, in: directory, engine: engine) != nil else { return nil }
            return DeployMessage.IgnoredFile(file: file, isInTrash: isGone)
        }
        return own + brokenCustomFiles().map { DeployMessage.IgnoredFile(file: $0, isInTrash: false) }
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: path).path(percentEncoded: false))
    }

    /// The broken `*.custom.yaml` files of configs that are in use. A schema
    /// nobody selected can have a broken one without anyone missing it.
    private func brokenCustomFiles() -> [BrokenConfigFile] {
        let suffix = ".custom.yaml"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        let broken = names.filter { $0.hasSuffix(suffix) }.sorted()
            .compactMap { BrokenConfigFile(named: $0, in: directory, engine: engine) }
        guard !broken.isEmpty else { return [] }
        let used = configs + (frontendOnly ? [] : schemasInUse())
        return used.compactMap { id in broken.first { $0.name == id + suffix } }
    }

    /// The selected schemas, the active one, and those they depend on, which
    /// librime builds with them.
    private func schemasInUse() -> [String] {
        var schemas = engine.withConfig(.deployed("default")) { reader in
            (0..<(reader.listCount(at: "schema_list") ?? 0)).compactMap { reader.string(at: "schema_list/@\($0)/schema") }
        } ?? []
        if let active = SchemaCatalog.activeSchema(userDirectory: directory, engine: engine) {
            schemas.append(active)
        }
        for id in schemas {
            schemas += engine.withConfig(.schema(id)) { reader in
                (0..<(reader.listCount(at: "schema/dependencies") ?? 0)).compactMap {
                    reader.string(at: "schema/dependencies/@\($0)")
                }
            } ?? []
        }
        var seen = Set<String>()
        return schemas.filter { seen.insert($0).inserted }
    }
}
