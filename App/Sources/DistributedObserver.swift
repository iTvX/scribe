import Foundation

/// Calls `action` on the main actor for a distributed notification, even
/// while they are held back.
///
/// AppKit suspends them when an app that was active no longer is, which
/// Scribe is after an update window was open. Observers added with a block
/// then get nothing until the app is active again, unless the sender asks
/// for immediate delivery; macOS does not for an input source change.
/// Squirrel registers this way too.
final class DistributedObserver: NSObject {
    private let action: @MainActor @Sendable () -> Void

    init(_ name: Notification.Name, action: @escaping @MainActor @Sendable () -> Void) {
        self.action = action
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(received), name: name, object: nil, suspensionBehavior: .deliverImmediately)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func received(_ notification: Notification) {
        let action = action
        DispatchQueue.main.async {
            MainActor.assumeIsolated { action() }
        }
    }
}
