import AppKit

/// Remembers when the mouse was last clicked in other apps, since an input
/// method gets only key events.
///
/// A global monitor for clicks needs no permission, unlike one for keys, and
/// gives each click's own time. `CGEventSource` covers keys as well, but too
/// late: macOS 27 brings its counters and times up to date only every half
/// second, with the times rounded down to it.
@MainActor
final class ClickMonitor {
    static let shared = ClickMonitor()

    private var monitor: Any?
    /// The last few, oldest first, in the time of `NSEvent.timestamp`.
    private var clicks: [TimeInterval] = []

    /// Watches from now on. Doing it only while a modifier key is held would
    /// miss clicks when a slow app hands over the key late.
    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated {
                self?.record(time)
            }
        }
    }

    func record(_ time: TimeInterval) {
        clicks.append(time)
        clicks = clicks.suffix(8)
    }

    func hasClick(after start: TimeInterval, before end: TimeInterval) -> Bool {
        clicks.contains { start < $0 && $0 < end }
    }
}
