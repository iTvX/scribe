import AppKit
import ScribeConfig
import ScribeCore
@testable import ScribeUI
import Testing

/// With memorize_size, a panel of horizontal text stays put near the right
/// and the bottom edge of the screen while one word is typed.
@Suite struct PanelHoldTests {
    private static let main = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private struct Step {
        var caret: CGRect
        var size: CGSize
        var screen = main
    }

    private func input(_ step: Step, memorizeSize: Bool = true, pagingOffset: CGFloat = 0, vertical: Bool = false, hold: PanelPlacement.Hold? = nil) -> PanelPlacement.Input {
        PanelPlacement.Input(
            caret: step.caret,
            screen: step.screen,
            size: step.size,
            contentRect: CGRect(origin: .zero, size: vertical ? CGSize(width: step.size.height, height: step.size.width) : step.size),
            isOversized: PanelPlacement.isOversized(step.size, screen: step.screen),
            preeditHeight: nil,
            vertical: vertical,
            memorizeSize: memorizeSize,
            edgeInset: .zero,
            pagingOffset: pagingOffset,
            hold: hold
        )
    }

    /// Places one panel after another, each with what the last one held, as
    /// the window does.
    private func frames(_ steps: [Step], memorizeSize: Bool = true, pagingOffset: CGFloat = 0) -> [CGRect] {
        var hold: PanelPlacement.Hold?
        return steps.map { step in
            let placement = PanelPlacement.place(input(step, memorizeSize: memorizeSize, pagingOffset: pagingOffset, hold: hold))
            hold = placement.hold
            return placement.frame
        }
    }

    // MARK: The right edge

    @Test func theLeftEdgeOnlyMovesLeft() {
        let caret = CGRect(x: 1300, y: 500, width: 1, height: 18)
        let steps = [120, 100, 220, 300, 260, 150, 320, 200].map { Step(caret: caret, size: CGSize(width: $0, height: 30)) }
        #expect(frames(steps).map(\.minX) == [1300, 1300, 1220, 1140, 1140, 1140, 1120, 1120])
        // Squirrel moves candidate 1 with every key.
        #expect(frames(steps, memorizeSize: false).map(\.minX) == [1300, 1300, 1220, 1140, 1180, 1290, 1120, 1240])
    }

    /// The list for a long sentence is wide, and what is left after deleting
    /// most of it is not.
    @Test func aShortListIsNotLeftFarFromTheCaret() {
        let caret = CGRect(x: 1300, y: 500, width: 1, height: 18)
        let steps = [700, 500, 460, 459, 200, 120].map { Step(caret: caret, size: CGSize(width: $0, height: 30)) }
        #expect(frames(steps).map(\.minX) == [740, 740, 740, 981, 1240, 1240])
    }

    @Test func thePagingStripIsPartOfThePanel() {
        let caret = CGRect(x: 1300, y: 500, width: 1, height: 18)
        let steps = [120, 220, 150].map { Step(caret: caret, size: CGSize(width: $0, height: 30)) }
        #expect(frames(steps, pagingOffset: 24).map(\.minX) == [1276, 1220, 1220])
    }

    // MARK: The bottom edge

    @Test func aPanelAboveTheCaretStaysThere() {
        let caret = CGRect(x: 100, y: 100, width: 1, height: 18)
        let steps = [59, 140, 59, 30, 95].map { Step(caret: caret, size: CGSize(width: 200, height: $0)) }
        #expect(frames(steps).map(\.minY) == [36, 123, 123, 123, 123])
        // Squirrel jumps over the line with the number of rows.
        #expect(frames(steps, memorizeSize: false).map(\.minY) == [36, 123, 36, 65, 0])
    }

    /// 495 points below the caret and 377 above. A panel that fits neither
    /// covers the caret at the top of the screen.
    @Test func aPanelGoesBackBelowWhenItFitsOnlyThere() {
        let caret = CGRect(x: 100, y: 500, width: 1, height: 18)
        let steps = [600, 300, 450, 300, 600].map { Step(caret: caret, size: CGSize(width: 200, height: $0)) }
        #expect(frames(steps).map(\.minY) == [300, 523, 45, 195, 300])
    }

    // MARK: The same word

    /// What apps report for the word while it is typed: the first character
    /// or all of them, on a line that grows with a fallback font, rounded to
    /// whole points or not.
    @Test(arguments: [
        CGRect(x: 1300, y: 100, width: 90, height: 18),
        CGRect(x: 1300, y: 100, width: 0, height: 18),
        CGRect(x: 1300.4, y: 99.6, width: 1, height: 18),
        CGRect(x: 1299, y: 101, width: 1, height: 18),
        CGRect(x: 1300, y: 100, width: 1, height: 27),
        CGRect(x: 1300, y: 94, width: 1, height: 27),
        CGRect(x: 1300, y: 104, width: 1, height: 10),
    ])
    func theSameWordHoldsThePanel(caret: CGRect) {
        let first = Step(caret: CGRect(x: 1300, y: 100, width: 1, height: 18), size: CGSize(width: 300, height: 200))
        let frame = frames([first, Step(caret: caret, size: CGSize(width: 180, height: 40))])[1]
        #expect(frame.minX == 1140)
        #expect(frame.minY == caret.maxY + PanelPlacement.caretGap)
    }

    /// A commit of a part moves the rest of the input along the line or to
    /// another one, without a hide in between.
    @Test(arguments: [
        CGRect(x: 1308, y: 100, width: 1, height: 18),
        CGRect(x: 1292, y: 100, width: 1, height: 18),
        CGRect(x: 1300, y: 82, width: 1, height: 18),
        CGRect(x: 1300, y: 118, width: 1, height: 18),
        CGRect(x: 1300, y: 118, width: 1, height: 40),
        CGRect(x: 40, y: 82, width: 1, height: 18),
    ])
    func aWordSomewhereElseStartsAfresh(caret: CGRect) {
        let first = Step(caret: CGRect(x: 1300, y: 100, width: 1, height: 18), size: CGSize(width: 300, height: 200))
        let next = Step(caret: caret, size: CGSize(width: 120, height: 40))
        #expect(frames([first, next])[1] == frames([next])[0])
    }

    /// The distance is from where the word began, not from the last key.
    @Test func aWordThatCreepsAwayIsNotHeld() {
        let steps = [300, 120, 120, 120].enumerated().map { index, width in
            Step(caret: CGRect(x: 1300 + 0.6 * Double(index), y: 500, width: 1, height: 18), size: CGSize(width: width, height: 30))
        }
        #expect(frames(steps).map(\.minX) == [1140, 1140, 1301.2, 1301.8])
    }

    @Test func anotherScreenStartsAfresh() {
        let caret = CGRect(x: 1300, y: 100, width: 1, height: 18)
        let first = Step(caret: caret, size: CGSize(width: 300, height: 200))
        let next = Step(caret: caret, size: CGSize(width: 120, height: 40), screen: CGRect(x: 0, y: 0, width: 1512, height: 982))
        #expect(frames([first, next])[1] == frames([next])[0])
    }

    // MARK: What holds nothing

    @Test func onlyHorizontalTextWithMemorizeSizeIsHeld() {
        let caret = CGRect(x: 1300, y: 100, width: 1, height: 18)
        let step = Step(caret: caret, size: CGSize(width: 300, height: 200))
        let hold = PanelPlacement.place(input(step)).hold
        #expect(hold == PanelPlacement.Hold(caret: caret, screen: Self.main, x: 1140, isAbove: true))
        for other in [input(step, memorizeSize: false, hold: hold), input(step, vertical: true, hold: hold)] {
            var fresh = other
            fresh.hold = nil
            #expect(PanelPlacement.place(other) == PanelPlacement.place(fresh))
            #expect(PanelPlacement.place(other).hold == nil)
        }
    }

    @Test func anOversizedPanelForgetsThePlace() {
        let caret = CGRect(x: 1300, y: 100, width: 1, height: 18)
        let small = Step(caret: caret, size: CGSize(width: 120, height: 40))
        let frames = frames([Step(caret: caret, size: CGSize(width: 300, height: 200)), Step(caret: caret, size: CGSize(width: 2000, height: 200)), small])
        #expect(abs(frames[1].midX - Self.main.midX) < 1e-9)
        #expect(frames[2] == self.frames([small])[0])
    }

    // MARK: Whatever the app answers

    /// Panels of every size one after the other, at carets in, at and beyond
    /// the edges of ordinary, offset and tiny screens, and at what is no
    /// place at all.
    @Test(arguments: [
        main,
        CGRect(x: -1920, y: -340, width: 1920, height: 1080),
        CGRect(x: 1440, y: 900, width: 800, height: 600),
        CGRect(x: 0, y: 0, width: 60, height: 40),
    ])
    func thePanelNeverLeavesTheScreen(screen: CGRect) {
        var carets: [CGRect] = [.zero, .null, .infinite]
        for x in [screen.minX - 500, screen.minX, screen.midX, screen.maxX - 1, screen.maxX, screen.maxX + 500, .infinity, .nan] {
            for y in [screen.minY - 500, screen.minY, screen.midY, screen.maxY - 18, screen.maxY, screen.maxY + 500, -CGFloat.infinity, .nan] {
                carets.append(CGRect(x: x, y: y, width: 1, height: 18))
                carets.append(CGRect(x: x, y: y, width: 0, height: 0))
            }
        }
        let parts = [0, 0.1, 0.45, 0.6, 0.94]
        let sizes = parts.flatMap { width in parts.map { CGSize(width: screen.width * width, height: screen.height * $0) } }
        for caret in carets {
            var hold: PanelPlacement.Hold?
            var last: CGRect?
            for size in sizes + sizes.reversed() {
                let step = Step(caret: caret, size: size, screen: screen)
                let placement = PanelPlacement.place(input(step, hold: hold))
                let frame = placement.frame
                #expect(frame.size == size)
                #expect(screen.insetBy(dx: -1e-6, dy: -1e-6).contains(frame), "\(caret) \(size): \(frame)")
                // Showing the same thing again, as hovering does.
                #expect(PanelPlacement.place(input(step, hold: placement.hold)) == placement, "\(caret) \(size)")
                #expect(PanelPlacement.place(input(step)).frame == PanelPlacement.place(input(step, memorizeSize: false)).frame, "\(caret) \(size)")
                if caret.minX.isFinite, caret.minY.isFinite {
                    let reach = min(caret.minX, screen.maxX) - PanelPlacement.reach
                    #expect(frame.maxX >= reach, "\(caret) \(size): \(frame)")
                    if let last, last.minX + size.width >= reach {
                        #expect(frame.minX <= last.minX, "\(caret) \(size): moved right from \(last)")
                    }
                }
                hold = placement.hold
                last = frame

                let vertical = PanelPlacement.place(input(step, vertical: true)).frame
                #expect(screen.insetBy(dx: -1e-6, dy: -1e-6).contains(vertical), "vertical \(caret) \(size): \(vertical)")
            }
        }
    }
}

/// The window that keeps its place, with real text.
@MainActor
@Suite(.serialized) struct CandidatePanelHoldTests {
    private nonisolated static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    /// Room for about five candidates to the right, or three rows below.
    private let caret = CGRect(x: 1200, y: 100, width: 1, height: 18)

    private func panel(_ style: [String: String]) -> CandidatePanel {
        let panel = CandidatePanel()
        panel.appearance = Appearance(light: SnapshotCases.shared.theme(style: style), dark: nil)
        panel.palette = { _ in Fixtures.lightPalette }
        panel.screenFrame = { _ in Self.screen }
        return panel
    }

    private func page(_ count: Int, preedit: String? = nil) -> CandidateSnapshot {
        let snapshot = CandidateSnapshot(entries: Fixtures.entries(Array(repeating: "中书", count: count)), pageNumber: 1, isLastPage: false)
        return Fixtures.content(snapshot, preedit: preedit).snapshot!
    }

    /// Where the window goes for `snapshot` when nothing came before it.
    private func freshFrame(_ snapshot: CandidateSnapshot, near caret: CGRect, _ style: [String: String]) throws -> CGRect {
        let panel = panel(style)
        defer { panel.hide() }
        panel.show(snapshot, near: caret)
        return try #require(panel.placement).frame
    }

    @Test(arguments: [[:], ["show_paging": "true"]], [nil, "zhong shu ji"])
    func candidateOneStaysPutAtTheRightEdge(_ paging: [String: String], _ preedit: String?) throws {
        let style = paging.merging(["candidate_list_layout": "linear"]) { $1 }
        let panel = panel(style)
        defer { panel.hide() }
        let strip: CGFloat = paging.isEmpty ? 0 : 24
        var frames: [CGRect] = []
        var onScreen: [CGFloat] = []
        for count in [3, 9, 4, 8, 9, 5] {
            panel.show(page(count, preedit: preedit), near: caret)
            let frame = try #require(panel.placement).frame
            #expect(Self.screen.contains(frame))
            frames.append(frame)
            onScreen.append(panel.frame.minX)
        }
        #expect(frames[0].minX == caret.minX - strip)
        #expect(abs(frames[1].maxX - Self.screen.maxX) < 1e-9)
        #expect(frames[1...].allSatisfy { $0.minX == frames[1].minX }, "\(frames)")
        // Nor by a point, when AppKit rounds the window.
        #expect(onScreen[1...].allSatisfy { $0 == onScreen[1] }, "\(onScreen)")
        // One candidate there would be far from the caret.
        panel.show(page(1, preedit: preedit), near: caret)
        #expect(try #require(panel.placement).frame == freshFrame(page(1, preedit: preedit), near: caret, style))

        panel.hide()
        panel.show(page(3, preedit: preedit), near: caret)
        #expect(panel.placement?.frame == frames[0])
    }

    @Test(arguments: [[:], ["show_paging": "true"]], [nil, "zhong shu ji"])
    func theWindowStaysOnItsSideOfTheLine(_ style: [String: String], _ preedit: String?) throws {
        let panel = panel(style)
        defer { panel.hide() }
        var frames: [CGRect] = []
        for count in [2, 9, 1, 5, 2] {
            panel.show(page(count, preedit: preedit), near: caret)
            frames.append(try #require(panel.placement).frame)
        }
        #expect(frames[0].maxY == caret.minY - PanelPlacement.caretGap)
        #expect(frames[1...].allSatisfy { $0.minY == caret.maxY + PanelPlacement.caretGap }, "\(frames)")

        panel.hide()
        panel.show(page(2, preedit: preedit), near: caret)
        #expect(panel.placement?.frame == frames[0])
    }

    /// Choosing the first syllable of two commits it, and the rest goes on
    /// behind it.
    @Test func theWindowFollowsAfterACommit() throws {
        let style = ["candidate_list_layout": "linear"]
        let panel = panel(style)
        defer { panel.hide() }
        panel.show(page(9), near: caret)
        let next = caret.offsetBy(dx: 16, dy: 0)
        panel.show(page(2), near: next)
        #expect(try #require(panel.placement).frame == freshFrame(page(2), near: next, style))
    }

    @Test(arguments: ["stacked", "linear"])
    func hoveringDoesNotMoveTheWindow(_ layout: String) throws {
        let panel = panel(["candidate_list_layout": layout])
        defer { panel.hide() }
        panel.show(page(9), near: caret)
        panel.show(page(3), near: caret)
        let frame = panel.frame
        let last = try #require(panel.view.textRect(ofCandidate: 2))
        panel.mouseMoved(to: CGPoint(x: last.midX, y: last.midY))
        #expect(panel.displayedIndex == 2)
        #expect(panel.frame == frame)
        panel.mouseExited()
        #expect(panel.displayedIndex == 0)
        #expect(panel.frame == frame)
    }

    /// A long message is pushed left too, but says nothing about the
    /// candidates that replace it.
    @Test func aStatusMessageLeavesNothingBehind() throws {
        let panel = panel([:])
        defer { panel.hide() }
        panel.showStatus("default.custom.yaml 有语法错误，整个文件没有生效。", near: caret)
        #expect(try #require(panel.placement).frame.minX < caret.minX)
        panel.show(page(2), near: caret)
        #expect(try #require(panel.placement).frame == freshFrame(page(2), near: caret, [:]))
    }

    @Test(arguments: ["stacked", "linear"])
    func withoutMemorizeSizeEveryKeyStartsAfresh(_ layout: String) throws {
        let style = ["candidate_list_layout": layout, "memorize_size": "false"]
        let panel = panel(style)
        defer { panel.hide() }
        for count in [9, 2, 5] {
            panel.show(page(count), near: caret)
            #expect(try #require(panel.placement).frame == freshFrame(page(count), near: caret, style))
        }
    }

    /// AppKit raises an exception for a window frame that is not a number,
    /// which would take the input method down.
    @Test func aCaretThatIsNoPlaceStillShowsTheWindow() throws {
        let panel = panel([:])
        defer { panel.hide() }
        for caret in [CGRect(x: CGFloat.nan, y: 5, width: 1, height: 18), CGRect(x: 5, y: 5, width: 1, height: CGFloat.nan), .null, .infinite, .zero] {
            panel.show(page(3), near: caret)
            #expect(panel.isVisible)
            #expect(Self.screen.contains(try #require(panel.placement).frame), "\(caret)")
        }
    }
}
