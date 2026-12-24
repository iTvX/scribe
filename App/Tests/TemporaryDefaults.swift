import Foundation

/// User defaults for one test, in a temporary directory that goes with them:
/// a suite named by a path has its file there. One with a plain name leaves it
/// in ~/Library/Preferences for good, even once it has been emptied.
final class TemporaryDefaults {
    let defaults: UserDefaults
    private let directory = FileManager.default.temporaryDirectory
        .appending(path: "scribe-defaults-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() {
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: directory.appending(path: "defaults").path(percentEncoded: false))!
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}
