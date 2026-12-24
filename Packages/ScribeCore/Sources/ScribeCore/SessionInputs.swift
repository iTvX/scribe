import Foundation

/// Which way the candidate window asks to move the caret in the input.
public enum CaretMove: Equatable, Sendable {
    case towardStart
    case towardEnd
}

public enum PageDirection: Equatable, Sendable {
    case up
    case down
}

/// Calls back once, after a delay. Tests fire it by hand.
@MainActor
public protocol OneShotTimer: AnyObject {
    /// Replaces any pending firing.
    func start(after interval: TimeInterval, _ fire: @escaping @MainActor () -> Void)
    func cancel()
}

/// A timer that fires only when told to.
@MainActor
public final class ManualTimer: OneShotTimer {
    private var pending: (@MainActor () -> Void)?
    /// How long it was last told to wait.
    public private(set) var interval: TimeInterval?

    public init() {}

    public var isPending: Bool {
        pending != nil
    }

    public func start(after interval: TimeInterval, _ fire: @escaping @MainActor () -> Void) {
        self.interval = interval
        pending = fire
    }

    public func cancel() {
        pending = nil
    }

    /// Fires the pending timer, if any.
    public func fire() {
        let fire = pending
        pending = nil
        fire?()
    }
}
