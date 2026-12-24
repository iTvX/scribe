import AppKit

/// What draws an app's text, where typing has to take account of it.
enum ClientEngine: Equatable {
    case other
    /// An app that brings Chromium along, as every Electron app does.
    case chromiumApp
    /// A browser built on Chromium, or a web app installed from one.
    case chromiumBrowser

    /// Looks at what is in the app, not at its name: new apps appear all the
    /// time, and a user's squirrel.yaml may replace the whole `app_options`
    /// table, as rime-ice's does.
    init(appAt url: URL) {
        let contents = url.appending(path: "Contents")
        let frameworks = contents.appending(path: "Frameworks")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: frameworks.path)) ?? []
        // Chromium's own framework has it, whatever the app calls it.
        let hasChromium = names.contains {
            $0.hasSuffix(".framework")
                && FileManager.default.fileExists(atPath: frameworks.appending(path: "\($0)/Resources/resources.pak").path)
        }
        let info = NSDictionary(contentsOf: contents.appending(path: "Info.plist"))
        guard hasChromium else {
            // A web app is only a stub; the browser draws its windows.
            self = info?["CrAppModeShortcutID"] == nil ? .other : .chromiumBrowser
            return
        }
        let types = info?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        self = schemes.contains("http") ? .chromiumBrowser : .chromiumApp
    }
}

/// Remembers the engine of every app typed into.
@MainActor
final class ClientEngines {
    static let shared = ClientEngines()

    private var known: [String: ClientEngine] = [:]
    /// Where the copies of an app are that run now, which need not be where
    /// LaunchServices would open it.
    private let runningCopies: (_ bundleID: String) -> [URL]

    init(runningCopies: @escaping (_ bundleID: String) -> [URL] = {
        NSRunningApplication.runningApplications(withBundleIdentifier: $0).compactMap(\.bundleURL)
    }) {
        self.runningCopies = runningCopies
    }

    func engine(of bundleID: String) -> ClientEngine {
        if let engine = known[bundleID] { return engine }
        let copies = runningCopies(bundleID).filter(Self.mayRead)
        // Nothing to remember: the app may move to where it can be read.
        guard !copies.isEmpty else { return .other }
        let engine = copies.map(ClientEngine.init(appAt:)).first { $0 != .other } ?? .other
        known[bundleID] = engine
        return engine
    }

    /// macOS asks the user before an app may read their documents, downloads
    /// or other disks, and typing must never bring that up. Apps seldom run
    /// from there.
    static func mayRead(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/Applications/") || !(path.hasPrefix(home + "/") || path.hasPrefix("/Volumes/"))
    }
}
