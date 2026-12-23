import ScribeCore
import ScribeTestSupport
import Testing

@MainActor
@Suite struct InputSessionTests {
    let engine = FakeRimeEngine()
    let session: InputSession

    init() {
        session = InputSession(engine: engine)
    }

    func type(_ text: String) -> [SessionAction] {
        text.flatMap { session.handle(KeyEvent(Keysym.character($0.unicodeScalars.first!))).actions }
    }

    /// As Squirrel creates the Rime session with the client's controller, so
    /// the first key does not wait for librime to load the schema.
    @Test func startingCreatesTheSessionBeforeAnyKey() {
        session.start()
        #expect(engine.createdSessionCount == 1)
        #expect(engine.liveSessionCount == 1)
        _ = type("ni")
        session.start()
        #expect(engine.createdSessionCount == 1)
    }

    @Test func startingWaitsForMaintenance() {
        engine.isInMaintenance = true
        session.start()
        #expect(engine.createdSessionCount == 0)
        engine.isInMaintenance = false
        _ = type("n")
        #expect(engine.createdSessionCount == 1)
    }

    @Test func askingWhetherItStartedDoesNotStartIt() {
        #expect(!session.isStarted)
        session.forgetHeldModifiers()
        #expect(engine.createdSessionCount == 0)
        #expect(engine.processedKeys.isEmpty)
        session.start()
        #expect(session.isStarted)
        engine.isInMaintenance = true
        #expect(!session.isStarted)
        session.forgetHeldModifiers()
        #expect(engine.processedKeys.isEmpty)
        engine.isInMaintenance = false
        session.close()
        #expect(!session.isStarted)
    }

    /// Only the schema's own keys for it ask, not every key typed.
    @Test func aRefusedSchemaKeyReachesNobody() {
        var asked = 0
        session.schemaKeys = [KeyEvent(0x21, modifiers: [.control, .shift])]
        session.allowsSchemaChange = { asked += 1; return false }
        _ = type("ni")
        #expect(asked == 0)
        let keys = engine.processedKeys
        #expect(session.handle(KeyEvent(0x21, modifiers: [.control, .shift])) == KeyResult(handled: true, actions: []))
        #expect(asked == 1)
        #expect(engine.processedKeys == keys)
        session.allowsSchemaChange = { true }
        _ = session.handle(KeyEvent(0x21, modifiers: [.control, .shift]))
        #expect(engine.processedKeys.last == KeyEvent(0x21, modifiers: [.control, .shift]))
    }

    /// One key that nothing uses, and nothing to redraw or commit.
    @Test func forgettingHeldModifiersLeavesTheCompositionAlone() {
        _ = type("ni")
        session.forgetHeldModifiers()
        #expect(engine.processedKeys.last == KeyEvent(0xffffff, modifiers: .release))
        // Only the new letter is news to the client.
        #expect(session.handle(KeyEvent(0x68)).actions.first == .setMarkedText(MarkedText(text: "ni h", caret: 4)))
    }

    /// librime's chord_composer drops a chord when it sees any other key.
    @Test func aChordInProgressIsNotBrokenOff() {
        let timer = ManualChordTimer()
        let session = InputSession(engine: engine, chordTimer: timer)
        session.setOption("_chord_typing", true)
        _ = session.handle(KeyEvent(0x73))
        session.forgetHeldModifiers()
        #expect(engine.processedKeys == [KeyEvent(0x73)])
        timer.fire()
        session.forgetHeldModifiers()
        #expect(engine.processedKeys.last == KeyEvent(0xffffff, modifiers: .release))
    }

    /// In librime itself: a Command press whose release never came keeps the
    /// next tap of Shift from switching modes, unless it is forgotten.
    @Test(arguments: [false, true])
    func rimeForgetsAModifierWhoseReleaseItNeverSaw(forgets: Bool) {
        let session = InputSession(engine: TestRime.engine)
        defer { session.close() }
        _ = session.handle(KeyEvent(Keysym.superL, modifiers: .super))
        if forgets {
            session.forgetHeldModifiers()
        }
        _ = session.handle(KeyEvent(Keysym.shiftL, modifiers: .shift))
        _ = session.handle(KeyEvent(Keysym.shiftL, modifiers: .release))
        #expect(session.option("ascii_mode") == forgets)
    }

    @Test(arguments: [false, true])
    func rimeTakesAReleaseInACombinationForNoTap(isCombination: Bool) {
        let session = InputSession(engine: TestRime.engine)
        defer { session.close() }
        for letter in "ni".unicodeScalars {
            _ = session.handle(KeyEvent(Keysym.character(letter)))
        }
        _ = session.handle(KeyEvent(Keysym.shiftL, modifiers: .shift))
        let release = KeyEvent(Keysym.shiftL, modifiers: .release)
        let result = session.handle(isCombination ? release.asPartOfCombination : release)
        #expect(!result.handled)
        #expect(session.option("ascii_mode") == !isCombination)
        #expect(result.actions.contains(.commit("ni")) == !isCombination)
        #expect(result.actions.isEmpty == isCombination)
    }

    @Test func theFirstKeyUsesTheSchemasPresentation() throws {
        session.onSchemaChange = { _ in
            self.session.presentation = .init(inlinePreedit: false, linear: true)
        }
        let actions = type("n")
        let id = try #require(session.currentSessionID)
        #expect(engine.option("_linear", in: id))
        #expect(actions.first == .setMarkedText(MarkedText(text: "　", caret: 0)))
    }

    @Test func inspectingOrRefreshingAnInactiveSessionDoesNotStartOne() {
        #expect(session.currentSchemaID == nil)
        #expect(session.refreshPresentation().isEmpty)
        #expect(engine.createdSessionCount == 0)
    }

    @Test func aThemeRefreshPreservesInputAndPluginCommentMarks() throws {
        _ = type("ni")
        _ = session.handleProperty("_comment_highlight=1")
        _ = session.handleProperty("_comment_warning=2")
        let keys = engine.processedKeys
        session.presentation.inlinePreedit = false
        let actions = session.refreshPresentation()
        #expect(actions.first == .setMarkedText(MarkedText(text: "　", caret: 0)))
        guard case .showCandidates(let snapshot) = actions.last else {
            Issue.record("The theme change must redraw the candidates")
            return
        }
        #expect(snapshot.accentCommentIndices == [1])
        #expect(snapshot.warningCommentIndices == [2])
        #expect(snapshot.preedit?.text == "ni‸")
        #expect(engine.processedKeys == keys)
        let id = try #require(session.currentSessionID)
        #expect(engine.input(in: id) == "ni")
        #expect(!actions.contains { if case .commit = $0 { true } else { false } })
    }

    @Test func anExpiredSessionDoesNotOwnNotificationsOrRestartForARedraw() throws {
        _ = type("n")
        let id = try #require(session.currentSessionID)
        engine.destroySession(id)
        #expect(!session.owns(id))
        #expect(session.currentSchemaID == nil)
        #expect(session.refreshPresentation().isEmpty)
        #expect(engine.createdSessionCount == 1)
    }

    @Test func typingUpdatesMarkedTextThenCandidates() {
        let first = session.handle(KeyEvent(name: "n")!)
        #expect(first.handled)
        #expect(first.actions.first == .setMarkedText(MarkedText(text: "n", caret: 1)))

        let second = session.handle(KeyEvent(name: "i")!)
        #expect(second.handled)
        #expect(second.actions == [
            .setMarkedText(MarkedText(text: "ni", caret: 2)),
            .showCandidates(CandidateSnapshot(
                entries: [
                    .init(label: "1", text: "你"), .init(label: "2", text: "泥"), .init(label: "3", text: "呢"),
                    .init(label: "4", text: "尼"), .init(label: "5", text: "逆"),
                ],
                isLastPage: false
            )),
        ])
    }

    @Test func withoutInlinePreeditTheWindowShowsTheInput() {
        session.presentation.inlinePreedit = false
        #expect(type("n").first == .setMarkedText(MarkedText(text: "　", caret: 0)))
        // The client keeps its placeholder; only the window changes.
        #expect(type("i") == [
            .showCandidates(CandidateSnapshot(
                entries: [
                    .init(label: "1", text: "你"), .init(label: "2", text: "泥"), .init(label: "3", text: "呢"),
                    .init(label: "4", text: "尼"), .init(label: "5", text: "逆"),
                ],
                isLastPage: false,
                preedit: Preedit(text: "ni‸", selectedRange: 0..<2, caret: 2)
            )),
        ])
    }

    @Test func theSchemaIsReportedOncePerSession() {
        var schemas: [String] = []
        session.onSchemaChange = { schemas.append($0) }
        _ = type("ni")
        #expect(schemas == ["scribe_test"])
        session.close()
        _ = type("n")
        #expect(schemas == ["scribe_test", "scribe_test"])
    }

    @Test func theModeIndicatorUsesTheSchemasShortLabel() {
        #expect(session.modeIndicator == nil, "no session yet")
        _ = type("n")
        #expect(session.modeIndicator == "中")
        session.setOption("ascii_mode", true)
        #expect(session.modeIndicator == "A")
    }

    @Test func selectingASchema() throws {
        var schemas: [String] = []
        session.onSchemaChange = { schemas.append($0) }
        #expect(session.selectSchema("scribe_test"))
        #expect(!session.selectSchema("no_such_schema"))
        _ = type("n")
        #expect(schemas == ["scribe_test"])
    }

    // The client app, as Squirrel handles it.

    @Test func appOptionsAreSetWhenTheSessionStarts() throws {
        session.setClientApp(InputSession.ClientApp(bundleID: "com.apple.Terminal", options: ["ascii_mode": true]))
        _ = session.handle(KeyEvent(name: "a")!)
        let id = try #require(session.currentSessionID)
        #expect(engine.option("ascii_mode", in: id))
        #expect(engine.property("client_app", in: id) == nil)
    }

    @Test func appOptionsAreSetAgainWhenTheAppChanges() throws {
        _ = type("n")
        let id = try #require(session.currentSessionID)
        session.setClientApp(InputSession.ClientApp(bundleID: "org.vim.MacVim", options: ["vim_mode": true]))
        #expect(engine.option("vim_mode", in: id))
        engine.setOption("vim_mode", false, in: id)
        session.setClientApp(InputSession.ClientApp(bundleID: "org.vim.MacVim", options: ["vim_mode": true]))
        #expect(!engine.option("vim_mode", in: id), "the same app again changes nothing")
    }

    @Test func theBundleIDIsReportedWhenAllowed() throws {
        session.setClientApp(InputSession.ClientApp(bundleID: "com.apple.TextEdit", options: [:], reportsBundleID: true))
        let id = try #require(session.currentSessionID)
        #expect(engine.property("client_app", in: id) == "com.apple.TextEdit")
    }

    /// Some text views accept text only after marked text, as Alacritty does.
    @Test func forcedMarkedTextPrecedesADirectCommit() throws {
        let chordTimer = ManualChordTimer()
        let session = InputSession(engine: engine, chordTimer: chordTimer)
        session.setClientApp(InputSession.ClientApp(
            bundleID: "org.alacritty",
            options: ["force_marked_text_for_direct_commit": true, "_chord_typing": true]
        ))
        var actions: [SessionAction] = []
        session.onAsyncActions = { actions += $0 }
        _ = session.handle(KeyEvent(name: "a")!)
        _ = session.handle(KeyEvent(name: "s")!)
        chordTimer.fire()
        // Unmarked, as in Squirrel.
        #expect(actions == [.setMarkedText(MarkedText(text: "as", caret: 2, selectionStart: nil)), .commit("as")])
    }

    @Test func committingAfterMarkedTextNeedsNoForcing() {
        session.setClientApp(InputSession.ClientApp(bundleID: "org.alacritty", options: ["force_marked_text_for_direct_commit": true]))
        _ = type("ni")
        #expect(session.handle(KeyEvent(Keysym.space)).actions.first == .commit("你"))
    }

    @Test func committingReplacesMarkedTextAndHidesCandidates() {
        _ = type("ni")
        let result = session.handle(KeyEvent(Keysym.space))
        #expect(result.handled)
        // Inserting text replaces the marked text, so no separate update.
        #expect(result.actions == [.commit("你"), .hideCandidates])
    }

    @Test func onlyChangesAreReported() {
        _ = type("ni")
        // Already on the last page of "ni"? No: paging changes candidates only.
        let result = session.handle(KeyEvent(Keysym.pageDown))
        #expect(result.actions.count == 1)
        guard case .showCandidates(let snapshot) = result.actions.first else {
            Issue.record("expected a candidate update")
            return
        }
        #expect(snapshot.pageNumber == 1)
        #expect(snapshot.entries.map(\.text) == ["拟", "腻"])
    }

    @Test func escapeClearsMarkedTextAndCandidates() {
        _ = type("ni")
        #expect(session.handle(KeyEvent(Keysym.escape)).actions == [.setMarkedText(.empty), .hideCandidates])
    }

    /// So that the window can show the input alone.
    @Test func aCompositionWithoutCandidatesStillHasASnapshot() {
        session.presentation.inlinePreedit = false
        // "x" spells nothing in the test dictionary.
        let result = session.handle(KeyEvent(name: "x")!)
        #expect(result.actions == [
            .setMarkedText(MarkedText(text: "　", caret: 0)),
            .showCandidates(CandidateSnapshot(
                entries: [],
                preedit: Preedit(text: "x‸", selectedRange: 0..<1, caret: 1)
            )),
        ])
    }

    @Test func idleKeysAreNotHandled() {
        let result = session.handle(KeyEvent(Keysym.space))
        #expect(!result.handled)
        #expect(result.actions.isEmpty)
    }

    @Test func keysPassThroughWhileDeploying() {
        engine.isInMaintenance = true
        let result = session.handle(KeyEvent(name: "n")!)
        #expect(!result.handled)
        #expect(result.actions.isEmpty)
    }

    @Test func commitCompositionCommitsTheUnconvertedInput() {
        _ = type("nihao")
        #expect(session.commitComposition() == [.commit("nihao"), .hideCandidates])
        #expect(session.commitComposition().isEmpty)
    }

    @Test func selectCandidateCommitsIt() {
        _ = type("ni")
        #expect(session.selectCandidate(at: 1) == [.commit("泥"), .hideCandidates])
    }

    @Test func clearCompositionDiscardsIt() {
        _ = type("ni")
        #expect(session.clearComposition() == [.setMarkedText(.empty), .hideCandidates])
    }

    @Test func aDroppedSessionIsReplaced() {
        _ = type("ni")
        session.close()
        #expect(session.handle(KeyEvent(Keysym.space)).handled == false)
        #expect(type("ni").contains(.setMarkedText(MarkedText(text: "ni", caret: 2))))
    }
}
