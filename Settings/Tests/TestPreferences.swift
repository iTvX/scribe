import Foundation
import Testing

/// Preferences that a test keeps in its own directory: a suite named by a path
/// has its file there. One with a plain name leaves it in ~/Library/Preferences
/// for good, even once it has been emptied.
func testPreferences(in directory: URL) throws -> UserDefaults {
    try #require(UserDefaults(suiteName: directory.appending(path: "preferences").path(percentEncoded: false)))
}
