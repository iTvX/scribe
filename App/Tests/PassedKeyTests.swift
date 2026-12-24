import Foundation
import RimeKit
import ScribeConfig
import ScribeCore
import ScribeTestSupport
import Testing

/// Keys that the client gets itself after text. Terminals made with xterm.js
/// forget the text if they get both together.
@MainActor
@Suite struct PassedKeyTests {
    @MainActor final class Clock {
        var time = 100.0
    }

    let log = CallLog()
    let clock = Clock()
    let engine = FakeRimeEngine()
    let keyEndTimer = ManualTimer()
    let session: InputSession

    init() {
        session = InputSession(engine: engine, chordTimer: ManualTimer())
        engine.punctuation = [0x2c: "，", 0x5e: "……"]
    }

    func adapter(for engine: ClientEngine = .chromiumApp) -> InputAdapter {
        let adapter = InputAdapter(testing: session, candidates: log, engine: engine, keyEndTimer: keyEndTimer)
        adapter.uptime = { clock.time }
        adapter.pause = {
            clock.time += $0
            log.calls.append("pause \(Int($0 * 1000))")
        }
        return adapter
    }

    enum Key {
        case comma, dots, letter, capital, space, enter, paste, command, shift

        var input: KeyInput {
            switch self {
            case .comma: down(",", code: 43)
            case .dots: down("^", code: 22, flags: .shift)
            case .letter: down("n", code: 45)
            case .capital: down("N", code: 45, flags: .shift)
            case .space: down(" ", code: 49)
            case .enter: down("\r", code: 36)
            case .paste: down("v", code: 9, flags: .command)
            case .command: flags(.command, code: 55)
            case .shift: flags(.shift, code: 56)
            }
        }

        private func down(_ characters: String, code: UInt16, flags: MacModifierFlags = []) -> KeyInput {
            KeyInput(kind: .keyDown, keyCode: code, characters: characters, charactersIgnoringModifiers: characters, flags: flags)
        }

        private func flags(_ flags: MacModifierFlags, code: UInt16) -> KeyInput {
            KeyInput(kind: .flagsChanged, keyCode: code, characters: nil, charactersIgnoringModifiers: nil, flags: flags)
        }
    }

    /// Types the keys, each this long after the last, and returns what the
    /// last one did.
    func type(_ keys: [Key], every interval: TimeInterval, in adapter: InputAdapter) -> [String] {
        for key in keys {
            if interval > 0.008, keyEndTimer.isPending {
                clock.time += 0.008
                keyEndTimer.fire()
                clock.time -= 0.008
            }
            clock.time += interval
            log.calls.removeAll()
            _ = adapter.handle(key.input, client: log)
        }
        return log.calls
    }

    /// A page that waits for its app just then would hold up both.
    @Test func ordinaryWordsAskNothing() {
        #expect(type([.letter, .space, .enter], every: 0.1, in: adapter()).isEmpty)
        #expect(type([.letter, .capital], every: 0.1, in: adapter()) == ["insert 你好", "hide"])
    }

    /// The page may be busy, which nothing else tells.
    @Test(arguments: [[Key.comma, .enter], [.dots, .enter], [.comma, .command], [.comma, .letter, .space, .enter]])
    func theKeyAfterPunctuationWaitsForThePage(keys: [Key]) {
        let adapter = adapter()
        #expect(type(keys, every: 0.1, in: adapter) == ["wait"])
        // The next key has no text before it.
        #expect(type([.enter], every: 0.1, in: adapter).isEmpty)
    }

    /// A page is hardly ever busy for longer.
    @Test func punctuationCountsForASecond() {
        #expect(type([.comma, .enter], every: 1, in: adapter()) == ["wait"])
        #expect(type([.comma, .enter], every: 1.01, in: adapter()).isEmpty)
        // A word does not make it last longer, and the next mark counts anew.
        #expect(type([.comma, .letter, .space, .enter], every: 0.4, in: adapter()).isEmpty)
        #expect(type([.comma, .comma, .enter], every: 0.6, in: adapter()) == ["wait"])
    }

    /// The question for the caret can take that long, before the punctuation
    /// is inserted.
    @Test func theTimeCountsFromWhenThePageGetsTheText() {
        let adapter = adapter()
        _ = type([.comma], every: 0.1, in: adapter)
        clock.time += 1.5
        #expect(type([.enter], every: 0.004, in: adapter) == ["insert ，", "wait", "pause 16", "wait"])
    }

    /// A page that was busy still has to read the text, however short the
    /// rest of its work was. Chromium gives up after 1.5 seconds.
    @Test(arguments: [
        (0.0035, ["wait"]), (0.005, ["wait", "pause 16", "wait"]), (0.1, ["wait", "pause 16", "wait"]), (1.5, ["wait"]),
    ])
    func onlyAPageThatWasBusyGetsMoreTime(answer: TimeInterval, calls: [String]) {
        log.onWait = { clock.time += answer }
        #expect(type([.comma, .enter], every: 0.1, in: adapter()) == calls)
    }

    /// It may be waiting for its app, which would stand still each time.
    @Test func aPageThatGaveNoAnswerIsNotAskedForAMinute() {
        let adapter = adapter()
        log.onWait = { clock.time += 1.5 }
        _ = type([.comma, .enter], every: 0.1, in: adapter)
        log.onWait = nil
        #expect(type([.comma, .enter], every: 0.1, in: adapter).isEmpty)
        #expect(type([.comma, .enter], every: 0.004, in: adapter) == ["insert ，", "pause 32"])
        clock.time += 58
        #expect(type([.comma, .enter], every: 0.1, in: adapter).isEmpty)
        clock.time += 2
        #expect(type([.comma, .enter], every: 0.1, in: adapter) == ["wait"])
    }

    /// Only busy: it is asked the next time as well.
    @Test func aPageThatAnswersLateIsAskedAgain() {
        let adapter = adapter()
        log.onWait = { clock.time += 0.45 }
        for _ in 0..<2 {
            #expect(type([.comma, .enter], every: 0.1, in: adapter) == ["wait", "pause 16", "wait"])
        }
    }

    /// InputMethodKit can bring the key while the client gets the text.
    @Test func aKeyDuringTheInsertionWaits() {
        let adapter = adapter()
        _ = type([.comma], every: 0.1, in: adapter)
        log.onInsert = {
            log.onInsert = nil
            _ = adapter.handle(Key.enter.input, client: log)
        }
        log.calls.removeAll()
        keyEndTimer.fire()
        #expect(log.calls == ["insert ，", "wait", "pause 16", "wait"])
        #expect(type([.enter], every: 0.1, in: adapter).isEmpty)
    }

    /// As when they queued up while the app was busy.
    @Test(arguments: [
        ([Key.comma, .enter], ["insert ，", "wait", "pause 16", "wait"]),
        ([.comma, .command], ["insert ，", "wait", "pause 16", "wait"]),
        // Tools that type can leave out the key for Command.
        ([.comma, .paste], ["insert ，", "wait", "pause 16", "wait"]),
        ([.letter, .space, .enter], ["wait", "pause 16", "wait"]),
    ])
    func keysThatComeAtOnceGiveThePageTime(keys: [Key], calls: [String]) {
        #expect(type(keys, every: 0.004, in: adapter()) == calls)
    }

    /// Hardly anybody types that fast.
    @Test(arguments: [([Key.comma, .enter], ["wait"]), ([.letter, .space, .enter], [])])
    func keysThatQueuedUpAreLessThan32MillisecondsApart(keys: [Key], calls: [String]) {
        #expect(type(keys, every: 0.03, in: adapter()) == ["wait", "pause 16", "wait"])
        #expect(type(keys, every: 0.045, in: adapter()) == calls)
    }

    @Test func theLastTextCounts() {
        let adapter = adapter()
        _ = type([.letter, .space, .letter], every: 0.1, in: adapter)
        #expect(type([.space, .enter], every: 0.004, in: adapter) == ["wait", "pause 16", "wait"])
    }

    /// Chromium gives the page both at once, so there is nothing to wait for.
    @Test func aKeyDoesNotWaitForTheTextItCommits() {
        let adapter = adapter()
        #expect(type([.letter, .capital], every: 0.004, in: adapter) == ["insert 你好", "hide"])
        #expect(type([.enter], every: 0.004, in: adapter) == ["wait", "pause 16", "wait"])
    }

    /// Terminals wait for the text themselves when Shift goes down.
    @Test func shiftDoesNotWait() {
        #expect(type([.comma, .shift], every: 0.1, in: adapter()).isEmpty)
        #expect(type([.comma, .shift], every: 0.004, in: adapter()) == ["insert ，"])
    }

    /// Browsers have few terminals, and many pages.
    @Test func onlyAppsWaitAfterPunctuation() {
        for (engine, calls) in [(ClientEngine.other, []), (.chromiumBrowser, ["wait", "pause 16", "wait"])] {
            #expect(type([.comma, .enter], every: 0.1, in: adapter(for: engine)).isEmpty)
            #expect(type([.comma, .enter], every: 0.004, in: adapter(for: engine)) == calls)
        }
    }

    @Test func theAppOptionWins() {
        // The last is an app that Scribe does not look into.
        for (engine, isOn, calls) in [(ClientEngine.chromiumApp, false, []), (.chromiumBrowser, true, ["wait"]), (.other, true, ["wait"])] {
            let adapter = adapter(for: engine)
            adapter.configuration.appOptions = AppOptions(byBundleID: [log.bundleIdentifier: ["defer_direct_commit": isOn]])
            #expect(type([.comma, .enter], every: 0.1, in: adapter) == calls)
        }
    }
}
