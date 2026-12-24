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
    let keyEndTimer = ManualTimer()
    let caret = NSRect(x: 100, y: 400, width: 1, height: 18)
    /// Two screens side by side.
    let screens = [NSRect(x: 0, y: 0, width: 1000, height: 800), NSRect(x: 1000, y: 0, width: 1000, height: 800)]

    /// An answer that says nothing, as most apps give it.
    nonisolated static let nothing = CaretFinder.Answer(rect: .zero)

    func adapter(for engine: ClientEngine = .other) -> InputAdapter {
        let adapter = InputAdapter(testing: session, candidates: log, engine: engine, keyEndTimer: keyEndTimer)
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

    // Chromium.

    /// What the client says before the first mark, after it, and about the
    /// last character.
    func answer(before: CaretFinder.Answer, after: CaretFinder.Answer, last: CaretFinder.Answer? = nil) {
        log.caret = { [log] index in
            index > 0 ? last ?? after : log.isMarked ? after : before
        }
    }

    @Test(arguments: [ClientEngine.chromiumApp, .chromiumBrowser])
    func chromiumIsAskedBeforeAndAfterTheMark(engine: ClientEngine) {
        let adapter = adapter(for: engine)
        type("n", with: adapter)
        keyEndTimer.fire()
        #expect(log.calls == ["caret", "mark n|1", "caret", "show 你好 你 泥 呢 尼"])
        #expect(log.shownAt == caret)
        // Every word anew, but the same word only once.
        log.calls.removeAll()
        type(" ni", with: adapter)
        #expect(log.calls == [
            "insert 你好", "hide", "caret", "mark n|1", "caret", "show 你好 你 泥 呢 尼", "mark ni|2", "show 你 泥 呢 尼 逆",
        ])
        #expect(!keyEndTimer.isPending)
    }

    /// In an empty field Chromium 150 does not know the place of a character
    /// that the page has not got yet.
    @Test func whatChromiumSaysBeforeTheMarkCountsWhenItDoesNotKnowAfterIt() {
        answer(before: .init(rect: caret), after: Self.nothing)
        type("n", with: adapter(for: .chromiumApp))
        #expect(log.shownAt == caret)
    }

    /// As in the terminal of VS Code after letters typed without marks.
    @Test func whatChromiumDoesNotKnowBeforeTheMarkWaitsForTheKeyToEnd() {
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        #expect(log.calls == ["caret", "mark n|1"])
        keyEndTimer.fire()
        #expect(log.calls.dropFirst(2) == ["caret", "show 你好 你 泥 呢 尼"])
        #expect(log.shownAt == caret)
    }

    /// With a word composed before those letters, it still has the place
    /// before them, until the word is marked.
    @Test(arguments: [NSPoint(x: 60, y: 0), NSPoint(x: -90, y: 1), NSPoint(x: -90, y: -18)])
    func whatChromiumSaysAfterTheMarkCounts(move: NSPoint) {
        let moved = caret.offsetBy(dx: move.x, dy: move.y)
        answer(before: .init(rect: caret), after: .init(rect: moved))
        type("n", with: adapter(for: .chromiumApp))
        #expect(log.shownAt == moved)
    }

    /// Chromium 156 can answer for an editor with EditContext with the start
    /// of the line once a word is marked. The height gives it away.
    @Test func anotherHeightAfterTheMarkIsTheStartOfTheLine() {
        let line = NSRect(x: 400, y: 400, width: 1, height: 21), start = NSRect(x: 100, y: 402, width: 1, height: 17)
        answer(before: .init(rect: line), after: .init(rect: start))
        let adapter = adapter(for: .chromiumApp)
        type("ni", with: adapter)
        #expect(log.shownAt == line)
        keyEndTimer.fire()
        #expect(log.shownAt == line)
    }

    /// The word begins where the selected text did. Until the page has got the
    /// mark, Chromium gives the end that the selection was not drawn from.
    @Test(arguments: [ClientEngine.chromiumApp, .chromiumBrowser])
    func aWordThatReplacesSelectedTextWaitsForTheKeyToEnd(engine: ClientEngine) {
        log.hasSelection = true
        let adapter = adapter(for: engine)
        type("n", with: adapter)
        #expect(log.calls == ["mark n|1"])
        keyEndTimer.fire()
        #expect(log.calls.dropFirst() == ["caret", "show 你好 你 泥 呢 尼"])
        #expect(log.shownAt == caret)
    }

    /// A busy page may not have got the mark by then.
    @Test func theSecondLetterChecksAnAnswerThatCameTooEarly() {
        let end = caret.offsetBy(dx: 96, dy: 0)
        answer(before: .init(rect: end), after: .init(rect: end), last: .init(rect: caret))
        log.hasSelection = true
        let adapter = adapter(for: .chromiumApp)
        type("h", with: adapter)
        keyEndTimer.fire()
        #expect(log.shownAt == end)
        type("a", with: adapter)
        keyEndTimer.fire()
        #expect(log.shownAt == caret)
        type("o", with: adapter)
        #expect(!keyEndTimer.isPending)
    }

    /// A field in the frame of another site gets only a part of the way to the
    /// frame, until something was typed there. A terminal can still have the
    /// place before the user deleted something. In lines that wrap, Monaco has
    /// the second letter far to the right, and in an editor with EditContext
    /// it can be at the start of the line again.
    @Test(arguments: [
        (NSRect(x: 83, y: -104, width: 0, height: 0), true), (NSRect(x: -42, y: -1, width: 0, height: 2), true), (NSRect(x: -80, y: 0, width: 0, height: 0), true),
        (NSRect(x: 9, y: 0, width: 0, height: 0), false), (NSRect(x: 446, y: 0, width: 0, height: 0), false), (NSRect(x: -6, y: 0, width: 0, height: 0), false),
        (NSRect(x: 1, y: 52, width: 0, height: 0), false), (NSRect(x: -80, y: 2, width: 0, height: -4), false),
    ])
    func theSecondLetterCanCorrectThePlace(change: NSRect, corrects: Bool) {
        let second = NSRect(x: caret.minX + change.origin.x, y: caret.minY + change.origin.y, width: 1, height: caret.height + change.size.height)
        answer(before: .init(rect: caret), after: .init(rect: caret), last: .init(rect: second))
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        keyEndTimer.fire()
        type("i", with: adapter)
        #expect(log.shownAt == caret)
        keyEndTimer.fire()
        #expect(log.shownAt == (corrects ? second : caret))
        #expect(log.calls.count { $0.hasPrefix("show") } == (corrects ? 3 : 2))
        type("hao", with: adapter)
        #expect(log.shownAt == (corrects ? second : caret))
        #expect(!keyEndTimer.isPending)
    }

    /// Also when it brings no other candidates.
    @Test func theWindowMovesWithTheSameCandidates() {
        let second = caret.offsetBy(dx: -80, dy: 0)
        answer(before: .init(rect: caret), after: .init(rect: caret), last: .init(rect: second))
        let adapter = adapter(for: .chromiumApp)
        type("ha", with: adapter)
        #expect(log.calls == ["caret", "mark h|1", "caret", "show 好 号", "mark ha|2"])
        keyEndTimer.fire()
        #expect(log.calls.dropFirst(5) == ["caret 1", "show 好 号"])
        #expect(log.shownAt == second)
    }

    /// Asking for it can wait for the page, so only when the caret may have
    /// moved without Scribe.
    @Test(arguments: ["nothing", "Escape", "a shortcut", "a modifier key", "Shift", "another app", "a click", "a click and a message", "another line", "further left"])
    func theSecondLetterIsAskedForOnlyAfterSomethingElse(what: String) {
        let adapter = adapter(for: .chromiumApp)
        var clicks = 0.0
        adapter.caret.now = { 50 }
        adapter.caret.hasClick = { $0 < clicks }
        type("ni", with: adapter)
        keyEndTimer.fire()
        type(" ", with: adapter)
        switch what {
        case "nothing":
            break
        case "Escape":
            _ = adapter.handle(KeyInput(kind: .keyDown, keyCode: 53, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", flags: []), client: log)
        case "a shortcut":
            _ = adapter.handle(KeyInput(kind: .keyDown, keyCode: 9, characters: "v", charactersIgnoringModifiers: "v", flags: .command), client: log)
        case "a modifier key":
            for flags in [MacModifierFlags.command, []] {
                _ = adapter.handle(KeyInput(kind: .flagsChanged, keyCode: 55, characters: nil, charactersIgnoringModifiers: nil, flags: flags), client: log)
            }
        case "Shift":
            for flags in [MacModifierFlags.shift, []] {
                _ = adapter.handle(KeyInput(kind: .flagsChanged, keyCode: 56, characters: nil, charactersIgnoringModifiers: nil, flags: flags), client: log)
            }
        case "another line":
            log.caret = { [caret] _ in .init(rect: caret.offsetBy(dx: 40, dy: 18)) }
        case "further left":
            log.caret = { [caret] _ in .init(rect: caret.offsetBy(dx: -40, dy: 0)) }
        case "a click":
            clicks = 60
        case "a click and a message":
            clicks = 60
            adapter.caret.now = { 70 }
            adapter.apply([.showStatus("中")], to: log)
        default:
            adapter.deactivate(client: log)
            adapter.activate(capsLockOn: false, client: log)
        }
        log.calls.removeAll()
        type("ni", with: adapter)
        let isAsked = !["nothing", "Shift"].contains(what)
        #expect(keyEndTimer.isPending == isAsked)
        keyEndTimer.fire()
        #expect(log.calls.filter { $0.hasPrefix("caret") } == ["caret", "caret"] + (isAsked ? ["caret 1"] : []))
        // The next word follows one of Scribe's.
        clicks = 0
        type(" ni", with: adapter)
        #expect(!keyEndTimer.isPending)
    }

    /// Some schemas commit one word with the first key of the next. The page
    /// has not drawn it yet, and Chromium 156 can answer with the start of the
    /// line.
    @Test func aWordIsNotPlacedBeforeTheOneItsKeyCommitted() {
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        keyEndTimer.fire()
        let word: [SessionAction] = [
            .setMarkedText(MarkedText(text: "h", caret: 1, selectionStart: nil)),
            .showCandidates(CandidateSnapshot(entries: [.init(label: "1", text: "好")])),
        ]
        log.caret = { [caret] _ in .init(rect: caret.offsetBy(dx: -80, dy: 2)) }
        adapter.apply([.commit("你")] + word, to: log)
        #expect(log.shownAt == caret.offsetBy(dx: 0, dy: 2))
        keyEndTimer.fire()
        #expect(log.shownAt == caret.offsetBy(dx: 0, dy: 2))
        // The user may have gone back on the line in between.
        adapter.apply([.commit("好"), .hideCandidates], to: log)
        adapter.apply(word, to: log)
        #expect(log.shownAt == caret.offsetBy(dx: -80, dy: 2))
        // Or the word starts on the next line.
        log.caret = { [caret] _ in .init(rect: caret.offsetBy(dx: -80, dy: -18)) }
        adapter.apply([.commit("好")] + word, to: log)
        #expect(log.shownAt == caret.offsetBy(dx: -80, dy: -18))
    }

    /// Scribe waits for every answer, and so does the user.
    @Test(arguments: [ClientEngine.chromiumApp, .other], [nothing, .init(rect: NSRect(x: 100, y: 400, width: 1, height: 18))])
    func aStuckAppIsAskedOnlyOnceForEachWord(engine: ClientEngine, answer: CaretFinder.Answer) {
        let adapter = adapter(for: engine)
        var time = 0.0
        adapter.caret.now = { time }
        log.caret = { _ in answer }
        log.onQuestion = { time += 0.21 }
        type("n", with: adapter)
        keyEndTimer.fire()
        type("ihao", with: adapter)
        #expect(log.calls.filter { $0.hasPrefix("caret") } == ["caret"])
        #expect(log.shownAt == (answer == Self.nothing ? NSRect(x: 700, y: 490, width: 1, height: 20) : caret))
        type(" n", with: adapter)
        #expect(log.calls.filter { $0.hasPrefix("caret") } == ["caret", "caret"])
        // One that is only busy is asked as usual.
        log.onQuestion = { time += 0.09 }
        type(" n", with: adapter)
        keyEndTimer.fire()
        #expect(log.calls.count { $0.hasPrefix("caret") } == (engine == .other ? 3 : 4))
    }

    @Test func theWindowGetsTheCandidatesOfTheLastKeyBeforeTheCheck() {
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        type("ni", with: adapter)
        #expect(log.calls == ["caret", "mark n|1", "mark ni|2"])
        keyEndTimer.fire()
        #expect(log.calls.dropFirst(3) == ["caret", "show 你 泥 呢 尼 逆"])
    }

    @Test(arguments: ["commit", "deactivate", "close"])
    func aWordThatIsOverIsNotChecked(end: String) {
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        switch end {
        case "commit": type(" ", with: adapter)
        case "deactivate": adapter.deactivate(client: log)
        default: adapter.close()
        }
        log.calls.removeAll()
        keyEndTimer.fire()
        #expect(log.calls == [])
    }

    /// Another controller got the window in the meantime.
    @Test func aWindowThatIsNoLongerItsOwnStaysAsItIs() {
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        adapter.canPresent = { false }
        keyEndTimer.fire()
        #expect(log.shownAt == nil)
        #expect(!keyEndTimer.isPending)
    }

    /// Text can also be marked without a key, as after a click on a candidate
    /// for the first part of the input.
    @Test func aWordThatBeginsWithoutAKeyIsCheckedToo() {
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        adapter.apply([
            .commit("你"), .setMarkedText(MarkedText(text: "h", caret: 1, selectionStart: nil)),
            .showCandidates(CandidateSnapshot(entries: [.init(label: "1", text: "好")])),
        ], to: log)
        #expect(log.shownAt == nil)
        keyEndTimer.fire()
        #expect(log.shownAt == caret)
    }

    // InputMethodKit can bring the next key while it waits for the answer.

    @Test func theWindowGetsTheCandidatesOfAKeyDuringTheCheck() {
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        log.onQuestion = {
            log.onQuestion = nil
            type("i", with: adapter)
        }
        keyEndTimer.fire()
        #expect(log.calls.dropFirst(2) == ["caret", "mark ni|2", "show 你 泥 呢 尼 逆"])
        #expect(log.shownAt == caret)
        // Its place is right.
        keyEndTimer.fire()
        #expect(log.calls.dropFirst(5) == ["caret 1"])
        #expect(!keyEndTimer.isPending)
    }

    @Test func aCommitDuringTheCheckLeavesNoWindow() {
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        log.onQuestion = {
            log.onQuestion = nil
            type(" ", with: adapter)
        }
        keyEndTimer.fire()
        #expect(log.calls.dropFirst(2) == ["caret", "insert 你好", "hide"])
    }

    /// The answer was about the word before.
    @Test func anotherWordDuringTheCheckIsCheckedItself() {
        let next = caret.offsetBy(dx: 0, dy: -300)
        answer(before: Self.nothing, after: .init(rect: caret))
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        log.onQuestion = {
            log.onQuestion = nil
            type(" n", with: adapter)
        }
        keyEndTimer.fire()
        #expect(log.shownAt == nil)
        answer(before: Self.nothing, after: .init(rect: next))
        keyEndTimer.fire()
        #expect(log.shownAt == next)
    }

    /// A chord ends on a timer, while the app does not wait for Scribe, so
    /// that a key can come even before the mark.
    @Test func aWordThatIsOverBeforeItsMarkLeavesNothing() {
        let adapter = adapter(for: .chromiumApp)
        type("n ", with: adapter)
        log.calls.removeAll()
        log.onQuestion = {
            log.onQuestion = nil
            type(" ", with: adapter)
        }
        session.onAsyncActions?(session.handle(KeyEvent(0x6e)).actions)
        #expect(log.calls == ["caret", "insert 你好", "hide"])
        keyEndTimer.fire()
        #expect(!log.isMarked && log.calls.count == 3)
    }

    /// The page is newer than what came with the letter, but the mark is not
    /// there yet.
    @Test func aPageTurnedBeforeTheMarkIsTheOneShown() {
        let adapter = adapter(for: .chromiumApp)
        type("n ", with: adapter)
        log.calls.removeAll()
        log.onQuestion = {
            log.onQuestion = nil
            let pageDown = KeyInput(kind: .keyDown, keyCode: 121, characters: "\u{F72D}", charactersIgnoringModifiers: "\u{F72D}", flags: [])
            _ = adapter.handle(pageDown, client: log)
        }
        session.onAsyncActions?(session.handle(KeyEvent(0x6e)).actions)
        keyEndTimer.fire()
        #expect(log.isMarked)
        #expect(log.calls.filter { $0.hasPrefix("show") } == ["show 逆 拟 腻"])
    }

    /// Another app got the window in the meantime.
    @Test(arguments: [ClientEngine.chromiumApp, .other])
    func anAppThatLosesTheFocusDuringTheQuestionShowsNothing(engine: ClientEngine) {
        let adapter = adapter(for: engine)
        log.caret = { [log, caret] _ in
            if log.isMarked {
                adapter.canPresent = { false }
            }
            return .init(rect: caret)
        }
        type("n", with: adapter)
        #expect(log.calls.suffix(2) == ["mark n|1", "caret"])
        #expect(!keyEndTimer.isPending)
    }

    @Test func aMessageDoesNotFollowToAnotherApp() {
        let adapter = adapter()
        log.onQuestion = { adapter.canPresent = { false } }
        adapter.apply([.showStatus("中")], to: log)
        #expect(log.calls == ["caret"])
    }

    // Answers that say nothing.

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
        let adapter = adapter(for: .chromiumApp)
        type("n", with: adapter)
        keyEndTimer.fire()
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
