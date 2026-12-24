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
        var isGuess = false
    }

    /// Where the word being typed is.
    private var word: Place?
    /// Which word that is.
    private var wordNumber = 0
    /// What Chromium said before the word was marked, until it is asked again.
    private var firstAnswer: NSRect?
    /// The word before, if the key that began this one committed it.
    private var committedWord: NSRect?
    /// Whether Chromium did not know the place yet. It does once the page has
    /// got the mark.
    private var isUnknown = false
    /// Whether to ask for another character, too.
    private var isDoubtful = false
    /// Whether the caret may have moved without Scribe since the last word.
    private var mayHaveMoved = true
    /// Whether the client took so long to answer that it is asked nothing
    /// more about this word. Its page is stuck, and Scribe waits for each
    /// answer.
    private var isStuck = false
    /// The last answer since the client was activated, and when it came.
    private var last: (rect: NSRect, time: TimeInterval)?

    /// Another client, or the same one after a while.
    func reset() {
        last = nil
        begin()
    }

    private func begin() {
        if last.map({ hasClick($0.time) }) ?? true {
            mayHaveMoved = true
        }
        word = nil
        wordNumber += 1
        firstAnswer = nil
        committedWord = nil
        isUnknown = false
        isDoubtful = false
        isStuck = false
    }

    /// The client gets a key that Rime left alone.
    func clientGetsKey() {
        mayHaveMoved = true
    }

    // InputMethodKit keeps a client's first answer about a character for as
    // long as text is marked, even that it does not know. For the character
    // after the last one it always gives an error.

    /// A word is about to be marked in the client, where nothing is.
    ///
    /// Chromium is asked now, and again right after the mark, which other apps
    /// are asked after only, because it can move the word to the next line.
    /// What Chromium says then counts, but it can be about text that the page
    /// has not got yet: in an empty field Chromium 150 does not know, and in
    /// editors that use EditContext, such as VS Code's, Chromium 156 can give
    /// the start of the line. What it says now can be an old place, as in a
    /// terminal that got letters itself, or the end of the selected text that
    /// the word replaces.
    ///
    /// `followsCommit` says that the same key has just committed the last
    /// word, which the page has not drawn yet.
    func wordBegins(in client: TextClient, engine: ClientEngine, followsCommit: Bool = false) {
        begin()
        guard engine != .other else { return }
        let number = wordNumber
        let rect = place(ofCharacter: 0, in: client, isChromium: true)
        guard number == wordNumber else { return }
        isDoubtful = mayHaveMoved
        mayHaveMoved = false
        committedWord = followsCommit ? last?.rect : nil
        firstAnswer = rect
        if let rect {
            wordStarts(at: rect)
        } else {
            isUnknown = true
        }
    }

    private func wordStarts(at rect: NSRect) {
        var rect = rect
        if let committedWord, isOnOneLine(rect, committedWord) {
            rect.origin.x = max(rect.minX, committedWord.minX)
        }
        _ = remember(rect)
    }

    /// Whether to ask Chromium once the key is over, when the page has got the
    /// mark: for the place if it did not know, and for the last character of a
    /// word after which the caret may have moved without Scribe.
    func needsCheck(markedLength: Int) -> Bool {
        markedLength > 0 && isUnknown || markedLength > 1 && isDoubtful
    }

    /// Asks Chromium then. Returns nil if the next word began meanwhile.
    func check(in client: TextClient, markedLength: Int) -> NSRect? {
        let number = wordNumber
        guard !isUnknown else {
            let rect = place(ofCharacter: 0, in: client, isChromium: true)
            guard number == wordNumber else { return nil }
            isUnknown = false
            isDoubtful = rect == nil
            return rect.map(remember) ?? rememberGuess()
        }
        let rect = place(ofCharacter: markedLength - 1, in: client, isChromium: true)
        guard number == wordNumber else { return nil }
        isDoubtful = false
        guard let word else { return rememberGuess() }
        guard let rect else { return word.rect }
        // Lower, it is right: the first answers can leave out where a frame
        // is, as in the panels of VS Code extensions. Further left as well:
        // the word replaces text that was selected from its end. Further right
        // it says nothing, since in lines that wrap Monaco is far off.
        let isFurtherLeft = isOnOneLine(rect, word.rect) && isAsHigh(rect, as: word.rect)
            && word.rect.minX - rect.minX > rect.height
        return word.isGuess || isLower(rect, than: word.rect) || isFurtherLeft ? remember(rect) : word.rect
    }

    /// The caret line, or the best guess, for text that is `markedLength`
    /// UTF-16 units long, or for the caret alone when it is 0. Nil if Chromium
    /// does not know it yet, or the next word began while the client was asked.
    func rect(in client: TextClient, engine: ClientEngine, markedLength: Int) -> NSRect? {
        let isChromium = engine != .other
        if markedLength == 0 {
            begin()
        }
        guard !isUnknown else { return nil }
        let number = wordNumber
        if let first = firstAnswer {
            firstAnswer = nil
            // The start of the line comes with another height: that of the
            // text, not of the line. In the address bar of a browser the
            // height changes with the characters.
            if let rect = place(ofCharacter: 0, in: client, isChromium: true),
               isAsHigh(rect, as: first) || engine == .chromiumBrowser && isDoubtful {
                wordStarts(at: rect)
            }
        } else if word == nil || !isChromium, let rect = place(ofCharacter: 0, in: client, isChromium: isChromium) {
            return remember(rect)
        }
        guard number == wordNumber else { return nil }
        if !isChromium, markedLength > 1, word?.isGuess ?? true,
           let rect = place(ofCharacter: markedLength - 1, in: client, isChromium: false) {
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

    private func remember(_ rect: NSRect) -> NSRect {
        word = Place(rect: rect)
        last = (rect, now())
        return rect
    }

    private func rememberGuess() -> NSRect {
        let rect = guess()
        word = Place(rect: rect, isGuess: true)
        return rect
    }

    private func isOnOneLine(_ rect: NSRect, _ other: NSRect) -> Bool {
        abs(rect.midY - other.midY) < rect.height / 2
    }

    private func isLower(_ rect: NSRect, than other: NSRect) -> Bool {
        !isOnOneLine(rect, other) && rect.midY < other.midY
    }

    /// Chromium rounds to whole points.
    private func isAsHigh(_ rect: NSRect, as other: NSRect) -> Bool {
        abs(rect.height - other.height) <= 1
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
