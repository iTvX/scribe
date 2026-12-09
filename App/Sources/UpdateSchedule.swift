import Foundation

/// When Scribe looks for an update by itself: once a day. Sparkle's own
/// scheduled check is off (SUEnableAutomaticChecks), because the update it
/// finds waits in a session until it is installed, and 检查更新… would then
/// offer that version even after a newer one is out.
struct UpdateSchedule {
    static let interval: TimeInterval = 24 * 60 * 60
    /// The first look after launch waits, so it is not part of logging in.
    static let delayAfterLaunch: TimeInterval = 5 * 60
    /// How often to see whether a look is due; sleep can skip any timer.
    static let pollInterval: TimeInterval = 15 * 60
    static let lastProbeKey = "LastUpdateProbe"

    var defaults: UserDefaults

    /// Due when it never ran, a day has passed, or the clock went back.
    func isDue(now: Date = .now) -> Bool {
        guard let last = defaults.object(forKey: Self.lastProbeKey) as? Date else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed >= Self.interval || elapsed < 0
    }

    func recordProbe(at date: Date = .now) {
        defaults.set(date, forKey: Self.lastProbeKey)
    }
}
