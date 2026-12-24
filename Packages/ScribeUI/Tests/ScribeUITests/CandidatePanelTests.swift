import AppKit
import ScribeConfig
import ScribeCore
@testable import ScribeUI
import Testing

/// Records what the panel reports.
@MainActor
private final class Recorder: CandidatePanelDelegate {
    enum Call: Equatable {
        case select(Int), page(PageDirection), caret(CaretMove)
    }

    var calls: [Call] = []

    func candidatePanel(_ panel: CandidatePanel, didSelectCandidateAt index: Int) {
        calls.append(.select(index))
    }

    func candidatePanel(_ panel: CandidatePanel, didRequestPage direction: PageDirection) {
        calls.append(.page(direction))
    }

    func candidatePanel(_ panel: CandidatePanel, didRequestCaretMove direction: CaretMove) {
        calls.append(.caret(direction))
    }
}

@MainActor
@Suite(.serialized) struct CandidatePanelTests {
    private let caret = NSRect(x: 200, y: 500, width: 1, height: 18)

    private func panel(_ theme: Theme = Fixtures.squirrelDefaults) -> (CandidatePanel, Recorder) {
        let panel = CandidatePanel()
        panel.appearance = Appearance(light: theme, dark: nil)
        panel.palette = { _ in Fixtures.lightPalette }
        let recorder = Recorder()
        panel.delegate = recorder
        return (panel, recorder)
    }

    /// Waits for a status message to hide by itself. Its timer runs on the
    /// main actor, which other suites keep busy on CI, so a fixed sleep is
    /// sometimes too short.
    private func hidesByItself(_ panel: CandidatePanel) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(10)
        while panel.isVisible, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        return !panel.isVisible
    }

    private func center(of candidate: Int, in panel: CandidatePanel) throws -> CGPoint {
        let rect = try #require(panel.view.textRect(ofCandidate: candidate))
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    @Test func showAndHide() {
        let (panel, _) = panel()
        #expect(!panel.isVisible)
        panel.show(Fixtures.pinyinPage, near: caret)
        #expect(panel.isVisible)
        panel.hide()
        #expect(!panel.isVisible)
    }

    @Test func placedBelowTheCaret() {
        let (panel, _) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        #expect(panel.frame.minX == caret.minX)
        #expect(panel.frame.maxY == caret.minY - PanelPlacement.caretGap)
        // AppKit rounds the window to whole points; the panel keeps its size.
        #expect(abs(panel.view.frame.width - panel.frame.width) < 1)
        #expect(abs(panel.view.frame.height - panel.frame.height) < 1)
    }

    @Test func nothingToShowHides() {
        let (panel, _) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        // The session sends no preedit when it is inline.
        panel.show(CandidateSnapshot(entries: [], preedit: nil), near: caret)
        #expect(!panel.isVisible)
    }

    @Test func aPreeditAloneShows() {
        let (panel, _) = panel()
        panel.show(CandidateSnapshot(entries: [], preedit: Preedit(text: "zh", selectedRange: 0..<2, caret: 2)), near: caret)
        #expect(panel.isVisible)
        panel.hide()
    }

    @Test func statusMessagesHideByThemselves() async throws {
        let (panel, _) = panel()
        panel.statusDuration = .milliseconds(50)
        panel.showStatus("中文", near: caret)
        #expect(panel.isVisible)
        // An empty update does not cut the message short.
        panel.show(CandidateSnapshot(entries: []), near: caret)
        #expect(panel.isVisible)
        #expect(try await hidesByItself(panel))
    }

    /// A mode or a schema is read at a glance, a sentence is not.
    @Test func longMessagesStayLonger() {
        let (panel, _) = panel()
        func milliseconds(_ message: String) -> Double {
            (panel.duration(ofStatus: message) / .milliseconds(1)).rounded()
        }
        #expect(milliseconds("中文") == 1200)
        #expect(milliseconds("倉頡五代·快打模式") == 1200)
        #expect(milliseconds(String(repeating: "字", count: 10)) == 1200)
        #expect(milliseconds("磁盘空间不足，中文输入暂停") == 1500)
        #expect(milliseconds("default.custom.yaml 有语法错误，整个文件没有生效。") == 3700)
        #expect(milliseconds(String(repeating: "字", count: 58)) == 6000)
        #expect(milliseconds(String(repeating: "字", count: 500)) == 6000)
    }

    @Test func aLongMessageIsStillUpWhenAShortOneIsGone() async throws {
        let (panel, _) = panel()
        panel.statusDuration = .milliseconds(30)
        panel.showStatus("default.custom.yaml 有语法错误，整个文件没有生效。", near: caret)
        try await Task.sleep(for: .milliseconds(300))
        #expect(panel.isVisible)
        // Typing does not wait for it.
        panel.show(Fixtures.pinyinPage, near: caret)
        #expect(panel.view.text?.candidateRanges.count == 5)
        panel.hide()
    }

    @Test func candidatesReplaceTheStatusMessage() async throws {
        let (panel, _) = panel()
        panel.statusDuration = .milliseconds(50)
        panel.showStatus("中文", near: caret)
        panel.show(Fixtures.pinyinPage, near: caret)
        try await Task.sleep(for: .milliseconds(300))
        #expect(panel.isVisible)
        panel.hide()
    }

    @Test func clickingACandidateSelectsIt() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let second = try center(of: 1, in: panel)
        panel.mouseDown(at: second)
        panel.mouseUp(at: second)
        #expect(recorder.calls == [.select(1)])
        // Each click needs a press of its own.
        panel.mouseUp(at: second)
        #expect(recorder.calls == [.select(1)])
    }

    @Test func releasingOnAnotherCandidateSelectsNothing() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        panel.mouseDown(at: try center(of: 1, in: panel))
        panel.mouseUp(at: try center(of: 2, in: panel))
        #expect(recorder.calls.isEmpty)
        // Not even on the highlighted row, where Squirrel selects when the
        // press missed every candidate.
        panel.mouseDown(at: CGPoint(x: -10, y: -10))
        panel.mouseUp(at: try center(of: 0, in: panel))
        #expect(recorder.calls.isEmpty)
    }

    /// The whole row and the whole bar are the candidates, not only the text.
    @Test func clickingBesideTheTextSelectsToo() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let last = try #require(panel.view.textRect(ofCandidate: 4))
        let endOfTheRow = CGPoint(x: panel.view.bounds.maxX - 2, y: last.midY)
        #expect(last.maxX + 20 < endOfTheRow.x)
        panel.mouseMoved(to: endOfTheRow)
        #expect(panel.displayedIndex == 4)
        panel.mouseDown(at: endOfTheRow)
        panel.mouseUp(at: endOfTheRow)
        #expect(recorder.calls == [.select(4)])
    }

    @Test func hoveringHighlightsOnlyInTheWindow() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        panel.mouseMoved(to: try center(of: 3, in: panel))
        #expect(panel.displayedIndex == 3)
        panel.mouseExited()
        #expect(panel.displayedIndex == 0)
        #expect(recorder.calls.isEmpty)
    }

    /// The window turns vertical text a quarter turn, so its rows go from
    /// right to left. The mouse finds them where they are on screen.
    @Test(arguments: [false, true]) func theMouseFindsTheRowsOnScreen(vertical: Bool) throws {
        var theme = Fixtures.squirrelDefaults
        theme.orientation = vertical ? .vertical : .horizontal
        let (panel, _) = panel(theme)
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let window = try #require(panel.view.window)
        let size = window.frame.size
        for row in [3, 1, 4, 0, 2] {
            let across = 1 - (CGFloat(row) + 0.5) / 5
            let event = try #require(NSEvent.mouseEvent(
                with: .mouseMoved,
                location: vertical ? CGPoint(x: size.width * across, y: size.height / 2) : CGPoint(x: size.width / 2, y: size.height * across),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
            ))
            window.sendEvent(event)
            #expect(panel.displayedIndex == row)
        }
    }

    /// Pressing a candidate and sliding away to cancel used to leave it
    /// highlighted, while Space went on committing Rime's.
    @Test func aCancelledClickLeavesRimesRowHighlighted() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let fourth = try center(of: 3, in: panel)
        let outside = CGPoint(x: -10, y: -10)
        // AppKit sends mouseExited while the button is still down.
        panel.mouseMoved(to: fourth)
        panel.mouseDown(at: fourth)
        panel.mouseExited()
        #expect(panel.displayedIndex == 0)
        panel.mouseUp(at: outside)
        #expect(panel.displayedIndex == 0)

        // Without the exit, letting go is what tells.
        panel.mouseMoved(to: fourth)
        panel.mouseDown(at: fourth)
        panel.mouseUp(at: outside)
        #expect(panel.displayedIndex == 0)
        #expect(recorder.calls.isEmpty)
    }

    /// Once the pointer has left, nothing shows that the press still counts.
    @Test func comingBackWithTheButtonDownSelectsNothing() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let fourth = try center(of: 3, in: panel)
        panel.mouseDown(at: fourth)
        panel.mouseExited()
        panel.mouseUp(at: fourth)
        #expect(recorder.calls.isEmpty)
        // The pointer is on it all the same, and the next click counts.
        #expect(panel.displayedIndex == 3)
        panel.mouseDown(at: fourth)
        panel.mouseUp(at: fourth)
        #expect(recorder.calls == [.select(3)])
    }

    @Test func candidatesThatArriveDuringAClickAreNotSelected() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let second = try center(of: 1, in: panel)
        var next = Fixtures.pinyinPage
        next.entries[1].text = "种树"
        panel.mouseDown(at: second)
        panel.show(next, near: caret)
        panel.mouseUp(at: second)
        #expect(recorder.calls.isEmpty)

        // The same candidate in the same place is still the one pressed,
        // whatever became of the others.
        next.entries.removeLast()
        panel.mouseDown(at: second)
        panel.show(next, near: caret)
        panel.mouseUp(at: second)
        #expect(recorder.calls == [.select(1)])
    }

    @Test func hidingForgetsThePress() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let second = try center(of: 1, in: panel)
        panel.mouseDown(at: second)
        panel.hide()
        panel.show(Fixtures.pinyinPage, near: caret)
        panel.mouseUp(at: second)
        #expect(recorder.calls.isEmpty)
    }

    @Test func pagingArrowsPage() throws {
        var theme = Fixtures.squirrelDefaults
        theme.showPaging = true
        let (panel, recorder) = panel(theme)
        panel.show(CandidateSnapshot(entries: Fixtures.pinyinPage.entries, pageNumber: 1, isLastPage: false), near: caret)
        defer { panel.hide() }
        // The arrows sit in the 24-point paging strip, a third and two
        // thirds down the first row with its line spacing, below the top
        // inset; pressing one and releasing on the other does nothing.
        let height = try #require(panel.view.textRect(ofCandidate: 0)).height + 5
        let top = 5 - 2.5
        let down = CGPoint(x: 12, y: top + height * 2 / 3)
        let up = CGPoint(x: 12, y: top + height / 3)
        #expect(panel.view.hit(at: down).page == .down)
        #expect(panel.view.hit(at: up).page == .up)
        panel.mouseDown(at: down)
        panel.mouseUp(at: down)
        panel.mouseDown(at: up)
        panel.mouseUp(at: down)
        #expect(recorder.calls == [.page(.down)])
    }

    @Test func clickingThePreeditMovesTheCaretOneStep() throws {
        var theme = Fixtures.squirrelDefaults
        theme.inlinePreedit = false
        let (panel, recorder) = panel(theme)
        var snapshot = Fixtures.pinyinPage
        snapshot.preedit = Preedit(text: "zhong shu", selectedRange: 0..<9, caret: 6)
        panel.show(snapshot, near: caret)
        defer { panel.hide() }
        let row = try #require(panel.view.textRect(ofCandidate: 0))
        let preeditY = row.minY - 12
        func click(_ x: CGFloat) {
            let point = CGPoint(x: x, y: preeditY)
            panel.mouseDown(at: point)
            panel.mouseUp(at: point)
        }
        click(row.minX + 3)
        #expect(panel.view.hit(at: CGPoint(x: row.minX + 3, y: preeditY)).preeditIndex == 0)
        click(row.minX + 60)
        #expect(recorder.calls == [.caret(.towardStart), .caret(.towardEnd)])
    }

    /// The preedit and the space beside it are no candidates: a click there
    /// selects none, and the highlight says so. A press on a candidate that
    /// ends there does not move the caret either.
    @Test func thePreeditIsNotACandidate() throws {
        var theme = Fixtures.squirrelDefaults
        theme.inlinePreedit = false
        let (panel, recorder) = panel(theme)
        var snapshot = Fixtures.pinyinPage
        snapshot.preedit = Preedit(text: "zhong", selectedRange: 0..<5, caret: 5)
        panel.show(snapshot, near: caret)
        defer { panel.hide() }
        let row = try #require(panel.view.textRect(ofCandidate: 0))
        let onPreedit = CGPoint(x: row.minX + 3, y: row.minY - 12)
        let besidePreedit = CGPoint(x: panel.view.bounds.maxX - 5, y: row.minY - 12)
        let fourth = try center(of: 3, in: panel)
        for point in [onPreedit, besidePreedit] {
            panel.mouseMoved(to: fourth)
            #expect(panel.displayedIndex == 3)
            panel.mouseMoved(to: point)
            #expect(panel.displayedIndex == 0)

            panel.mouseMoved(to: fourth)
            panel.mouseDown(at: fourth)
            panel.mouseUp(at: point)
            #expect(panel.displayedIndex == 0)
            panel.mouseDown(at: point)
            panel.mouseUp(at: fourth)
        }
        #expect(recorder.calls.isEmpty)
    }

    /// AppKit delivers mouseExited to a window just ordered out with the
    /// pointer in it, and the panel used to show itself again with stale
    /// candidates, or a status message, and leave them up.
    @Test func mouseEventsAfterHidingNeitherShowNorSelect() throws {
        let (panel, recorder) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        let other = try center(of: 3, in: panel)
        let first = try center(of: 0, in: panel)
        panel.mouseMoved(to: other)
        panel.hide()

        panel.mouseExited()
        panel.mouseMoved(to: other)
        panel.mouseDown(at: first)
        panel.mouseUp(at: first)

        #expect(!panel.isVisible)
        #expect(panel.view.window?.isVisible != true)
        #expect(recorder.calls.isEmpty)
    }

    @Test func aStatusUnderTheMouseHidesForGood() async throws {
        let (panel, _) = panel()
        panel.statusDuration = .milliseconds(30)
        panel.show(Fixtures.pinyinPage, near: caret)
        panel.mouseMoved(to: try center(of: 2, in: panel))
        panel.hide()
        panel.showStatus("中文", near: caret)
        #expect(try await hidesByItself(panel))
        panel.mouseExited()
        #expect(!panel.isVisible)
    }

    /// librime announces a mode change after the key's own update; the
    /// message must not replace the candidates or hide them later.
    @Test func aStatusDuringACompositionKeepsTheCandidates() async throws {
        let (panel, _) = panel()
        panel.statusDuration = .milliseconds(30)
        panel.show(Fixtures.pinyinPage, near: caret)
        panel.showStatus("繁", near: caret)
        #expect(panel.view.text?.candidateRanges.count == 5)
        try await Task.sleep(for: .milliseconds(200))
        #expect(panel.isVisible)
        panel.hide()
    }

    /// The window's alphaValue fades the panel on screen; the panel's own
    /// drawing must not fade it a second time.
    @Test func theThemesAlphaIsAppliedOnceInTheWindow() throws {
        var theme = Fixtures.aqua
        theme.alpha = 0.6
        let (panel, _) = panel(theme)
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let layer = try #require(panel.view.layer)
        let size = panel.view.bounds.size
        let context = try #require(CGContext(
            data: nil, width: Int(size.width.rounded(.up)), height: Int(size.height.rounded(.up)),
            bitsPerComponent: 8, bytesPerRow: 0, space: PanelRenderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: 1, y: -1)
        layer.render(in: context)
        // A background pixel in the middle of the right edge.
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let x = context.width - 3, y = context.height / 2
        let layerAlpha = CGFloat(data[y * context.bytesPerRow + x * 4 + 3]) / 255
        let windowAlpha = try #require(panel.view.window).alphaValue
        // aqua's background has an alpha of its own.
        let background = PanelTheme(theme, palette: Fixtures.lightPalette).backgroundColor.alphaComponent
        #expect(abs(layerAlpha - background) < 0.02, "the panel's drawing faded itself: \(layerAlpha)")
        #expect(abs(layerAlpha * windowAlpha - background * 0.6) < 0.02, "on screen: \(layerAlpha * windowAlpha)")
    }

    @Test func windowShowsWhatTheRendererDraws() throws {
        var theme = Fixtures.aqua
        theme.shadowSize = 4
        theme.hilitedCornerRadius = 4
        let (panel, _) = panel(theme)
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let layer = try #require(panel.view.layer)
        let scale = panel.backingScale
        let size = panel.view.bounds.size
        let context = try #require(CGContext(
            data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)),
            bitsPerComponent: 8, bytesPerRow: 0, space: PanelRenderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // The view is flipped, and so is its layer's geometry. The window
        // cuts the panel where AppKit rounds its content view.
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        context.clip(to: PanelRenderer.windowClip(viewSize: size, screenSize: size, vertical: false, scale: scale))
        layer.render(in: context)
        let window = try #require(context.makeImage())
        let expected = try #require(PanelRenderer.render(
            Fixtures.content(Fixtures.pinyinPage),
            theme: PanelTheme(theme, palette: Fixtures.lightPalette),
            appearance: Fixtures.light,
            scale: scale
        ))
        let comparison = Snapshot.Comparison(expected: expected, actual: window)
        #expect(comparison.matches, "\(comparison)")
        if !comparison.matches {
            let failures = Snapshot.artifactsDirectory.appending(path: "window")
            try? Snapshot.write(expected, to: failures.appending(path: "renderer.png"))
            try? Snapshot.write(window, to: failures.appending(path: "window.png"))
        }
    }

    /// The window turns a vertical panel with a layer transform, so the
    /// panel itself draws unturned, as the renderer draws it.
    @Test func verticalPanelsTurnAsLayers() throws {
        var theme = Fixtures.squirrelDefaults
        theme.orientation = .vertical
        let (panel, _) = panel(theme)
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        let contentLayer = try #require(panel.contentView?.layer)
        let turn = contentLayer.affineTransform()
        #expect(abs(turn.a) < 1e-9 && abs(turn.d) < 1e-9)
        #expect(turn.b == -1 && turn.c == 1)
        #expect(panel.view.layer?.affineTransform() == .identity)
        // Lines run down the screen: the window is as tall as the view is wide.
        #expect(abs(panel.frame.height - panel.view.frame.width) < 1)
        #expect(abs(panel.frame.width - panel.view.frame.height) < 1)
    }

    @Test func commentMarksFromTheSnapshotReachTheDrawing() throws {
        var theme = Fixtures.lostTemple
        theme.colors.accentText = Fixtures.color("0x3c9cff")
        theme.colors.warningText = Fixtures.color("0x3030ff")
        let (panel, _) = panel(theme)
        // Rows 1 and 3 have comments; row 0 is highlighted.
        var snapshot = Fixtures.pinyinPage
        snapshot.accentCommentIndices = [1]
        snapshot.warningCommentIndices = [3]
        panel.show(snapshot, near: caret)
        defer { panel.hide() }
        let text = try #require(panel.view.text)
        func commentColor(_ row: Int) -> NSColor? {
            text.string.attribute(.foregroundColor, at: NSMaxRange(text.candidateRanges[row]) - 1, effectiveRange: nil) as? NSColor
        }
        let drawn = PanelTheme(theme, palette: Fixtures.lightPalette)
        #expect(commentColor(1) == drawn.accentCommentTextColor)
        #expect(commentColor(3) == drawn.warningCommentTextColor)
    }

    /// Squirrel's choice: the dark theme in dark mode when there is one;
    /// a light-only scheme that is not native keeps the light appearance.
    @Test func darkModeUsesTheDarkThemeWhenThereIsOne() {
        let panel = themedPanel(Appearance(light: Fixtures.aqua, dark: Fixtures.lostTemple), system: Fixtures.dark)
        defer { panel.hide() }
        #expect(panel.view.theme?.backgroundColor == PanelTheme(Fixtures.lostTemple, palette: Fixtures.darkPalette).backgroundColor)
        #expect(panel.windowAppearance?.name == .darkAqua)

        panel.systemAppearance = { Fixtures.light }
        panel.show(Fixtures.pinyinPage, near: caret)
        #expect(panel.view.theme?.backgroundColor == PanelTheme(Fixtures.aqua, palette: Fixtures.lightPalette).backgroundColor)
        #expect(panel.windowAppearance?.name == .aqua)
    }

    @Test func aLightOnlySchemeStaysLightInDarkMode() {
        let appearance = Appearance(light: Fixtures.aqua, dark: nil)
        #expect(appearance.forcesLightAppearance)
        let panel = themedPanel(appearance, system: Fixtures.dark)
        defer { panel.hide() }
        #expect(panel.view.theme?.backgroundColor == PanelTheme(Fixtures.aqua, palette: Fixtures.lightPalette).backgroundColor)
        #expect(panel.windowAppearance?.name == .aqua)
    }

    @Test func nativeColoursFollowTheSystemWithoutADarkTheme() {
        let panel = themedPanel(Appearance(light: Fixtures.squirrelDefaults, dark: nil), system: Fixtures.dark)
        defer { panel.hide() }
        #expect(panel.view.theme?.backgroundColor == Fixtures.darkPalette.windowBackground)
        #expect(panel.windowAppearance?.name == .darkAqua)
    }

    private func themedPanel(_ appearance: Appearance, system: NSAppearance) -> CandidatePanel {
        let panel = CandidatePanel()
        panel.appearance = appearance
        panel.palette = { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? Fixtures.darkPalette : Fixtures.lightPalette }
        panel.systemAppearance = { system }
        panel.screenFrame = { _ in PanelRenderer.referenceScreen }
        panel.show(Fixtures.pinyinPage, near: caret)
        return panel
    }

    @Test func pointsOutsideThePanelHitNothing() throws {
        let (panel, _) = panel()
        panel.show(Fixtures.pinyinPage, near: caret)
        defer { panel.hide() }
        #expect(panel.view.hit(at: CGPoint(x: -5, y: 10)) == PanelHit())
        #expect(panel.view.hit(at: try center(of: 4, in: panel)).candidate == 4)
    }
}
