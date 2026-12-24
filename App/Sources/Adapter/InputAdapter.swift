import AppKit
import RimeKit
import ScribeConfig
import ScribeCore
import ScribeUI

/// The text field Scribe types into.
@MainActor
protocol TextClient {
    /// The application's bundle identifier.
    var bundleIdentifier: String { get }
    /// Inserts committed text, replacing any marked text.
    func insertText(_ text: String)
    /// Replaces the marked text; empty text removes it.
    func setMarkedText(_ text: MarkedText)
    /// Whether the client still has the marked text, or may have it.
    var hasMarkedText: Bool { get }
    /// Whether text is selected, which the next text replaces.
    var hasSelection: Bool { get }
    /// The line and the left edge of a character of the marked text, or of
    /// the caret when nothing is marked.
    func caret(at index: Int) -> CaretFinder.Answer
    /// Returns when the page that shows the text has dealt with what it got
    /// so far, or after a while.
    func waitForPage()
}

/// The candidate window, which every client shares.
@MainActor
protocol CandidatePresenting: AnyObject {
    /// Gets the clicks and scrolls in the window; held weakly.
    var delegate: (any CandidatePanelDelegate)? { get set }
    func show(_ snapshot: CandidateSnapshot, near caretRect: NSRect)
    func hide()
    /// Shows a short message, such as a mode change, that hides by itself.
    func showStatus(_ message: String, near caretRect: NSRect)
}

/// The parts of a key event the adapter uses, copied out of the `NSEvent`
/// so they can be handed to the main actor.
struct KeyInput: Equatable, Sendable {
    enum Kind: Sendable {
        case keyDown
        case flagsChanged
        case other
    }

    var kind: Kind
    var keyCode: UInt16
    var characters: String?
    var charactersIgnoringModifiers: String?
    var flags: MacModifierFlags
    /// When the key went down or up, in seconds since the Mac started; 0 if
    /// the event does not say.
    var timestamp: TimeInterval

    init(
        kind: Kind,
        keyCode: UInt16,
        characters: String?,
        charactersIgnoringModifiers: String?,
        flags: MacModifierFlags,
        timestamp: TimeInterval = 0
    ) {
        self.kind = kind
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.flags = flags
        self.timestamp = timestamp
    }

    init(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            self.init(
                kind: .keyDown,
                keyCode: event.keyCode,
                characters: event.characters,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                flags: Self.flags(event.modifierFlags),
                timestamp: event.timestamp
            )
        case .flagsChanged:
            self.init(
                kind: .flagsChanged,
                keyCode: event.keyCode,
                characters: nil,
                charactersIgnoringModifiers: nil,
                flags: Self.flags(event.modifierFlags),
                timestamp: event.timestamp
            )
        default:
            self.init(kind: .other, keyCode: 0, characters: nil, charactersIgnoringModifiers: nil, flags: [])
        }
    }

    /// The modifiers the hardware holds now, from `CGEventSource`.
    static func flags(_ flags: CGEventFlags) -> MacModifierFlags {
        var result: MacModifierFlags = []
        if flags.contains(.maskShift) { result.insert(.shift) }
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        if flags.contains(.maskAlphaShift) { result.insert(.capsLock) }
        return result
    }

    static func flags(_ flags: NSEvent.ModifierFlags) -> MacModifierFlags {
        var result: MacModifierFlags = []
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.capsLock) { result.insert(.capsLock) }
        return result
    }
}

/// Connects one client to one input session: translates key events into
/// Rime keys and applies the session's actions to the client and the
/// candidate window.
@MainActor
final class InputAdapter {
    private static let capsLockKeyCode: UInt16 = 0x39
    private static let functionKeyCode: UInt16 = 0x3f

    /// How long a client may take to end a key event after it got the answer:
    /// up to 7 ms on a busy Mac. Short enough not to be seen.
    private static let keyEndDelay: TimeInterval = 0.008

    /// How long a page may take to deal with text it got; see `passOn`.
    private static let pageDelay: TimeInterval = 0.016

    /// Within what time a page answers that has nothing else to do.
    private static let idleAnswer: TimeInterval = 0.004

    private let session: InputSession
    private let candidates: CandidatePresenting
    private var modifiers: MacModifierFlags = []
    /// Rime was told about Caps Lock from what the hardware said at the
    /// activation, and no event has confirmed it yet.
    private var isCapsLockUnconfirmed = false
    /// The modifier key that went down last, as long as Rime may take its
    /// release for the end of a tap.
    private var tap: Tap?
    /// Whether the mouse was clicked between two event times. Rime cannot
    /// know, and would take Shift held for a quick click for a tap of Shift.
    var hasClick: (_ after: TimeInterval, _ before: TimeInterval) -> Bool = {
        ClickMonitor.shared.hasClick(after: $0, before: $1)
    }
    /// The client of the last event, for actions that come without one,
    /// such as a chord released after a delay.
    private var client: TextClient?
    /// How many UTF-16 units are marked in the client.
    private var markedLength = 0
    /// How often `apply` was called, and in which of the calls the text and
    /// the window changed last. InputMethodKit can bring a key or another app
    /// while a client answers, and what that changes is newer than what is
    /// left of the actions before it.
    private var applied = (calls: 0, text: 0, window: 0)
    let caret = CaretFinder()
    /// Finds out what draws an app's text.
    var engine: (_ bundleID: String) -> ClientEngine = { ClientEngines.shared.engine(of: $0) }
    /// A commit that waits for the client to end the key event, marked in the
    /// client until then; see `mustWait`.
    private var waitingCommit: WaitingCommit?
    /// When text last went to the client, and when text last did with nothing
    /// marked before it. Nil once the client has got a key itself.
    private var lastCommit: (time: TimeInterval, direct: TimeInterval?)?
    /// Until when the page is not asked, since it gave no answer; see `passOn`.
    private var pageRestsUntil: TimeInterval = 0
    /// The time, and how to let some of it go by.
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    /// The candidates of a word whose place is checked then; see
    /// `CaretFinder.check`.
    private var uncheckedWindow: UncheckedWindow?
    private let keyEndTimer: OneShotTimer
    /// The service owns focus across controllers; a late old controller may
    /// still commit to its client, but must not touch the shared window.
    var canPresent: () -> Bool = { true }
    var onActivate: (() -> Void)?
    var onDeactivate: (() -> Void)?
    var beforeInput: (() -> Void)?
    var onStateChange: (() -> Void)?
    /// From squirrel.yaml and the current schema's style.
    var configuration = SessionConfiguration() {
        didSet {
            session.chordDuration = configuration.chordDuration
            session.presentation = configuration.presentation
            session.schemaKeys = configuration.schemaKeys
        }
    }
    /// Called when the session starts using a schema, whose style may change
    /// the configuration.
    var onSchemaChange: ((String) -> Void)? {
        get { session.onSchemaChange }
        set { session.onSchemaChange = newValue }
    }

    init(session: InputSession, candidates: CandidatePresenting, keyEndTimer: OneShotTimer = StrictTimer()) {
        self.session = session
        self.candidates = candidates
        self.keyEndTimer = keyEndTimer
        session.onAsyncActions = { [weak self] actions in
            guard let self, let client = self.client else { return }
            self.apply(actions, to: client)
        }
    }

    var sessionID: RimeSessionID? {
        session.currentSessionID
    }

    var currentSchemaID: String? { session.currentSchemaID }

    /// The input method became active for the client. It gets no modifier
    /// event for keys already locked or held, so the modifiers come from the
    /// hardware: what this adapter last saw may be long gone, as when the
    /// keys were let go in another window. Rime is told about that too, since
    /// its session goes on from where the window was left. The session starts
    /// now, if it has not yet, so the first key does not wait for it.
    ///
    /// Returns the keyboard layout the client should type with while Scribe
    /// is active, from `keyboard_layout`, or nil to keep the last one.
    @discardableResult
    func activate(capsLockOn: Bool, heldModifiers: MacModifierFlags = [], client: TextClient? = nil) -> String? {
        let isReturning = session.isStarted
        session.start()
        onActivate?()
        caret.reset()
        markedLength = 0
        if let client {
            self.client = client
            session.setClientApp(configuration.clientApp(client.bundleIdentifier))
            // The first look into an app takes a moment, so not with a key.
            _ = engine(client.bundleIdentifier)
        }
        let held = heldModifiers.subtracting(.capsLock)
        // The focus may leave and come back while a key is down. Its release
        // still comes here, and may be the end of a tap.
        let isStillHeld = !held.isEmpty && held == modifiers.subtracting(.capsLock)
        if !isStillHeld {
            tap = nil
        }
        if isReturning {
            if !isStillHeld {
                session.forgetHeldModifiers()
            }
            isCapsLockUnconfirmed = capsLockOn != modifiers.contains(.capsLock)
            updateCapsLock(capsLockOn)
        }
        modifiers = capsLockOn ? held.union(.capsLock) : held
        onStateChange?()
        guard case .named(let layout) = configuration.keyboardLayout else { return nil }
        return layout
    }

    /// Tells Rime that Caps Lock was switched in another window, as if the
    /// key had been pressed here. Rime then undoes a mode Caps Lock set and,
    /// with good_old_caps_lock, leaves one chosen with Shift alone. Without
    /// the modifiers held now, as in Command+Shift+Tab: two of them would
    /// make Rime ignore the key.
    private func updateCapsLock(_ isOn: Bool) {
        let old = modifiers.intersection(.capsLock)
        for key in MacKeyTranslator.flagsChanged(keyCode: Self.capsLockKeyCode, from: old, to: isOn ? .capsLock : []) {
            let actions = session.handle(key).actions
            if let client {
                apply(actions, to: client)
            }
        }
    }

    /// The first key carries the state it was typed with, and that one counts.
    /// Caps Lock can also be the key that switches input sources, and the
    /// hardware may still report it as on right then.
    private func confirmCapsLock(_ flags: MacModifierFlags) {
        guard isCapsLockUnconfirmed else { return }
        isCapsLockUnconfirmed = false
        guard flags.contains(.capsLock) != modifiers.contains(.capsLock) else { return }
        updateCapsLock(flags.contains(.capsLock))
        modifiers.formSymmetricDifference(.capsLock)
    }

    /// Returns whether the key was consumed. Command shortcuts and modifier
    /// events always reach the client, so its idea of the held modifiers
    /// stays right. That includes an event that changes no modifier, which
    /// Rime does not hear of: iPhone Mirroring gets each Command event twice,
    /// and types a letter instead of a shortcut unless both reach it.
    func handle(_ input: KeyInput, client: TextClient) -> Bool {
        insertWaitingCommit()
        self.client = client
        beforeInput?()
        defer {
            onStateChange?()
            // Last, since the delay counts from the answer to the client.
            startKeyEndTimer()
        }
        session.setClientApp(configuration.clientApp(client.bundleIdentifier))
        switch input.kind {
        case .keyDown:
            confirmCapsLock(input.flags)
            guard let key = MacKeyTranslator.keyDown(
                keyCode: input.keyCode,
                characters: input.characters,
                charactersIgnoringModifiers: input.charactersIgnoringModifiers,
                flags: input.flags
            ) else {
                // A Command shortcut, say.
                tap?.isCombination = true
                passOn(to: client)
                return false
            }
            // Rime sees for itself that it was no tap.
            tap = nil
            let result = session.handle(key)
            if !result.handled {
                // First, since what this key commits reaches the page with it.
                passOn(to: client)
            }
            let waits = result.handled && mustWait(result.actions, typedWith: input, in: client)
            apply(result.actions, to: client, commitWaits: waits)
            return result.handled
        case .flagsChanged:
            isCapsLockUnconfirmed = false
            if input.keyCode == Self.functionKeyCode {
                // On a laptop, Fn makes an arrow key Home, End or a page key,
                // which some editors keep for themselves.
                tap?.isCombination = true
            }
            guard input.flags != modifiers else { return false }
            if !input.flags.isDisjoint(with: [.command, .control, .option]) {
                passOn(to: client)
            }
            for key in MacKeyTranslator.flagsChanged(keyCode: input.keyCode, from: modifiers, to: input.flags) {
                var key = key
                if !key.modifiers.contains(.release) {
                    tap = Tap(start: input.timestamp)
                } else {
                    if isCombination(endingAt: input.timestamp) {
                        key = key.asPartOfCombination
                    }
                    tap = nil
                }
                apply(session.handle(key).actions, to: client)
            }
            modifiers = input.flags
            return false
        case .other:
            return false
        }
    }

    /// The client gets this key itself.
    ///
    /// xterm.js reads composed text a moment after it got it, and forgets it
    /// when a key comes first. They come together when keys queued up behind
    /// a busy app, and when the page was busy. Nothing but the page's answer
    /// tells that it was: Chromium itself moves the caret as if the page had
    /// got the text. So it is asked when keys queued up, and after text with
    /// nothing marked before it, such as punctuation. Not after every word:
    /// the page has mostly got what was marked first, which is enough if that
    /// is the input itself.
    private func passOn(to client: TextClient) {
        caret.clientGetsKey()
        guard let commit = lastCommit else { return }
        lastCommit = nil
        let defers = defersCommits(in: client)
        guard defers || engine(client.bundleIdentifier) != .other else { return }
        let start = uptime()
        // Hardly anybody types that fast.
        let isQueued = start - commit.time < 2 * Self.pageDelay
        // A page is hardly ever busy for longer.
        let isAtRisk = defers && commit.direct.map { start - $0 < 1 } ?? false
        guard isQueued || isAtRisk else { return }
        guard start >= pageRestsUntil else {
            if isQueued {
                pause(2 * Self.pageDelay)
            }
            return
        }
        client.waitForPage()
        // A busy page can answer between two pieces of work, before it reads
        // the text.
        if isQueued || uptime() - start > Self.idleAnswer, uptime() - start < 1 {
            pause(Self.pageDelay)
            client.waitForPage()
        }
        // It may be waiting for its app, which waits for the answer. That
        // must not happen again and again.
        if uptime() - start >= 1 {
            pageRestsUntil = uptime() + 60
        }
    }

    /// A modifier key that is down.
    private struct Tap {
        /// When it went down, by the event's own time.
        var start: TimeInterval
        /// The client got a key with it that Rime did not see.
        var isCombination = false
    }

    /// Whether the modifier key let go at `end` was held for a click, or for
    /// a key that Rime did not see. The events' own times tell, not what has
    /// happened by now: a slow app hands the release over late, when the next
    /// click may have come already. Without good times, as from some remote
    /// desktop tools, it counts as a tap, so that a real one is never lost.
    private func isCombination(endingAt end: TimeInterval) -> Bool {
        guard let tap else { return false }
        if tap.isCombination { return true }
        // Holding it for a second is no tap for Rime either.
        return tap.start > 0 && end - tap.start < 1 && hasClick(tap.start, end)
    }

    /// Whether a commit has to wait until the client is done with the key.
    ///
    /// When nothing is marked and a key inserts a single UTF-16 unit, Chromium
    /// takes that for what the key types, and gives the page the event of the
    /// key itself. The terminal in VS Code reads the "," from it and drops the
    /// "，". As long as text is marked when the event ends, the page gets the
    /// text as composed instead. Inserting it on the next turn of the run loop
    /// would be too early: InputMethodKit can hand it to the client together
    /// with the answer, still inside the event.
    private func mustWait(_ actions: [SessionAction], typedWith input: KeyInput, in client: TextClient) -> Bool {
        guard markedLength == 0 else { return false }
        var isSingleUnit = false
        for action in actions {
            switch action {
            case .setMarkedText: return false
            case .commit(let text): isSingleUnit = text.utf16.count == 1 && text != input.characters
            default: break
            }
        }
        return isSingleUnit && defersCommits(in: client)
    }

    /// Not in browsers: some pages act on each key or on each change of a
    /// field, and there the two steps do more harm than good.
    private func defersCommits(in client: TextClient) -> Bool {
        let bundleID = client.bundleIdentifier
        return configuration.appOptions.options(for: bundleID)["defer_direct_commit"] ?? (engine(bundleID) == .chromiumApp)
    }

    /// A class, so that one commit can be told from the next.
    private final class WaitingCommit {
        let text: String
        let client: TextClient

        init(text: String, client: TextClient) {
            self.text = text
            self.client = client
        }
    }

    /// Inserts the commit that waits, before anything else reaches the client.
    private func insertWaitingCommit() {
        guard let commit = waitingCommit else { return }
        // Before the client gets it: InputMethodKit can bring the next key
        // while it waits for the client.
        waitingCommit = nil
        keyEndTimer.cancel()
        noteCommit()
        commit.client.insertText(commit.text)
    }

    private func startKeyEndTimer() {
        guard waitingCommit != nil || uncheckedWindow != nil else { return }
        keyEndTimer.start(after: Self.keyEndDelay) { [weak self] in
            guard let self else { return }
            // Never both: a commit waits only when nothing is being composed.
            // What a key leaves here while the client is asked has a time of
            // its own.
            if waitingCommit != nil {
                finishWaitingCommit()
            } else {
                checkWindow()
            }
        }
    }

    private func finishWaitingCommit() {
        guard let commit = waitingCommit else { return }
        // When the focus moves or the page goes, the text stays where it was.
        let isStillMarked = commit.client.hasMarkedText
        // A key that came in meanwhile has inserted it, and may have left
        // another.
        guard commit === waitingCommit else { return }
        if isStillMarked {
            insertWaitingCommit()
        } else {
            waitingCommit = nil
        }
    }

    private struct UncheckedWindow {
        var snapshot: CandidateSnapshot
        var client: TextClient
        /// Nil until Chromium knows a place for it.
        var shownAt: NSRect?
    }

    private func checkWindow() {
        guard let client = uncheckedWindow?.client, let rect = caret.check(in: client, markedLength: markedLength) else { return }
        // A key that came in meanwhile has left newer candidates, or none.
        guard let window = uncheckedWindow else { return }
        uncheckedWindow?.shownAt = rect
        if !caret.needsCheck {
            uncheckedWindow = nil
        }
        if canPresent(), rect != window.shownAt {
            show(window.snapshot, near: rect)
        }
    }

    /// Commits what was typed, unconverted, as when the client loses focus.
    func commitComposition(client: TextClient) {
        insertWaitingCommit()
        apply(session.commitComposition(), to: client)
    }

    /// Announces an option or schema change of this adapter's session, or
    /// takes a property a plugin set in it.
    func handle(_ notification: RimeNotification) {
        guard canPresent(), session.owns(notification.sessionID), let client else { return }
        let actions = notification.type == "property"
            ? session.handleProperty(notification.value)
            : session.status(for: notification, notifications: configuration.notifications, messageType: configuration.statusMessageType)
        apply(actions, to: client)
    }

    /// Turns ASCII mode on or off, as `Scribe --ascii` and `--nascii` ask.
    func setASCIIMode(_ on: Bool) {
        defer { onStateChange?() }
        let actions = session.setOption("ascii_mode", on)
        if let client {
            apply(actions, to: client)
        }
    }

    var isASCIIMode: Bool? {
        session.option("ascii_mode")
    }

    /// What the menu bar shows for this session's input mode.
    var modeIndicator: String? {
        session.modeIndicator
    }

    /// Whether a librime notification concerns this adapter's session.
    func owns(_ notification: RimeNotification) -> Bool {
        session.owns(notification.sessionID)
    }

    /// Commits what is being composed, unconverted, to the client of the last
    /// event, keeping it as this adapter's client: librime is about to drop
    /// every session, which would otherwise leave the input marked in the
    /// client and in the window, where no key could clear it.
    func commitBeforeSessionsAreDropped() {
        // Without a session there is nothing to commit, and asking would
        // start one.
        guard let client, session.isStarted else { return }
        commitComposition(client: client)
    }

    /// Commits what was typed and hides the window, for when Scribe stops
    /// being the input source without being deactivated.
    func finishComposition() {
        if let client {
            deactivate(client: client)
        }
    }

    /// The input method is no longer active for this client.
    func deactivate(client: TextClient) {
        commitComposition(client: client)
        uncheckedWindow = nil
        if canPresent() {
            candidates.hide()
            candidates.delegate = nil
        }
        self.client = nil
        onDeactivate?()
    }

    func refreshPresentation() {
        guard canPresent(), let client else { return }
        apply(session.refreshPresentation(), to: client)
    }

    func close() {
        insertWaitingCommit()
        uncheckedWindow = nil
        session.close()
        // Another controller may already own the shared window by the time
        // this controller's asynchronous teardown runs.
        if candidates.delegate === self {
            candidates.hide()
            candidates.delegate = nil
        }
        client = nil
        onDeactivate?()
    }

    func apply(_ actions: [SessionAction], to client: TextClient, commitWaits: Bool = false) {
        applied.calls += 1
        let call = applied.calls
        var hasCommitted = false
        // The client comes last in each case: what it brings meanwhile has to
        // find everything as it will be.
        for action in actions {
            switch action {
            case .commit(let text) where commitWaits:
                applied.text = call
                waitingCommit = WaitingCommit(text: text, client: client)
                client.setMarkedText(MarkedText(text: text, caret: text.utf16.count, selectionStart: nil))
            case .commit(let text):
                insertWaitingCommit()
                applied.text = call
                noteCommit()
                markedLength = 0
                hasCommitted = true
                client.insertText(text)
            case .setMarkedText(let marked):
                insertWaitingCommit()
                if applied.text <= call, markedLength == 0, !marked.text.isEmpty {
                    caret.wordBegins(in: client, engine: engine(client.bundleIdentifier), followsCommit: hasCommitted)
                }
                guard applied.text <= call else { continue }
                applied.text = call
                markedLength = marked.text.utf16.count
                client.setMarkedText(marked)
            case .showCandidates(let snapshot):
                // Without candidates, and with the input shown inline, there
                // is nothing to show.
                let isEmpty = snapshot.entries.isEmpty && snapshot.preedit?.text.isEmpty ?? true
                present(isEmpty ? nil : snapshot, of: call, to: client)
            case .hideCandidates:
                present(nil, of: call, to: client)
            case .showStatus(let message):
                guard canPresent(), let rect = caretRect(in: client), canPresent() else { continue }
                candidates.delegate = self
                candidates.showStatus(message, near: rect)
            }
        }
    }

    private func noteCommit() {
        let now = uptime()
        lastCommit = (now, markedLength == 0 ? now : lastCommit?.direct)
    }

    /// Shows the candidates of this call of `apply`, or hides the window.
    private func present(_ snapshot: CandidateSnapshot?, of call: Int, to client: TextClient) {
        guard applied.window <= call else { return }
        applied.window = call
        uncheckedWindow = nil
        guard canPresent() else { return }
        guard let snapshot else {
            candidates.hide()
            return
        }
        let rect = caretRect(in: client)
        guard applied.window == call, canPresent() else { return }
        if let rect {
            show(snapshot, near: rect)
        }
        if caret.needsCheck {
            uncheckedWindow = UncheckedWindow(snapshot: snapshot, client: client, shownAt: rect)
            startKeyEndTimer()
        }
    }

    private func show(_ snapshot: CandidateSnapshot, near rect: NSRect) {
        // The window shows this client's candidates, so clicks in it are for
        // this client.
        candidates.delegate = self
        candidates.show(snapshot, near: rect)
    }

    private func caretRect(in client: TextClient) -> NSRect? {
        caret.rect(in: client, engine: engine(client.bundleIdentifier), markedLength: markedLength)
    }
}

/// Requests from the candidate window, while it shows this adapter's
/// candidates.
extension InputAdapter: CandidatePanelDelegate {
    func candidatePanel(_ panel: CandidatePanel, didSelectCandidateAt index: Int) {
        if canPresent(), let client {
            apply(session.selectCandidate(at: index), to: client)
        }
    }

    func candidatePanel(_ panel: CandidatePanel, didRequestPage direction: PageDirection) {
        if canPresent(), let client {
            apply(session.changePage(direction), to: client)
        }
    }

    func candidatePanel(_ panel: CandidatePanel, didRequestCaretMove direction: CaretMove) {
        if canPresent(), let client {
            apply(session.moveCaret(direction), to: client)
        }
    }
}
