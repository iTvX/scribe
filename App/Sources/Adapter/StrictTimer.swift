import Foundation
import ScribeCore

/// Fires on the main queue within about a quarter of a millisecond, where
/// `Timer` and `asyncAfter` come 1 to 2 ms late.
@MainActor
final class StrictTimer: OneShotTimer {
    private var source: (any DispatchSourceTimer)?

    func start(after interval: TimeInterval, _ fire: @escaping @MainActor () -> Void) {
        cancel()
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        source.schedule(deadline: .now() + interval, leeway: .nanoseconds(0))
        source.setEventHandler {
            MainActor.assumeIsolated {
                fire()
            }
        }
        source.activate()
        self.source = source
    }

    func cancel() {
        source?.cancel()
        source = nil
    }
}
