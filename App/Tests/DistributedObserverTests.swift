import Foundation
import Testing

/// AppKit suspends distributed notifications when an app stops being active.
/// The notifications here are the test's own, never Scribe's.
@MainActor @Suite(.serialized) struct DistributedObserverTests {
    @Test func arrivesWhileNotificationsAreSuspended() async throws {
        let center = DistributedNotificationCenter.default()
        let name = Notification.Name("io.github.itvx.scribe.tests.\(UUID().uuidString)")
        var received = 0
        var observer: DistributedObserver? = DistributedObserver(name) { received += 1 }
        #expect(observer != nil)
        let wasSuspended = center.suspended
        center.suspended = true
        defer { center.suspended = wasSuspended }

        // As macOS posts an input source change: nothing about delivery.
        center.postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: false)
        for _ in 0..<100 where received == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(received == 1)

        observer = nil
        center.postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
        try await Task.sleep(for: .milliseconds(200))
        #expect(received == 1)
    }
}
