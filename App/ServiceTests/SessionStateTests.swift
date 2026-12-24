import AppKit
import RimeKit
import ScribeConfig
import ScribeCore
import ScribeUI
import Testing

// These tests use the real service, adapters, session and librime. Only the
// window and text clients are recordings; dictionaries live in a temp dir.
// One serialized suite also contains RecoveryTests, since librime is global.
extension RecoveryTests {
    @Test(arguments: ["example.OtherApp", "example.Editor"])
    func returningToAClientRestoresItsSchemaStyle(secondApp: String) throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline", bundleID: "example.Editor")
        let b = try fixture.makeClient(schema: "scribe_test", bundleID: secondApp)

        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(a.adapter.configuration.presentation.inlinePreedit)
        a.adapter.deactivate(client: a.text)
        fixture.activate(b)
        fixture.type("n", into: b)
        #expect(!b.adapter.configuration.presentation.inlinePreedit)
        #expect(a.adapter.configuration.presentation.inlinePreedit)
        b.adapter.deactivate(client: b.text)

        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "n")
        #expect(fixture.panel.appearance.light.layout == .stacked)
        #expect(!fixture.engine.option("_linear", in: a.id))
        #expect(a.text.commits == ["n"])
        #expect(b.text.commits == ["n"])
    }

    /// What Scribe Settings asks for after saving scribe.custom.yaml: the
    /// new settings apply, and librime and the sessions keep running.
    @Test func aFrontendReloadAppliesScribeYAMLAndKeepsTheSessions() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(fixture.status.isEnabled)
        #expect(a.adapter.configuration.chordDuration != 0.25)
        try "patch:\n  status_icon: false\n  chord_duration: 0.25\n"
            .write(to: fixture.directory.appending(path: "user/scribe.custom.yaml"), atomically: true, encoding: .utf8)

        fixture.service.reloadFrontend()

        #expect(!fixture.status.isEnabled)
        #expect(a.adapter.configuration.chordDuration == 0.25)
        #expect(fixture.engine.sessionExists(a.id))
        #expect(fixture.engine.input(in: a.id) == "n")
        fixture.type("i", into: a)
        #expect(fixture.engine.input(in: a.id) == "ni")
        #expect(a.text.commits.isEmpty)
    }

    /// A deploy or a sync drops every session; what the active client was
    /// composing is committed first, as losing focus would, instead of
    /// staying marked in the client and the window with nothing behind it.
    @Test(arguments: ["reload", "sync"])
    func droppingSessionsCommitsTheActiveCompositionAndClearsTheWindow(task: String) throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "　")
        #expect(fixture.panel.visible)

        fixture.dropSessions(by: task)

        #expect(a.text.commits == ["n"])
        #expect(a.text.marked.text.isEmpty)
        #expect(!fixture.panel.visible)
        // Typing goes on in a new session.
        fixture.type("n", into: a)
        #expect(fixture.panel.visible)
    }

    /// librime gives new sessions the IDs of dropped ones. After a reload or
    /// a sync, a client that has not typed since must neither use nor close
    /// another client's session.
    @Test(arguments: ["reload", "sync"])
    func afterDroppingSessionsClientsNeverShareOrCloseEachOthers(task: String) throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let clients = try (0..<4).map { index in
            try fixture.makeClient(schema: "scribe_test", bundleID: "example.App\(index)")
        }
        let generation = fixture.engine.sessionGeneration
        fixture.dropSessions(by: task)
        // What keeps them apart. The rest of this test also passes without it
        // when librime happens not to give an old ID out again.
        #expect(fixture.engine.sessionGeneration > generation)

        // Only the last client types after the sync.
        let last = try #require(clients.last)
        fixture.activate(last)
        fixture.type("n", into: last)
        let lastSession = try #require(last.adapter.sessionID)
        for client in clients.dropLast() {
            client.adapter.close()
        }
        #expect(fixture.engine.sessionExists(lastSession))
        #expect(fixture.engine.input(in: lastSession) == "n")
    }

    /// When another process switches the input source away, macOS 26 does not
    /// deactivate Scribe, so the change itself has to commit what was typed.
    @Test func switchingTheInputSourceAwayCommitsTheComposition() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        // From one of Scribe's modes to the other.
        fixture.service.inputSourceChanged(isScribeCurrent: true)
        #expect(a.text.commits.isEmpty)
        #expect(fixture.panel.visible)

        fixture.service.inputSourceChanged(isScribeCurrent: false)

        #expect(a.text.commits == ["n"])
        #expect(a.text.marked.text.isEmpty)
        #expect(!fixture.panel.visible)
        #expect(fixture.panel.delegate == nil)
        #expect(!fixture.status.isScribeCurrent)
        // The deactivation may still come.
        a.adapter.deactivate(client: a.text)
        #expect(a.text.commits == ["n"])
    }

    /// Rime's express_editor has no binding for it.
    @Test func aCapitalLetterCommitsAndGoesToTheClient() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("ni", into: a)
        #expect(!fixture.press(0, "A", .shift, in: a))
        #expect(a.text.commits == ["你"])
        #expect(a.text.marked.text.isEmpty)
    }

    /// Another app can cancel a logout after Scribe closed librime for it;
    /// typing must still work afterwards.
    @Test func aCancelledLogoutStartsLibrimeAgainOnTheNextKey() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)

        fixture.service.finalizeForPowerOff()
        #expect(!fixture.engine.isRunning)

        fixture.type("n", into: a)
        #expect(fixture.engine.isRunning)
        #expect(a.text.marked.text == "　")
        #expect(fixture.panel.visible)
    }

    @Test func lateDeactivationDoesNotHideTheNewClientsCandidates() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline")
        let b = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        fixture.activate(b)
        fixture.type("n", into: b)
        let snapshot = fixture.panel.snapshot
        a.adapter.deactivate(client: a.text)
        #expect(fixture.panel.visible)
        #expect(fixture.panel.delegate === b.adapter)
        #expect(fixture.panel.snapshot == snapshot)
        #expect(a.text.commits == ["n"])
        #expect(b.text.commits.isEmpty)
    }

    @Test func inactiveOptionNotificationDoesNotReplaceTheActiveMode() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline")
        let b = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        a.adapter.deactivate(client: a.text)
        fixture.activate(b)
        fixture.type("n", into: b)
        fixture.engine.setOption("ascii_mode", true, in: a.id)
        fixture.service.announce(RimeNotification(sessionID: a.id, type: "option", value: "ascii_mode"))
        #expect(fixture.status.title == "中")
        #expect(fixture.panel.delegate === b.adapter)
        #expect(fixture.panel.visible)
    }

    @Test func activationUsesTheCurrentSystemAppearance() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_dark")
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "n")
        a.adapter.deactivate(client: a.text)
        fixture.dark = true
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(!a.adapter.configuration.presentation.inlinePreedit)
        #expect(a.text.marked.text == "　")
        #expect(fixture.panel.snapshot?.preedit?.text.hasPrefix("n") == true)
    }

    @Test func appearanceChangesRedrawAnExistingCompositionWithoutAnotherKey() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_dark")
        fixture.activate(a)
        fixture.type("ni", into: a)
        let entries = fixture.panel.snapshot?.entries
        fixture.dark = true
        fixture.service.systemAppearanceChanged()
        #expect(a.text.marked.text == "　")
        #expect(fixture.panel.snapshot?.preedit?.text.hasPrefix("ni") == true)
        #expect(fixture.panel.snapshot?.entries == entries)
        #expect(a.text.commits.isEmpty)
        fixture.dark = false
        fixture.service.systemAppearanceChanged()
        #expect(a.text.marked.text == "ni")
        #expect(fixture.panel.snapshot?.preedit == nil)
        #expect(fixture.engine.input(in: a.id) == "ni")
    }

    @Test func appKitAppearanceObservationRefreshesTheActiveSession() async throws {
        let app = NSApplication.shared
        let previous = app.appearance
        defer { app.appearance = previous }
        app.appearance = NSAppearance(named: .aqua)
        let fixture = try SessionFixture()
        defer { fixture.close() }
        fixture.usesSystemAppearance = true
        let a = try fixture.makeClient(schema: "scribe_dark")
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(a.text.marked.text == "n")
        app.appearance = NSAppearance(named: .darkAqua)
        for _ in 0..<20 where a.text.marked.text != "　" { await Task.yield() }
        #expect(a.text.marked.text == "　")
        #expect(a.text.commits.isEmpty)
    }

    @Test func firstKeyCatchesAnAppearanceChangeBeforeItsQueuedCallback() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_dark")
        fixture.activate(a)
        fixture.dark = true
        fixture.type("n", into: a)
        #expect(!a.adapter.configuration.presentation.inlinePreedit)
        #expect(a.text.marked.text == "　")
    }

    @Test func staleNotificationsCannotRevertTheCurrentSchemaOrMode() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline")
        fixture.activate(a)
        fixture.type("n", into: a)
        #expect(fixture.engine.selectSchema("scribe_test", in: a.id))
        fixture.service.announce(RimeNotification(sessionID: a.id, type: "schema", value: "scribe_test/Scribe Test"))
        #expect(!a.adapter.configuration.presentation.inlinePreedit)
        fixture.type("n", into: a)
        #expect(fixture.engine.option("_linear", in: a.id))
        let messages = fixture.panel.messages
        fixture.service.announce(RimeNotification(sessionID: a.id, type: "schema", value: "scribe_inline/Old Schema"))
        fixture.service.announce(RimeNotification(sessionID: a.id, type: "option", value: "ascii_mode"))
        #expect(!a.adapter.configuration.presentation.inlinePreedit)
        #expect(fixture.status.title == "中")
        #expect(fixture.panel.messages == messages)
        #expect(fixture.panel.appearance.light.layout == .linear)
    }

    @Test func inactivePropertyAndSchemaNotificationsCannotTakeTheWindow() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline")
        let b = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        // B becomes active before A receives its deactivation callback.
        fixture.activate(b)
        fixture.type("ni", into: b)
        let snapshot = fixture.panel.snapshot
        for (type, value) in [("property", "_refresh_ui=1"), ("schema", "scribe_inline/Old Schema")] {
            fixture.service.announce(RimeNotification(sessionID: a.id, type: type, value: value))
        }
        #expect(fixture.panel.delegate === b.adapter)
        #expect(fixture.panel.snapshot == snapshot)
        #expect(fixture.panel.messages.isEmpty)
        #expect(fixture.panel.appearance.light.layout == .linear)
        #expect(b.text.marked.text == "　")
    }

    @Test func aDeactivatedSessionCannotReopenTheWindow() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline")
        fixture.activate(a)
        fixture.type("n", into: a)
        a.adapter.deactivate(client: a.text)
        fixture.engine.setOption("ascii_mode", true, in: a.id)
        fixture.service.announce(RimeNotification(sessionID: a.id, type: "option", value: "ascii_mode"))
        #expect(!fixture.panel.visible)
        #expect(fixture.panel.delegate == nil)
        #expect(fixture.panel.messages.isEmpty)
        #expect(fixture.status.title == "中")
    }

    @Test func appOptionsAndModeIndicatorAreReadyBeforeTheFirstKey() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let ascii = try fixture.makeClient(schema: "scribe_inline", bundleID: "example.ASCII")
        let chinese = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(ascii)
        #expect(ascii.adapter.isASCIIMode == true)
        #expect(fixture.status.title == "A")
        fixture.activate(chinese)
        #expect(chinese.adapter.isASCIIMode == false)
        #expect(fixture.status.title == "中")
        fixture.activate(ascii)
        #expect(fixture.status.title == "A")
        // The user's own mode toggle survives returning to this app.
        ascii.adapter.setASCIIMode(false)
        #expect(fixture.status.title == "中")
        fixture.activate(chinese)
        fixture.activate(ascii)
        #expect(ascii.adapter.isASCIIMode == false)
        #expect(fixture.status.title == "中")
    }

    @Test func schemaSynchronizationDoesNotConsumeOrDuplicateAPendingCommit() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline")
        fixture.activate(a)
        #expect(fixture.engine.selectSchema("scribe_test", in: a.id))
        #expect(fixture.engine.processKey(0x6e, modifiers: 0, in: a.id))
        let candidate = try #require(fixture.engine.context(in: a.id).menu?.candidates.first?.text)
        #expect(fixture.engine.processKey(0x20, modifiers: 0, in: a.id))
        fixture.type("n", into: a)
        #expect(a.text.commits == [candidate])
        #expect(a.text.marked.text == "　")
        fixture.type("i", into: a)
        #expect(a.text.commits == [candidate])
        #expect(fixture.engine.input(in: a.id) == "ni")
    }

    @Test func configurationReloadKeepsEachClientsOwnSchema() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_inline")
        let b = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.type("n", into: a)
        a.adapter.deactivate(client: a.text)
        fixture.activate(b)
        fixture.type("n", into: b)
        fixture.service.loadAppearance()
        #expect(a.adapter.configuration.presentation.inlinePreedit)
        #expect(!b.adapter.configuration.presentation.inlinePreedit)
        #expect(fixture.panel.appearance.light.layout == .linear)
        #expect(fixture.engine.input(in: b.id) == "n")
    }

    // Modifier keys, with librime's own ascii_composer deciding the mode.

    /// The keys that switch windows and open Spotlight or a launcher go down
    /// here and up in the other window. librime still takes them for held,
    /// and would let the first tap of Shift back here pass.
    @Test(arguments: [
        (0x37, .command), (0x36, .command), (0x3a, .option), (0x3b, .control), (0x38, .shift),
    ] as [(UInt16, MacModifierFlags)], ["scribe_test", "scribe_chord"])
    func theFirstShiftTapBackInAWindowSwitchesModes(key: (code: UInt16, flag: MacModifierFlags), schema: String) throws {
        let fixture = try SessionFixture(variants: ["scribe_chord": chordSchema])
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: schema)
        fixture.activate(a)
        fixture.changeModifiers(key.code, key.flag, in: a)
        a.adapter.deactivate(client: a.text)
        if key.flag == .shift {
            // Past the half second in which librime takes a release for a tap.
            Thread.sleep(forTimeInterval: 0.55)
        }

        fixture.activate(a)
        #expect(a.adapter.isASCIIMode == false)
        fixture.tapShift(in: a)
        #expect(a.adapter.isASCIIMode == true)
        #expect(fixture.status.title == "A")
        fixture.tapShift(in: a)
        #expect(a.adapter.isASCIIMode == false)
        #expect(a.text.commits.isEmpty)
    }

    /// Command+Tab back, with Command still down on arrival and let go here.
    /// The window switcher may keep the release to itself.
    @Test(arguments: [true, false])
    func aModifierHeldOnArrivalDoesNotSpoilTheFirstShiftTap(releaseArrives: Bool) throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.changeModifiers(0x37, .command, in: a)
        a.adapter.deactivate(client: a.text)
        fixture.activate(a, held: .command)
        if releaseArrives {
            fixture.changeModifiers(0x37, [], in: a)
        }
        fixture.tapShift(in: a)
        #expect(a.adapter.isASCIIMode == true)
    }

    /// The focus may leave a window and come back while Shift is down, as
    /// when an app moves it from one of its views to another. The tap goes on,
    /// and so does a click made during it.
    @Test(arguments: [false, true], [false, true])
    func aTapOutlastsActivatingAgain(deactivates: Bool, clicked: Bool) throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        let clicks = ClickMonitor()
        a.adapter.hasClick = clicks.hasClick
        fixture.activate(a)
        fixture.changeModifiers(0x38, .shift, at: 100, in: a)
        if clicked { clicks.record(100.05) }
        if deactivates { a.adapter.deactivate(client: a.text) }
        fixture.activate(a, held: .shift)
        fixture.changeModifiers(0x38, [], at: 100.1, in: a)
        #expect(a.adapter.isASCIIMode == !clicked)
    }

    /// InputMethodKit may activate a client again while it is composing.
    @Test(arguments: ["scribe_test", "scribe_chord"])
    func activatingAgainChangesNeitherTheInputNorTheMode(schema: String) throws {
        let fixture = try SessionFixture(variants: ["scribe_chord": chordSchema])
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: schema)
        fixture.activate(a)
        // Straight to librime, so that the client has yet to hear of it.
        let keys: [Int32] = schema == "scribe_chord" ? [0x73, 0x64] : [0x6e, 0x69]
        for modifiers in [0, KeyModifiers.release.rawValue] {
            for key in keys {
                _ = fixture.engine.processKey(key, modifiers: modifiers, in: a.id)
            }
        }
        #expect(fixture.engine.input(in: a.id) == "ni")
        fixture.activate(a)
        #expect(fixture.engine.input(in: a.id) == "ni")
        #expect(a.adapter.isASCIIMode == false)
        #expect(a.text.commits.isEmpty)
        #expect(a.text.marked == .empty)
        // The same with a commit the client has not been given yet.
        #expect(fixture.engine.processKey(0x20, modifiers: 0, in: a.id))
        fixture.activate(a)
        #expect(a.text.commits.isEmpty)
        #expect(fixture.engine.consumeCommit(in: a.id) == "你")
        // And in ASCII mode.
        a.adapter.setASCIIMode(true)
        fixture.activate(a)
        #expect(a.adapter.isASCIIMode == true)
        #expect(a.text.commits.isEmpty)
    }

    /// Only the release of the chord's own keys may end it.
    @Test func activatingAgainDoesNotBreakAChordOff() async throws {
        let fixture = try SessionFixture(variants: ["scribe_chord": chordSchema])
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_chord")
        fixture.activate(a)
        fixture.type("sd", into: a)
        #expect(fixture.engine.input(in: a.id) == "")
        fixture.activate(a)
        for _ in 0..<100 where fixture.engine.input(in: a.id) != "ni" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(fixture.engine.input(in: a.id) == "ni")
    }

    /// Caps Lock switches the window it is pressed in to ASCII. Turned off
    /// in another window, it must not leave this one there.
    @Test func capsLockTurnedOffElsewhereUndoesItsMode() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.changeModifiers(0x39, .capsLock, in: a)
        #expect(a.adapter.isASCIIMode == true)
        #expect(fixture.status.title == "A")
        a.adapter.deactivate(client: a.text)

        // Command+Shift+Tab back: two modifiers held must not hide the change.
        fixture.activate(a, capsLockOn: false, held: [.command, .shift])
        #expect(a.adapter.isASCIIMode == false)
        #expect(fixture.status.title == "中")
        fixture.type("n", into: a)
        #expect(fixture.engine.input(in: a.id) == "n")
    }

    @Test func capsLockTurnedOnElsewhereAppliesHere() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        a.adapter.deactivate(client: a.text)
        fixture.activate(a, capsLockOn: true)
        #expect(a.adapter.isASCIIMode == true)
        #expect(fixture.status.title == "A")
        fixture.changeModifiers(0x39, [], in: a)
        #expect(a.adapter.isASCIIMode == false)
        #expect(fixture.status.title == "中")
    }

    /// Caps Lock reported as on for a moment, while it only switched the
    /// input source, must not leave the window in ASCII.
    @Test func capsLockThatWasNotOnAfterAllIsUndone() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        a.adapter.deactivate(client: a.text)
        fixture.activate(a, capsLockOn: true)
        #expect(a.adapter.isASCIIMode == true)
        fixture.type("n", into: a)
        #expect(a.adapter.isASCIIMode == false)
        #expect(fixture.engine.input(in: a.id) == "n")
        #expect(fixture.status.title == "中")
    }

    /// The user's own choice stays, whatever Caps Lock did in the meantime.
    @Test func aModeChosenWithShiftOutlivesCapsLockElsewhere() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.tapShift(in: a)
        #expect(a.adapter.isASCIIMode == true)
        for capsLockOn in [true, false] {
            a.adapter.deactivate(client: a.text)
            fixture.activate(a, capsLockOn: capsLockOn)
            #expect(a.adapter.isASCIIMode == true)
            #expect(fixture.status.title == "A")
        }
    }

    nonisolated private static let everyModifierSwitchesModes: @Sendable (String) -> String = {
        $0.replacingOccurrences(of: "Control_L: noop", with: "Control_L: commit_code\n    Alt_L: commit_code\n    Super_L: commit_code")
    }

    /// Rime never hears of a click, so it would take any modifier key that
    /// can switch modes, held for a quick click, for a tap of that key.
    @Test(arguments: [
        (0x38, .shift), (0x3c, .shift), (0x3b, .control), (0x3a, .option), (0x37, .command),
    ] as [(UInt16, MacModifierFlags)], ["", "ni"])
    func aQuickClickWithAModifierHeldDoesNotSwitchModes(key: (code: UInt16, flag: MacModifierFlags), input: String) throws {
        let fixture = try SessionFixture(variants: ["scribe_keys": Self.everyModifierSwitchesModes])
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_keys")
        let clicks = ClickMonitor()
        a.adapter.hasClick = clicks.hasClick
        fixture.activate(a)
        fixture.type(input, into: a)

        fixture.changeModifiers(key.code, key.flag, at: 100, in: a)
        clicks.record(100.1)
        fixture.changeModifiers(key.code, [], at: 100.2, in: a)
        #expect(a.adapter.isASCIIMode == false)
        #expect(fixture.engine.input(in: a.id) == input)
        #expect(a.text.commits.isEmpty)

        // The click is over: the next tap counts, and commits as ever.
        fixture.changeModifiers(key.code, key.flag, at: 101, in: a)
        fixture.changeModifiers(key.code, [], at: 101.1, in: a)
        #expect(a.adapter.isASCIIMode == true)
        #expect(a.text.commits == (input.isEmpty ? [] : [input]))
    }

    /// A slow app hands Shift over late, when the clicks before and after it
    /// have been counted already. Only one between press and release matters.
    @Test func aTapHandedOverLateStillSwitchesModes() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        let clicks = ClickMonitor()
        a.adapter.hasClick = clicks.hasClick
        fixture.activate(a)
        clicks.record(99.9)
        clicks.record(100.15)
        fixture.changeModifiers(0x38, .shift, at: 100, in: a)
        fixture.changeModifiers(0x38, [], at: 100.1, in: a)
        #expect(a.adapter.isASCIIMode == true)
    }

    /// In doubt it is a tap: some remote desktop tools send no times.
    @Test(arguments: [(0, 0), (0, 100.2), (100.2, 0), (100.2, 100), (5, 100.2), (.nan, 100.2), (100, .nan)] as [(TimeInterval, TimeInterval)])
    func aTapWithoutGoodTimesStillSwitchesModes(press: TimeInterval, release: TimeInterval) throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        let clicks = ClickMonitor()
        a.adapter.hasClick = clicks.hasClick
        fixture.activate(a)
        clicks.record(100.1)
        fixture.changeModifiers(0x38, .shift, at: press, in: a)
        fixture.changeModifiers(0x38, [], at: release, in: a)
        #expect(a.adapter.isASCIIMode == true)
    }

    /// Shift+Home on a laptop is Shift+Fn+Left. An editor that keeps the
    /// arrow for itself still lets Scribe see Fn.
    @Test func shiftWithFnDoesNotSwitchModes() throws {
        let fixture = try SessionFixture()
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_test")
        fixture.activate(a)
        fixture.changeModifiers(0x38, .shift, in: a)
        fixture.changeModifiers(0x3f, .shift, in: a)
        fixture.changeModifiers(0x3f, .shift, in: a)
        fixture.changeModifiers(0x38, [], in: a)
        #expect(a.adapter.isASCIIMode == false)
        fixture.tapShift(in: a)
        #expect(a.adapter.isASCIIMode == true)
    }

    /// Rime does not get Command shortcuts either.
    @Test func aCommandShortcutIsNoTapOfCommand() throws {
        let fixture = try SessionFixture(variants: ["scribe_keys": Self.everyModifierSwitchesModes])
        defer { fixture.close() }
        let a = try fixture.makeClient(schema: "scribe_keys")
        fixture.activate(a)
        fixture.changeModifiers(0x37, .command, in: a)
        #expect(!a.adapter.handle(KeyInput(kind: .keyDown, keyCode: 8, characters: "c", charactersIgnoringModifiers: "c",
                                           flags: .command), client: a.text))
        fixture.changeModifiers(0x37, [], in: a)
        #expect(a.adapter.isASCIIMode == false)
    }
}

@MainActor final class SessionFixture {
    let engine = LibrimeEngine.shared
    let panel = RecordingPanel()
    let status = ModeStatusItem()
    var dark = false
    var usesSystemAppearance = false
    lazy var service = RimeService(candidatePanel: panel, modeStatusItem: status, isDark: { [unowned self] in
        self.usesSystemAppearance
            ? NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            : self.dark
    })
    let directory = FileManager.default.temporaryDirectory.appending(path: "scribe-session-\(UUID().uuidString)")
    private var clients: [Client] = []
    /// What the service told the user, in order.
    var told: [DeployMessage] = []
    /// The room left on the user folder's disk, and how often it was asked for.
    var free: Int64 = .max
    var diskChecks = 0

    var user: URL { directory.appending(path: "user") }

    struct Client {
        let adapter: InputAdapter
        let text: RecordingClient
        let id: RimeSessionID
    }

    /// `variants` are further copies of scribe_test, by schema ID, each with
    /// its text changed.
    init(variants: [String: (String) -> String] = [:]) throws {
        let fm = FileManager.default
        let fixtures = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Tests/Fixtures/rime")
        let shared = directory.appending(path: "shared")
        let user = directory.appending(path: "user")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try fm.copyItem(at: fixtures, to: shared)
        try fm.createDirectory(at: user, withIntermediateDirectories: true)
        let squirrelFile = shared.appending(path: "squirrel.yaml")
        let squirrel = try String(contentsOf: squirrelFile, encoding: .utf8)
        try (squirrel + "\napp_options:\n  example.ASCII:\n    ascii_mode: true\n")
            .write(to: squirrelFile, atomically: true, encoding: .utf8)
        let schema = try String(contentsOf: shared.appending(path: "scribe_test.schema.yaml"), encoding: .utf8)
        let inline = schema.replacingOccurrences(of: "schema_id: scribe_test", with: "schema_id: scribe_inline")
            .replacingOccurrences(of: "inline_preedit: false", with: "inline_preedit: true")
            .replacingOccurrences(of: "candidate_list_layout: linear", with: "candidate_list_layout: stacked")
        try inline.write(to: shared.appending(path: "scribe_inline.schema.yaml"), atomically: true, encoding: .utf8)
        let dark = schema.components(separatedBy: "\nstyle:")[0]
            .replacingOccurrences(of: "schema_id: scribe_test", with: "schema_id: scribe_dark") + """

        style:
          color_scheme: test_light
          color_scheme_dark: test_dark
        preset_color_schemes:
          test_light:
            inline_preedit: true
          test_dark:
            inline_preedit: false

        """
        try dark.write(to: shared.appending(path: "scribe_dark.schema.yaml"), atomically: true, encoding: .utf8)
        for (id, change) in variants {
            try change(schema.replacingOccurrences(of: "schema_id: scribe_test", with: "schema_id: \(id)"))
                .write(to: shared.appending(path: "\(id).schema.yaml"), atomically: true, encoding: .utf8)
        }
        try """
        config_version: "1"
        schema_list:
          - schema: scribe_test
          - schema: scribe_inline
          - schema: scribe_dark

        """.appending(variants.keys.sorted().map { "  - schema: \($0)\n" }.joined())
            .write(to: shared.appending(path: "default.yaml"), atomically: true, encoding: .utf8)
        engine.notificationHandler = nil
        engine.allowsNewSession = nil
        // A test process has no notification center.
        service.post = { [weak self] in self?.told.append($0) }
        service.diskSpace = DiskSpace(reported: { [weak self] _ in self?.diskChecks += 1; return self?.free },
                                      canAllocate: { [weak self] bytes, _ in self.map { bytes <= $0.free } ?? true })
        let configuration = RimeConfiguration(sharedDataDirectory: shared, userDataDirectory: user,
                                              minimumLogLevel: 2, appName: "rime.scribe-state-tests")
        // Reloads and restarts use these directories too, never the user's own.
        service.engineConfiguration = { configuration }
        engine.start(configuration)
        #expect(engine.deploy())
        service.startMaintenance(fullCheck: true)
        engine.joinMaintenance()
        service.loadAppearance()
    }

    func makeClient(schema: String, bundleID: String = "example.Editor") throws -> Client {
        let adapter = service.makeAdapter()
        adapter.activate(capsLockOn: false)
        let id = try #require(adapter.sessionID)
        #expect(engine.selectSchema(schema, in: id))
        let client = Client(adapter: adapter, text: RecordingClient(bundleIdentifier: bundleID), id: id)
        clients.append(client)
        return client
    }

    func activate(_ client: Client, capsLockOn: Bool = false, held: MacModifierFlags = []) {
        client.adapter.activate(capsLockOn: capsLockOn, heldModifiers: held, client: client.text)
    }

    /// A modifier key goes down or up, leaving `flags` held.
    func changeModifiers(_ keyCode: UInt16, _ flags: MacModifierFlags, at time: TimeInterval = 0, in client: Client) {
        #expect(!client.adapter.handle(KeyInput(kind: .flagsChanged, keyCode: keyCode, characters: nil,
                                                charactersIgnoringModifiers: nil, flags: flags, timestamp: time),
                                       client: client.text))
    }

    /// Drops every session, as 重新部署 and 同步用户数据 do.
    func dropSessions(by task: String) {
        if task == "reload" {
            service.reload()
        } else {
            #expect(service.startSync())
        }
        engine.joinMaintenance()
    }

    func tapShift(in client: Client) {
        changeModifiers(0x38, .shift, in: client)
        changeModifiers(0x38, [], in: client)
    }

    func type(_ text: String, into client: Client) {
        for character in text {
            let text = String(character)
            _ = client.adapter.handle(KeyInput(kind: .keyDown, keyCode: 45, characters: text,
                                               charactersIgnoringModifiers: text, flags: []), client: client.text)
        }
    }

    /// A key that types no text, such as F4, or one with modifiers.
    func press(_ keyCode: UInt16, _ characters: String? = nil, _ flags: MacModifierFlags = [], in client: Client) -> Bool {
        client.adapter.handle(KeyInput(kind: .keyDown, keyCode: keyCode, characters: characters,
                                       charactersIgnoringModifiers: characters, flags: flags), client: client.text)
    }

    func write(_ text: String, to name: String) throws {
        try text.write(to: user.appending(path: name), atomically: true, encoding: .utf8)
    }

    /// Lets the service hear from librime, but not about the deploy above.
    func connect() async {
        await settle()
        service.connectEngine()
    }

    /// Lets librime finish and its notifications, which come through the main
    /// queue, arrive.
    func settle() async {
        engine.joinMaintenance()
        for _ in 0..<50 {
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
    }

    /// Waits for what librime and the service do by themselves, as in the
    /// app: nothing here waits for librime's thread.
    func wait(until condition: () -> Bool) async {
        for _ in 0..<5000 where !condition() {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(condition())
        for _ in 0..<50 {
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        }
    }

    /// Gives every file librime looks at a time before the last deploy, so
    /// that a start finds nothing to do.
    func makeEverythingOld() throws {
        let past: [FileAttributeKey: Any] = [.modificationDate: Date(timeIntervalSinceNow: -86400)]
        for folder in [user, directory.appending(path: "shared")] {
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !["user.yaml", "build"].contains(name) {
                try FileManager.default.setAttributes(past, ofItemAtPath: folder.appending(path: name).path)
            }
            try FileManager.default.setAttributes(past, ofItemAtPath: folder.path)
        }
    }

    func close() {
        for client in clients { client.adapter.close() }
        engine.notificationHandler = nil
        engine.allowsNewSession = nil
        engine.stop()
        try? FileManager.default.removeItem(at: directory)
    }
}

/// A chord schema: s and d together spell ni, j and k together hao.
private func chordSchema(_ schema: String) -> String {
    schema.replacingOccurrences(of: "    - speller\n", with: "    - chord_composer\n    - speller\n") + """

    chord_composer:
      alphabet: "sdfjkl"
      algebra:
        - xform/^sd$/ni/
        - xform/^jk$/hao/

    """
}

@MainActor final class RecordingPanel: FrontendPanel {
    var appearance = Appearance(light: Theme(), dark: nil)
    weak var delegate: (any CandidatePanelDelegate)?
    var visible = false
    var snapshot: CandidateSnapshot?
    var messages: [String] = []
    func prepare() {}
    func show(_ snapshot: CandidateSnapshot, near caretRect: NSRect) { self.snapshot = snapshot; visible = true }
    func hide() { visible = false }
    func showStatus(_ message: String, near caretRect: NSRect) { messages.append(message); visible = true }
}

@MainActor final class RecordingClient: TextClient {
    let bundleIdentifier: String
    var marked = MarkedText.empty
    var commits: [String] = []
    init(bundleIdentifier: String) { self.bundleIdentifier = bundleIdentifier }
    func insertText(_ text: String) { commits.append(text); marked = .empty }
    func setMarkedText(_ text: MarkedText) { marked = text }
    var hasMarkedText: Bool { marked != .empty }
    let selectedRange = NSRange(location: 0, length: 0)
    func waitForPage() {}
    func caret(at index: Int) -> CaretFinder.Answer { .init(rect: NSRect(x: 200, y: 300, width: 1, height: 20)) }
}
