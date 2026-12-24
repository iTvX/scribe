import Foundation
import RimeKit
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
        engine.punctuation = [0x2c: "，"]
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
        case comma, letter, capital, space, enter, paste, command, shift

        var input: KeyInput {
            switch self {
            case .comma: down(",", code: 43)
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
            clock.time += interval
            if interval > 0.008, keyEndTimer.isPending {
                keyEndTimer.fire()
            }
            log.calls.removeAll()
            _ = adapter.handle(key.input, client: log)
        }
        return log.calls
    }

    /// If the page waited for its app just then, the question would hold up
    /// both.
    @Test func aPageThatKeepsUpIsNotAsked() {
        #expect(type([.comma, .enter], every: 0.1, in: adapter()).isEmpty)
        #expect(type([.letter, .space, .enter], every: 0.1, in: adapter()).isEmpty)
    }

    @Test(arguments: [Key.enter, .command])
    func aPageThatIsBehindGetsTheKeyAfterTheText(key: Key) {
        let adapter = adapter()
        log.isBusy = true
        #expect(type([.comma, key], every: 0.1, in: adapter) == ["wait"])
        // The next key has no text before it.
        #expect(type([.enter], every: 0.1, in: adapter).isEmpty)
    }

    /// It has not even got the comma.
    @Test func itIsStillBehindAfterAWord() {
        log.isBusy = true
        #expect(type([.comma, .letter, .space, .enter], every: 0.1, in: adapter()) == ["wait"])
    }

    @Test func aPageThatHasCaughtUpIsNotAsked() {
        let adapter = adapter()
        log.isBusy = true
        _ = type([.comma], every: 0.1, in: adapter)
        keyEndTimer.fire()
        log.selection.location += 1
        #expect(type([.enter], every: 0.1, in: adapter).isEmpty)
    }

    /// Some editors empty their field again after each text.
    @Test func aCaretThatIsBackDoesNotMeanThatThePageIsBehind() {
        let adapter = adapter()
        _ = type([.comma], every: 0.1, in: adapter)
        keyEndTimer.fire()
        log.selection.location = 0
        #expect(type([.enter], every: 0.1, in: adapter).isEmpty)
    }

    /// A page that was busy still has to read the text. Chromium gives up
    /// after 1.5 seconds.
    @Test(arguments: [(0.01, ["wait"]), (0.1, ["wait", "pause 16", "wait"]), (1.5, ["wait"])])
    func onlyAPageThatWasBusyGetsMoreTime(answer: TimeInterval, calls: [String]) {
        log.isBusy = true
        log.onWait = { clock.time += answer }
        #expect(type([.comma, .enter], every: 0.1, in: adapter()) == calls)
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

    /// Hardly anybody types as fast as keys that queued up.
    @Test(arguments: [[Key.comma, .enter], [.letter, .space, .enter]])
    func keysAtAnOrdinarySpeedDoNotWait(keys: [Key]) {
        #expect(type(keys, every: 0.03, in: adapter()) == ["wait", "pause 16", "wait"])
        #expect(type(keys, every: 0.04, in: adapter()).isEmpty)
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
        log.isBusy = true
        #expect(type([.comma, .shift], every: 0.1, in: adapter()).isEmpty)
        #expect(type([.comma, .shift], every: 0.004, in: adapter()) == ["insert ，"])
    }

    @Test func onlyChromiumWaits() {
        #expect(type([.comma, .enter], every: 0.004, in: adapter(for: .other)).isEmpty)
        #expect(type([.comma, .enter], every: 0.004, in: adapter(for: .chromiumBrowser)) == ["wait", "pause 16", "wait"])
    }
}
