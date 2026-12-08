import AppKit

/// A window Sparkle shows, as far as bringing it forward goes.
@MainActor
protocol ForwardableWindow: AnyObject {
    var isVisible: Bool { get }
    var canBecomeKey: Bool { get }
    func orderFrontRegardless()
    func makeKey()
}

extension NSWindow: ForwardableWindow {}

/// Brings Sparkle's windows back in front of the app the user was in.
///
/// Installing a package update asks for an administrator's password once the
/// download is extracted. When the system's password prompt goes away, the
/// system gives focus back to the app the user was in, and the window that
/// next asks to install and relaunch is left behind it, out of sight: Scribe
/// is a background app with no window of its own to come back to.
@MainActor
enum UpdateWindows {
    /// The windows on screen that can take keyboard focus, which leaves out
    /// the candidate window and the menu bar item.
    static func shown<Window: ForwardableWindow>(in windows: [Window]) -> [Window] {
        windows.filter { $0.isVisible && $0.canBecomeKey }
    }

    /// Orders them in front of every other app's windows, which works even
    /// when the system does not let Scribe become the active app, and makes
    /// the first one key.
    static func orderFront<Window: ForwardableWindow>(_ windows: [Window]) {
        for window in windows.reversed() {
            window.orderFrontRegardless()
        }
        windows.first?.makeKey()
    }

    /// Asks to become the active app and orders Sparkle's windows front.
    static func bringForward(_ app: NSApplication = .shared) {
        // All windows: orderedWindows leaves out panels, which Sparkle may use.
        let windows = shown(in: app.windows)
        guard !windows.isEmpty else { return }
        app.activate()
        orderFront(windows)
    }
}
