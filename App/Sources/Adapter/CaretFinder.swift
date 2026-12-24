import AppKit

/// Finds the caret, where the candidate window goes, and a place to put the
/// window when the client does not know.
@MainActor
final class CaretFinder {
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

    private struct Place {
        var rect: NSRect
        /// Whether it is worth asking for the next character too.
        var isDoubtful = false
        var isGuess = false
    }

    /// Where the word being typed is.
    private var word: Place?
    /// Which word that is.
    private var wordNumber = 0
    /// Whether Chromium did not know the place yet, but will once the page has
    /// got the mark; see `check`.
    private(set) var needsCheck = false
    /// What the client may have got itself: nothing, keys that can have moved
    /// the caret, or text.
    private enum OwnInput: Comparable {
        case none, keys, text
    }
    /// Since the last word.
    private var ownInput = OwnInput.none
    /// Before the word being typed, until the client was asked again.
    private var ownInputBefore = OwnInput.none
    /// Whether the client took so long to answer that it is asked nothing
    /// more about this word. Its page is stuck, and Scribe waits for each
    /// answer.
    private var isStuck = false
    /// The last answer since the client was activated, and when it came.
    private var last: (rect: NSRect, time: TimeInterval)?

    /// Another client, or the same one after a while.
    func reset() {
        begin()
        last = nil
        ownInput = .keys
    }

    private func begin() {
        word = nil
        wordNumber += 1
        needsCheck = false
        ownInputBefore = .none
        isStuck = false
    }

    /// The client gets a key that Rime left alone.
    func clientGetsKey(typingText: Bool) {
        ownInput = max(ownInput, typingText ? .text : .keys)
    }

    // InputMethodKit keeps a client's first answer about a character for as
    // long as text is marked, even that it does not know. For the character
    // after the last one it always gives an error.

    /// A word is about to be marked in the client, where nothing is.
    ///
    /// Chromium is asked now. During the key, after the mark, it answers for
    /// text that the page has not got yet: in an empty field Chromium 150
    /// does not know then, and Chromium 156 gives the start of the line in
    /// editors that use EditContext, such as VS Code's. Other apps are asked
    /// after the mark, which can move the word to the next line.
    ///
    /// `followsCommit` says that the same key has just committed the last
    /// word, which the page has not drawn yet. Chromium 156 can then answer
    /// with the start of the line.
    func wordBegins(in client: TextClient, isChromium: Bool, followsCommit: Bool = false) {
        begin()
        let own = ownInput
        ownInput = .none
        guard isChromium else { return }
        ownInputBefore = own
        guard var rect = place(ofCharacter: 0, in: client, isChromium: true) else {
            needsCheck = true
            return
        }
        if followsCommit, let last, isOnOneLine(rect, last.rect) {
            rect.origin.x = max(rect.minX, last.rect.minX)
        }
        _ = remember(rect, isDoubtful: !isNearLast(rect))
    }

    /// The word is marked, still in the same key.
    ///
    /// What Chromium 150 says before the mark can be an old place, as in a
    /// terminal that got letters itself. It knows the new one now. After keys
    /// that typed nothing, Chromium 156 can give the start of the line now, so
    /// then the place further on in the text counts.
    func wordIsMarked(in client: TextClient) {
        let own = ownInputBefore
        ownInputBefore = .none
        guard own != .none, let word,
              let rect = place(ofCharacter: 0, in: client, isChromium: true), rect != word.rect,
              own == .text || isFurtherOn(rect, than: word.rect)
        else { return }
        _ = remember(rect, isDoubtful: true)
    }

    /// Asks Chromium again once the page has got the mark.
    ///
    /// Returns nil if the next word began while the client was asked.
    func check(in client: TextClient) -> NSRect? {
        let number = wordNumber
        let rect = place(ofCharacter: 0, in: client, isChromium: true)
        guard number == wordNumber else { return nil }
        needsCheck = false
        return rect.map { remember($0, isDoubtful: !isNearLast($0)) } ?? rememberGuess()
    }

    /// The caret line, or the best guess, for text that is `markedLength`
    /// UTF-16 units long, or for the caret alone when it is 0. Nil if the
    /// next word began while the client was asked.
    func rect(in client: TextClient, isChromium: Bool, markedLength: Int) -> NSRect? {
        if markedLength == 0 {
            begin()
        }
        let number = wordNumber
        // Asking Chromium can wait for the page, so as little as possible.
        if word == nil || !isChromium, let rect = place(ofCharacter: 0, in: client, isChromium: isChromium) {
            return remember(rect, isDoubtful: isChromium && !isNearLast(rect))
        }
        guard number == wordNumber else { return nil }
        if markedLength > 1, word?.isDoubtful ?? true,
           let rect = place(ofCharacter: markedLength - 1, in: client, isChromium: isChromium) {
            // Chromium's first answers can leave out where a frame is, as in
            // the panels of VS Code extensions. In lines that wrap, Monaco has
            // this character far off, but not lower.
            if let word, !word.isGuess, !isLower(rect, than: word.rect) {
                return remember(word.rect)
            }
            return remember(rect)
        }
        guard number == wordNumber else { return nil }
        return word?.rect ?? rememberGuess()
    }

    /// What the client says, unless it does not know, or the next word began
    /// while it was asked: InputMethodKit can bring a key during that time.
    private func place(ofCharacter index: Int, in client: TextClient, isChromium: Bool) -> NSRect? {
        guard !isStuck else { return nil }
        let number = wordNumber, start = now()
        let answer = client.caret(at: index)
        guard number == wordNumber else { return nil }
        // Pages that are only busy answer within 0.1 seconds.
        isStuck = now() - start > 0.2
        return known(answer, isChromium: isChromium)
    }

    private func remember(_ rect: NSRect, isDoubtful: Bool = false) -> NSRect {
        word = Place(rect: rect, isDoubtful: isDoubtful)
        last = (rect, now())
        return rect
    }

    private func rememberGuess() -> NSRect {
        let rect = guess()
        word = Place(rect: rect, isDoubtful: true, isGuess: true)
        return rect
    }

    private func isOnOneLine(_ rect: NSRect, _ other: NSRect) -> Bool {
        abs(rect.midY - other.midY) < rect.height / 2
    }

    private func isLower(_ rect: NSRect, than other: NSRect) -> Bool {
        !isOnOneLine(rect, other) && rect.midY < other.midY
    }

    /// Whether a place comes after another in the text.
    private func isFurtherOn(_ rect: NSRect, than other: NSRect) -> Bool {
        isLower(rect, than: other) || isOnOneLine(rect, other) && rect.minX > other.minX
    }

    /// Whether it is on the line of the last answer, about as far away as a
    /// word goes.
    private func isNearLast(_ rect: NSRect) -> Bool {
        last.map { isOnOneLine(rect, $0.rect) && abs(rect.minX - $0.rect.minX) < 100 } ?? false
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
