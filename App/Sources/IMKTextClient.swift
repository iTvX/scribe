import AppKit
import InputMethodKit
import ScribeCore

/// A client application's text field, as InputMethodKit presents it.
///
/// InputMethodKit calls input controllers on the main thread, and this is
/// only used there; it is Sendable so the controller can pass it to the main
/// actor.
struct IMKTextClient: @unchecked Sendable {
    private let client: any IMKTextInput
    /// Gives the attributes that mark the marked text.
    private weak var controller: IMKInputController?

    init?(_ sender: Any?, controller: IMKInputController) {
        guard let client = sender as? any IMKTextInput else { return nil }
        self.client = client
        self.controller = controller
    }

    var bundleIdentifier: String {
        client.bundleIdentifier() ?? "unknown client"
    }

    /// Types with this keyboard layout while Scribe is active, such as
    /// "com.apple.keylayout.ABC".
    func overrideKeyboard(named layout: String) {
        client.overrideKeyboard(withKeyboardNamed: layout)
    }
}

extension IMKTextClient: TextClient {
    private static let noReplacement = NSRange(location: NSNotFound, length: 0)

    func insertText(_ text: String) {
        client.insertText(text, replacementRange: Self.noReplacement)
    }

    func setMarkedText(_ text: MarkedText) {
        client.setMarkedText(
            text.attributedString { [controller] style, range in
                controller?.markAttributes(style, range) ?? [:]
            },
            selectionRange: text.selectionRange,
            replacementRange: Self.noReplacement
        )
    }

    /// InputMethodKit gives no range when nothing is marked, and also when the
    /// app has not answered for 2 seconds, which says nothing about its text.
    var hasMarkedText: Bool {
        let start = ProcessInfo.processInfo.systemUptime
        let range = client.markedRange()
        return range.location != NSNotFound || range.length != NSNotFound
            || ProcessInfo.processInfo.systemUptime - start > 1
    }

    var hasSelection: Bool {
        let range = client.selectedRange()
        return range.location != NSNotFound && range.length > 0
    }

    func caret(at index: Int) -> CaretFinder.Answer {
        var rect = NSRect.zero
        let attributes = client.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
        // The client's own height; in the rectangle InputMethodKit replaces 0.
        let height = attributes?["IMKLineHeight"] as? NSNumber
        return CaretFinder.Answer(rect: rect, hasHeight: height?.doubleValue != 0)
    }

    /// Only the page itself knows which character is at a point, so Chromium
    /// asks it, and waits up to 1.5 seconds for the answer. The point is in
    /// the field, since a <webview> is another page than the one around it.
    func waitForPage() {
        let start = ProcessInfo.processInfo.systemUptime
        let caret = caret(at: 0).rect
        // Chromium 150 may have asked the page for that already.
        guard ProcessInfo.processInfo.systemUptime - start < 1 else { return }
        var isMarked = ObjCBool(false)
        _ = client.characterIndex(
            for: NSPoint(x: caret.midX, y: caret.midY), tracking: kIMKNearestBoundaryMode, inMarkedRange: &isMarked
        )
    }
}
