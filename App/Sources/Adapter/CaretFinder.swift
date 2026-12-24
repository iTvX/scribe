import AppKit

/// Finds the caret, where the candidate window goes, and a place to put the
/// window when the client does not know.
@MainActor
struct CaretFinder {
    /// What the client answered.
    struct Answer: Equatable {
        /// In screen coordinates.
        var rect: NSRect
        /// False when the client gave no height and InputMethodKit made one up.
        var hasHeight = true
    }

    /// The frames of the screens; tests pass fixed ones, like the rest here.
    var screens: () -> [NSRect] = { NSScreen.screens.map(\.frame) }
    /// The screen being typed on, unless macOS cannot tell.
    var activeScreen: () -> NSRect? = { NSScreen.screensHaveSeparateSpaces ? NSScreen.main?.frame : nil }
    var mouse: () -> NSPoint = { NSEvent.mouseLocation }
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var hasClick: (_ after: TimeInterval) -> Bool = { ClickMonitor.shared.hasClick(after: $0, before: .infinity) }

    private enum Source {
        case guess, firstAnswer, settled
    }

    /// Where the word being typed is.
    private var word: (rect: NSRect, source: Source)?
    /// The last answer since the client was activated, and when it came.
    private var last: (rect: NSRect, time: TimeInterval)?

    /// Another client, or the same one after a while.
    mutating func reset() {
        word = nil
        last = nil
    }

    /// A word is about to be marked in the client, where nothing is.
    ///
    /// Chromium has to be asked now. After the mark, InputMethodKit asks for
    /// the place of a character the page has not got yet, and in an empty
    /// field Chromium answers with the corner of the page. It also keeps the
    /// first answer for the whole word. Other apps know best after the mark:
    /// it can move the word to the next line.
    mutating func wordBegins(in client: TextClient, isChromium: Bool) {
        word = nil
        if isChromium {
            _ = rect(in: client, isChromium: true, markedLength: 0)
        }
    }

    /// The caret line, or the best guess, for text that is `markedLength`
    /// UTF-16 units long, or for the caret alone when it is 0.
    mutating func rect(in client: TextClient, isChromium: Bool, markedLength: Int) -> NSRect {
        if markedLength == 0 {
            word = nil
        }
        // Asking Chromium can wait for the page, so as little as possible.
        if word == nil || !isChromium, let rect = known(client.caret(at: 0), isChromium: isChromium) {
            return remember(rect, isChromium ? .firstAnswer : .settled)
        }
        // InputMethodKit keeps its first answer for a character, even that
        // there is none, but has not asked for the last one yet.
        if markedLength > 1, let word, word.source != .settled,
           let rect = known(client.caret(at: markedLength - 1), isChromium: isChromium) {
            // Chromium's first answer can leave out where a frame is, as in
            // the panels of VS Code extensions. A small difference is not
            // worth moving the window for: terminals have one in every word.
            let isRight = word.source == .firstAnswer
                && abs(rect.midY - word.rect.midY) < rect.height / 2 && abs(rect.minX - word.rect.minX) < 100
            return remember(isRight ? word.rect : rect, .settled)
        }
        return word?.rect ?? remember(guess(), .guess)
    }

    private mutating func remember(_ rect: NSRect, _ source: Source) -> NSRect {
        word = (rect, source)
        if source != .guess {
            last = (rect, now())
        }
        return rect
    }

    /// The answer, unless it says that the client does not know: zero, which
    /// is also no answer, what is no number, or a place far off every screen.
    private func known(_ answer: Answer, isChromium: Bool) -> NSRect? {
        guard answer.rect.origin != .zero,
              [answer.rect.minX, answer.rect.minY, answer.rect.height].allSatisfy(\.isFinite),
              // The last line of a window can hang over the edge of the screen.
              screens().contains(where: { $0.insetBy(dx: -100, dy: -100).contains(answer.rect.origin) }),
              // Without a height it is the corner of the page.
              answer.hasHeight || !isChromium
        else { return nil }
        return answer.rect
    }

    /// Where the caret was last, or else at the mouse, which has often just
    /// been clicked there. On another screen it says nothing.
    private func guess() -> NSRect {
        if let last, !hasClick(last.time) {
            return last.rect
        }
        var point = mouse()
        if let screen = activeScreen(), !screen.contains(point) {
            point = NSPoint(x: screen.midX, y: screen.midY)
        }
        return NSRect(x: point.x, y: point.y - 10, width: 1, height: 20)
    }
}
