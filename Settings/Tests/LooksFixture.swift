import Foundation
import ScribeConfig
import Testing

/// The configs the 外观 page is tested with: rime-ice's own squirrel.yaml, and
/// Max's WeChat-style skins in Squirrel's format and in Scribe's.
enum LooksSample: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case rimeIce, maxSquirrel, maxScribe

    var testDescription: String { rawValue }

    /// The file under Tests/Fixtures/config, and its name in the user directory.
    var file: (source: String, name: String) {
        switch self {
        case .rimeIce: ("rime-ice/squirrel.yaml", "squirrel.yaml")
        case .maxSquirrel: ("max-sample/squirrel.custom.yaml", "squirrel.custom.yaml")
        case .maxScribe: ("max-sample/scribe.custom.yaml", "scribe.custom.yaml")
        }
    }
}

/// A temporary user directory over Scribe's own shared data.
@MainActor final class LooksFixture {
    static let repository = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    let root = FileManager.default.temporaryDirectory.appending(path: "scribe-looks-\(UUID().uuidString).noindex")
    let user: URL
    let directories: SettingsDirectories

    init(_ sample: LooksSample? = nil, files: [String: String] = [:]) throws {
        let fileManager = FileManager.default
        let shared = root.appending(path: "shared")
        user = root.appending(path: "user")
        try fileManager.createDirectory(at: user, withIntermediateDirectories: true)
        try fileManager.copyItem(at: Self.repository.appending(path: "Tests/Fixtures/rime"), to: shared)
        for name in ["squirrel.yaml", "scribe.yaml"] {
            try Data(contentsOf: Self.repository.appending(path: "SharedSupport/\(name)")).write(to: shared.appending(path: name))
        }
        if let file = sample?.file {
            try fileManager.copyItem(
                at: Self.repository.appending(path: "Tests/Fixtures/config/\(file.source)"), to: user.appending(path: file.name))
        }
        for (name, text) in files {
            let file = user.appending(path: name)
            try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let suite = "scribe.looks.tests.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        preferences.set(user.path, forKey: "ScribeUserDirectory")
        preferences.set(shared.path, forKey: "ScribeSharedDirectory")
        directories = SettingsDirectories(defaults: preferences)
        preferences.removePersistentDomain(forName: suite)
        try #require(!directories.isLive)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func model(schema: String? = nil, name: String? = nil) -> LooksModel {
        let model = LooksModel(directories: directories)
        model.load(activeSchema: schema, schemaName: name)
        return model
    }

    func text(_ name: String) throws -> String {
        try String(contentsOf: user.appending(path: name), encoding: .utf8)
    }
}
