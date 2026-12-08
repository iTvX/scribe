import Foundation

/// Notices when Scribe is launched again within two seconds of a launch that
/// did not end in a clean quit, which means it is crashing at startup, most
/// likely because of a broken configuration. Scribe then starts without
/// Rime, as Squirrel does, so the user can still type and fix the
/// configuration.
///
/// A clean quit does not count: the system starts an input method again at
/// once when it is quit while selected, as when an update quits it, and that
/// must not look like a crash. Squirrel counts every launch.
struct LaunchGuard {
    /// Key into Localizable.strings for the spoken warning.
    static let warningKey = "launch_problem"

    let file: URL

    static let standard = LaunchGuard(
        file: FileManager.default.temporaryDirectory.appending(path: "scribe-launch.json")
    )

    /// The last launch, and whether it has quit cleanly since.
    private struct Record: Codable {
        var launched: Double
        var quitCleanly: Bool
    }

    /// Records this launch and returns whether the previous one was less
    /// than two seconds ago and did not quit cleanly.
    func isRelaunchTooSoon(now: Date = Date()) -> Bool {
        let previous = read()
        write(Record(launched: now.timeIntervalSince1970, quitCleanly: false))
        guard let previous, !previous.quitCleanly else { return false }
        let elapsed = now.timeIntervalSince1970 - previous.launched
        return elapsed >= 0 && elapsed < 2
    }

    /// Notes that this launch is quitting cleanly, so that being started
    /// again at once is not taken for a crash.
    func recordCleanQuit() {
        guard var record = read() else { return }
        record.quitCleanly = true
        write(record)
    }

    private func read() -> Record? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let record = try? JSONDecoder().decode(Record.self, from: data) {
            return record
        }
        // Up to 0.2.2 the file held only the launch time, and quits were not recorded.
        return (try? JSONDecoder().decode(Double.self, from: data)).map { Record(launched: $0, quitCleanly: false) }
    }

    private func write(_ record: Record) {
        try? JSONEncoder().encode(record).write(to: file, options: .atomic)
    }
}
