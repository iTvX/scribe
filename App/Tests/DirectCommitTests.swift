import Foundation
import RimeKit
import ScribeConfig
import ScribeCore
import ScribeTestSupport
import ScribeUI
import Testing

/// Text that a key inserts with nothing marked before it, as punctuation is.
@MainActor
@Suite struct DirectCommitTests {
    let log = CallLog()
    let engine = FakeRimeEngine()
    let chordTimer = ManualTimer()
    let keyEndTimer = ManualTimer()
    let session: InputSession

    init() {
        session = InputSession(engine: engine, chordTimer: chordTimer)
        engine.punctuation = [0x2c: "，", 0x5e: "……", 0x3b: ";"]
    }

    func adapter(for engine: ClientEngine, options: [String: Bool] = [:]) -> InputAdapter {
        let adapter = InputAdapter(testing: session, candidates: log, engine: engine, keyEndTimer: keyEndTimer)
        adapter.configuration.appOptions = AppOptions(byBundleID: [log.bundleIdentifier: options])
        return adapter
    }

    func key(_ characters: String, code: UInt16) -> KeyInput {
        KeyInput(kind: .keyDown, keyCode: code, characters: characters, charactersIgnoringModifiers: characters, flags: [])
    }

    var comma: KeyInput { key(",", code: 43) }
    var letter: KeyInput { key("n", code: 45) }
    var command: KeyInput { KeyInput(kind: .flagsChanged, keyCode: 55, characters: nil, charactersIgnoringModifiers: nil, flags: .command) }

    /// The terminal in VS Code would read the "," from the key.
    @Test func aChromiumAppGetsItOnceTheKeyIsOver() {
        let adapter = adapter(for: .chromiumApp)
        // The delay counts from the answer, so nothing may come after this.
        adapter.onStateChange = { #expect(!keyEndTimer.isPending) }
        #expect(adapter.handle(comma, client: log))
        #expect(log.calls == ["mark ，|1"])
        // A client can take up to 7 ms to end a key event.
        #expect(keyEndTimer.interval == 0.008)
        keyEndTimer.fire()
        #expect(log.calls == ["mark ，|1", "insert ，"])
        #expect(!keyEndTimer.isPending)
    }

    /// With the timer that the app uses.
    @Test func itNeedsNoOtherKey() async throws {
        let adapter = InputAdapter(session: session, candidates: log)
        adapter.engine = { _ in .chromiumApp }
        let start = ProcessInfo.processInfo.systemUptime
        _ = adapter.handle(comma, client: log)
        #expect(log.calls == ["mark ，|1"])
        for _ in 0..<5000 where log.calls.count == 1 {
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(log.calls == ["mark ，|1", "insert ，"])
        #expect(ProcessInfo.processInfo.systemUptime - start >= 0.008)
    }

    /// Pages that act on every key or change are common in a browser, and
    /// terminals are not.
    @Test(arguments: [ClientEngine.other, .chromiumBrowser])
    func otherAppsGetItWithTheKey(engine: ClientEngine) {
        #expect(adapter(for: engine).handle(comma, client: log))
        #expect(log.calls == ["insert ，"])
        #expect(!keyEndTimer.isPending)
    }

    @Test func theAppOptionWins() {
        _ = adapter(for: .chromiumBrowser, options: ["defer_direct_commit": true]).handle(comma, client: log)
        #expect(log.calls == ["mark ，|1"])
        keyEndTimer.fire()
        log.calls.removeAll()
        _ = adapter(for: .chromiumApp, options: ["defer_direct_commit": false]).handle(comma, client: log)
        #expect(log.calls == ["insert ，"])
    }

    /// Chromium mistakes only a single UTF-16 unit for what the key types,
    /// and only with nothing marked.
    @Test func whatChromiumTakesAsTextIsInsertedWithTheKey() {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(key("^", code: 22), client: log)
        #expect(log.calls == ["insert ……"])
        _ = adapter.handle(letter, client: log)
        log.calls.removeAll()
        _ = adapter.handle(key(" ", code: 49), client: log)
        #expect(log.calls == ["insert 你好", "hide"])
        _ = adapter.handle(letter, client: log)
        _ = adapter.handle(key("i", code: 34), client: log)
        log.calls.removeAll()
        _ = adapter.handle(key(" ", code: 49), client: log)
        #expect(log.calls == ["insert 你", "hide"])
    }

    @Test func whatTheKeyTypesAnywayIsInsertedWithTheKey() {
        _ = adapter(for: .chromiumApp).handle(key(";", code: 41), client: log)
        #expect(log.calls == ["insert ;"])
    }

    /// Alacritty takes text only this way, and swallows a key after text that
    /// comes between two.
    @Test func markingAndInsertingInOneKeyStaysAsItIs() {
        _ = adapter(for: .chromiumApp, options: ["force_marked_text_for_direct_commit": true]).handle(comma, client: log)
        #expect(log.calls.suffix(2) == ["mark ，|1", "insert ，"])
        #expect(!keyEndTimer.isPending)
    }

    @Test func theNextKeyFindsItInserted() {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        _ = adapter.handle(comma, client: log)
        #expect(log.calls == ["mark ，|1", "insert ，", "mark ，|1"])
        _ = adapter.handle(letter, client: log)
        #expect(log.calls.dropFirst(3) == ["insert ，", "caret", "mark n|1", "caret", "show 你好 你 泥 呢 尼"])
    }

    /// With text still marked, Chromium would not carry out Command-K.
    @Test func aModifierFindsItInserted() {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        #expect(!adapter.handle(command, client: log))
        #expect(log.calls == ["mark ，|1", "insert ，"])
        #expect(!keyEndTimer.isPending)
    }

    @Test(arguments: ["commit", "deactivate", "finish", "close"])
    func theEndFindsItInserted(end: String) {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        switch end {
        case "commit": adapter.commitComposition(client: log)
        case "deactivate": adapter.deactivate(client: log)
        case "finish": adapter.finishComposition()
        default: adapter.close()
        }
        #expect(log.calls.prefix(2) == ["mark ，|1", "insert ，"])
        #expect(log.calls.filter { $0.hasPrefix("insert") }.count == 1)
        #expect(!keyEndTimer.isPending)
    }

    /// Text that comes without a key goes behind it.
    @Test func aChordFindsItInserted() {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        adapter.apply([.commit("as")], to: log)
        #expect(log.calls == ["mark ，|1", "insert ，", "insert as"])
    }

    /// The focus moved to another field, which must not get it too.
    @Test func theTimerLeavesAFieldAloneThatHasNothingMarked() {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        log.isMarked = false
        keyEndTimer.fire()
        #expect(log.calls == ["mark ，|1"])
        // It does not come back with the next key either.
        _ = adapter.handle(command, client: log)
        #expect(log.calls == ["mark ，|1"])
    }

    // InputMethodKit can bring the next key while it waits for the client.

    @Test(arguments: [false, true])
    func aKeyDuringAQuestionFindsItInserted(isAboutTheSelection: Bool) {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        let key = {
            log.onQuestion = nil
            log.onSelectionQuestion = nil
            _ = adapter.handle(letter, client: log)
        }
        if isAboutTheSelection {
            log.onSelectionQuestion = key
        } else {
            log.onQuestion = key
        }
        keyEndTimer.fire()
        #expect(log.calls == ["mark ，|1", "insert ，", "caret", "mark n|1", "caret", "show 你好 你 泥 呢 尼"])
    }

    /// The second comma has to wait for the end of its own key.
    @Test(arguments: [false, true])
    func aCommitDuringTheQuestionWaitsItsOwnTime(isAboutTheSelection: Bool) {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        let key = {
            log.onQuestion = nil
            log.onSelectionQuestion = nil
            _ = adapter.handle(comma, client: log)
        }
        if isAboutTheSelection {
            log.onSelectionQuestion = key
        } else {
            log.onQuestion = key
        }
        keyEndTimer.fire()
        #expect(log.calls == ["mark ，|1", "insert ，", "mark ，|1"])
        keyEndTimer.fire()
        #expect(log.calls == ["mark ，|1", "insert ，", "mark ，|1", "insert ，"])
    }

    @Test func aKeyDuringTheInsertionDoesNotInsertItAgain() {
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(comma, client: log)
        log.onInsert = {
            log.onInsert = nil
            _ = adapter.handle(command, client: log)
        }
        keyEndTimer.fire()
        #expect(log.calls == ["mark ，|1", "insert ，"])
    }

    @Test func textWithoutAKeyIsNotHeldBack() {
        engine.punctuation = [:]
        session.setOption("_chord_typing", true)
        let adapter = adapter(for: .chromiumApp)
        _ = adapter.handle(key("a", code: 0), client: log)
        chordTimer.fire()
        #expect(log.calls == ["insert a"])
        #expect(!keyEndTimer.isPending)
    }
}
