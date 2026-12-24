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
    var wordRect: NSRect? { word?.rect }
    /// Which word that is.
    private var wordNumber = 0
    /// Whether Chromium still has to be asked again about this word.
    private(set) var needsCheck = false
    /// The last answer since the client was activated, and when it came.
    private var last: (rect: NSRect, time: TimeInterval)?

    /// Another client, or the same one after a while.
    func reset() {
        begin()
        last = nil
    }

    private func begin() {
        word = nil
        wordNumber += 1
        needsCheck = false
    }

    // InputMethodKit keeps a client's first answer about a character for as
    // long as text is marked, even that it does not know. For the character
    // after the last one it always gives an error.

    /// A word is about to be marked in the client, where nothing is.
    ///
    /// Chromium is asked now, and again by `check`. In between, during the
    /// key, it answers for text that the page has not got yet: in an empty
    /// field with the corner of the page. Other apps are asked after the mark,
    /// which can move the word to the next line.
    func wordBegins(in client: TextClient, isChromium: Bool) {
        begin()
        guard isChromium else { return }
        needsCheck = true
        if let rect = place(ofCharacter: 0, in: client, isChromium: true) {
            _ = remember(rect, isDoubtful: !isNearLast(rect))
        }
    }

    /// Asks Chromium again once the page has got the mark. Neither answer can
    /// be trusted alone. Before the mark, Chromium 150 may not know, or have
    /// an old place, as in a terminal after letters typed without marks. After
    /// the mark, Chromium 156 gives another place than the caret in editors
    /// that use EditContext, such as VS Code's.
    ///
    /// Returns the place that counts, or nil if the next word began while the
    /// client was asked.
    func check(in client: TextClient) -> NSRect? {
        let number = wordNumber
        let later = place(ofCharacter: 0, in: client, isChromium: true)
        guard number == wordNumber else { return nil }
        needsCheck = false
        guard let first = word, !first.isGuess else {
            return later.map { remember($0, isDoubtful: !isNearLast($0)) } ?? rememberGuess()
        }
        guard let later else { return first.rect }
        if !isOnOneLine(later, first.rect) {
            word?.isDoubtful = true
        } else if later.minX - first.rect.minX >= Self.wordWidth {
            // An old place is behind the caret.
            return remember(later, isDoubtful: first.isDoubtful)
        }
        return first.rect
    }

    /// The caret line, or the best guess, for text that is `markedLength`
    /// UTF-16 units long, or for the caret alone when it is 0. Nil if the
    /// next word began while the client was asked.
    func rect(in client: TextClient, isChromium: Bool, markedLength: Int) -> NSRect? {
        if markedLength == 0 {
            word = nil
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
            // the panels of VS Code extensions.
            if let word, !word.isGuess, isNear(rect, word.rect) {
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
        let number = wordNumber
        let answer = client.caret(at: index)
        return number == wordNumber ? known(answer, isChromium: isChromium) : nil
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

    /// About as far as a word goes. For less than that, moving the window is
    /// not worth it: in terminals there is a difference in every word.
    private static let wordWidth: CGFloat = 100

    private func isOnOneLine(_ rect: NSRect, _ other: NSRect) -> Bool {
        abs(rect.midY - other.midY) < rect.height / 2
    }

    private func isNear(_ rect: NSRect, _ other: NSRect) -> Bool {
        isOnOneLine(rect, other) && abs(rect.minX - other.minX) < Self.wordWidth
    }

    private func isNearLast(_ rect: NSRect) -> Bool {
        last.map { isNear(rect, $0.rect) } ?? false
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
