import AppKit
import ScribeCore
import ScribeTestSupport
import ScribeUI
import Testing

/// Where the candidate window goes, by what the client says about the caret.
@MainActor
@Suite struct CaretFinderTests {
    let log = CallLog()
    let session = InputSession(engine: FakeRimeEngine())
    let caret = NSRect(x: 100, y: 400, width: 1, height: 18)
    /// Two screens side by side.
    let screens = [NSRect(x: 0, y: 0, width: 1000, height: 800), NSRect(x: 1000, y: 0, width: 1000, height: 800)]

    /// An answer that says nothing, as most apps give it.
    nonisolated static let nothing = CaretFinder.Answer(rect: .zero)

    func adapter(for engine: ClientEngine = .other) -> InputAdapter {
        let adapter = InputAdapter(testing: session, candidates: log, engine: engine)
        adapter.caret.screens = { [screens] in screens }
        adapter.caret.activeScreen = { [screens] in screens[0] }
        adapter.caret.mouse = { NSPoint(x: 700, y: 500) }
        return adapter
    }

    /// Types letters that all belong to one word.
    func type(_ letters: String, with adapter: InputAdapter) {
        for letter in letters {
            _ = adapter.handle(KeyInput(
                kind: .keyDown, keyCode: letter == " " ? 49 : 0, characters: String(letter),
                charactersIgnoringModifiers: String(letter), flags: []
            ), client: log)
        }
    }

    var questions: [String] {
        log.calls.filter { !$0.hasPrefix("show") && $0 != "hide" }
    }

    /// After the mark an app knows whether the word went to the next line.
    @Test func mostAppsAreAskedAfterTheMark() {
        type("ni", with: adapter())
        #expect(questions == ["mark n|1", "caret", "mark ni|2", "caret"])
        #expect(log.shownAt == caret)
    }

    /// The page gets the mark late, and until then Chromium answers for an
    /// empty field with the corner of the page.
    @Test(arguments: [ClientEngine.chromiumApp, .chromiumBrowser])
    func chromiumIsAskedBeforeTheMark(engine: ClientEngine) {
        log.caret = { [log, caret] index in
            log.hasMarkedText && index == 0 ? .init(rect: NSRect(x: 20, y: 700, width: 1, height: 12), hasHeight: false) : .init(rect: caret)
        }
        let adapter = adapter(for: engine)
        type("nih", with: adapter)
        #expect(questions == ["caret", "mark n|1", "mark ni|2", "caret 1", "mark ni h|4"])
        #expect(log.shownAt == caret)
        // Every word anew.
        log.calls.removeAll()
        type(" n", with: adapter)
        #expect(questions == ["insert 你", "caret", "mark n|1"])
    }

    /// Chromium 150 gives a field in the frame of another site only half the
    /// way to the frame, until something was typed there.
    @Test func aWrongFirstAnswerIsCorrectedOnce() {
        log.caret = { [caret] in .init(rect: $0 == 0 ? caret.offsetBy(dx: -42, dy: 52) : caret.offsetBy(dx: 9, dy: 0)) }
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        #expect(log.shownAt == caret.offsetBy(dx: -42, dy: 52))
        type("i", with: adapter)
        #expect(log.shownAt == caret.offsetBy(dx: 9, dy: 0))
        type("hao", with: adapter)
        #expect(log.shownAt == caret.offsetBy(dx: 9, dy: 0))
        #expect(log.calls.filter { $0.hasPrefix("caret") } == ["caret", "caret 1"])
    }

    /// xterm.js puts every word but the first of a line a little too far to
    /// the right, and a window that jumps with each word would be worse.
    @Test(arguments: [9, -22, -99])
    func aSmallDifferenceDoesNotMoveTheWindow(distance: CGFloat) {
        log.caret = { [caret] in .init(rect: $0 == 0 ? caret : caret.offsetBy(dx: distance, dy: 1)) }
        type("ni", with: adapter(for: .chromiumApp))
        #expect(log.shownAt == caret)
    }

    @Test(arguments: [-101, 101])
    func aLargeOneDoes(distance: CGFloat) {
        log.caret = { [caret] in .init(rect: $0 == 0 ? caret : caret.offsetBy(dx: distance, dy: 0)) }
        type("ni", with: adapter(for: .chromiumApp))
        #expect(log.shownAt == caret.offsetBy(dx: distance, dy: 0))
    }

    /// InputMethodKit repeats what it was told about a character first, so
    /// only another one can bring something new.
    @Test func anAppThatDidNotKnowIsAskedForTheLastCharacter() {
        log.caret = { [caret] in $0 == 5 ? .init(rect: caret) : Self.nothing }
        let adapter = adapter()
        type("ni", with: adapter)
        #expect(questions == ["mark n|1", "caret", "mark ni|2", "caret", "caret 1"])
        log.calls.removeAll()
        // The window stays while its candidates do.
        type("hao", with: adapter)
        #expect(questions == ["mark ni h|4", "mark ni ha|5", "mark ni hao|6", "caret", "caret 5"])
        #expect(log.shownAt == caret)
        // What is known now stays known.
        log.calls.removeAll()
        type("n", with: adapter)
        #expect(questions == ["mark ni hao n|8", "caret"])
        #expect(log.shownAt == caret)
    }

    // What says that an app does not know where the caret is. The window goes
    // to the mouse then.

    @Test(arguments: [
        nothing,
        .init(rect: NSRect(x: 0, y: 0, width: 1, height: 18)),
        .init(rect: NSRect(x: CGFloat.nan, y: 400, width: 1, height: 18)),
        .init(rect: NSRect(x: 100, y: CGFloat.infinity, width: 1, height: 18)),
        .init(rect: NSRect(x: 100, y: 400, width: 1, height: CGFloat.nan)),
        // A field that a page keeps out of sight.
        .init(rect: NSRect(x: -129_000, y: 400, width: 1, height: 18)),
        .init(rect: NSRect(x: 100, y: -101, width: 1, height: 18)),
    ])
    func whatNobodyCanUseIsNoAnswer(answer: CaretFinder.Answer) {
        log.caret = { _ in answer }
        type("n", with: adapter())
        #expect(log.shownAt == NSRect(x: 700, y: 490, width: 1, height: 20))
    }

    @Test(arguments: [
        NSRect(x: 100, y: 0, width: 1, height: 18),
        NSRect(x: 0, y: 400, width: 1, height: 18),
        // The last line of a window that hangs over the edge.
        NSRect(x: 100, y: -30, width: 1, height: 18),
        NSRect(x: 1500, y: 400, width: 1, height: 18),
    ])
    func placesAtAnEdgeAndOnAnotherScreenAreUsed(rect: NSRect) {
        log.caret = { _ in .init(rect: rect) }
        type("n", with: adapter())
        #expect(log.shownAt == rect)
    }

    /// Only Chromium always gives the height of a caret it knows.
    @Test func anAnswerWithoutAHeightIsUsedUnlessItIsChromiums() {
        log.caret = { [caret] _ in .init(rect: caret, hasHeight: false) }
        type("n", with: adapter())
        #expect(log.shownAt == caret)
        _ = session.clearComposition()
        type("n", with: adapter(for: .chromiumApp))
        #expect(log.shownAt == NSRect(x: 700, y: 490, width: 1, height: 20))
    }

    // Where the window goes when the app does not know.

    @Test func theWindowGoesWhereTheCaretWasLast() {
        let adapter = adapter()
        type("n ", with: adapter)
        log.caret = { _ in Self.nothing }
        type("n", with: adapter)
        #expect(log.shownAt == caret)
    }

    @Test func aClickOrAnotherWindowMakesTheLastPlaceUseless() {
        let adapter = adapter()
        adapter.caret.now = { 50 }
        type("n ", with: adapter)
        log.caret = { _ in Self.nothing }
        adapter.caret.hasClick = { $0 == 50 }
        type("n", with: adapter)
        #expect(log.shownAt?.origin == NSPoint(x: 700, y: 490))
        adapter.caret.hasClick = { _ in false }
        adapter.deactivate(client: log)
        adapter.activate(capsLockOn: false, client: log)
        type("n", with: adapter)
        #expect(log.shownAt?.origin == NSPoint(x: 700, y: 490))
    }

    /// The window must not follow the mouse while a word is typed.
    @Test func aGuessHoldsForTheWholeWord() {
        log.caret = { _ in Self.nothing }
        let adapter = adapter()
        type("n", with: adapter)
        adapter.caret.mouse = { NSPoint(x: 10, y: 10) }
        type("i", with: adapter)
        #expect(log.shownAt?.origin == NSPoint(x: 700, y: 490))
        type(" n", with: adapter)
        #expect(log.shownAt?.origin == NSPoint(x: 10, y: 0))
    }

    @Test func aMouseOnAnotherScreenSaysNothing() {
        log.caret = { _ in Self.nothing }
        let adapter = adapter()
        adapter.caret.mouse = { NSPoint(x: 1200, y: 500) }
        type("n ", with: adapter)
        #expect(log.shownAt?.origin == NSPoint(x: 500, y: 390))
        // Unless macOS cannot say which screen is being typed on.
        adapter.caret.activeScreen = { nil }
        type("n", with: adapter)
        #expect(log.shownAt?.origin == NSPoint(x: 1200, y: 490))
    }

    /// The caret can move between two announcements with no word in between.
    @Test func anAnnouncementAsksAgain() {
        let adapter = adapter(for: .chromiumApp)
        adapter.apply([.showStatus("中")], to: log)
        #expect(log.shownAt == caret)
        log.caret = { [caret] _ in .init(rect: caret.offsetBy(dx: 0, dy: -100)) }
        adapter.apply([.showStatus("A")], to: log)
        #expect(log.shownAt == caret.offsetBy(dx: 0, dy: -100))
    }
}
