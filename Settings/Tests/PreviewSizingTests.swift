import AppKit
import ScribeConfig
import ScribeUI
import Testing

struct PreviewSizingTests {
    /// One stage with the switch, and two with the modes' names.
    private let one = PreviewSizing(width: 640, pageHeight: 760)
    private let two = PreviewSizing(width: 774, pageHeight: 760)

    @Test func theStageIsAsHighAsItsContentWithinLimits() {
        func height(_ content: CGFloat, page: CGFloat = 760) -> CGFloat {
            PreviewSizing(width: 640, pageHeight: page)
                .height(showing: [CGSize(width: 100, height: 10), CGSize(width: 100, height: content)])
        }
        #expect(height(30) == PreviewSizing.shortest)
        #expect(height(120) == 160)
        #expect(height(120.4) == 161)
        #expect(height(400) == 200)
        // The smallest window keeps its room for the settings.
        #expect(height(400, page: 620) == 160)
        #expect(height(400, page: 1200) == 200)
    }

    @Test func onlyWhatDoesNotFitIsDrawnSmaller() {
        func scale(_ width: CGFloat, _ height: CGFloat) -> CGFloat { one.placement(of: CGSize(width: width, height: height), height: 160).scale }
        #expect(scale(100, 120) == 1)
        // The margins go first.
        #expect(scale(100, 140) == 1)
        #expect(scale(100, 280) == 0.5)
        // Nobody sees that this is smaller, only that it is not sharp.
        #expect(scale(100, 142) == 1)
        #expect(scale(0, 0) == 1)
        #expect(PreviewSizing.note(scale: 1) == nil)
        #expect(PreviewSizing.note(scale: 0.8) == "已缩小到 80%")
    }

    @Test func bothModesAreShownWhereThereIsRoom() {
        #expect(!one.isSideBySide && one.width == 640)
        #expect(two.isSideBySide && two.width == 387)
    }

    /// The switch and the names used to lie on top of a wide window.
    @Test func whatIsInTheCornersIsNeverCovered() {
        // A narrow one is in the middle, between the corners.
        #expect(one.placement(of: CGSize(width: 100, height: 120), height: 160).origin == CGPoint(x: 270, y: 20))
        // A wide one is below the switch, and the stage gives it the room.
        let wide = CGSize(width: 500, height: 100)
        #expect(one.height(showing: [wide]) == 158)
        #expect(one.placement(of: wide, height: 158) == .init(scale: 1, origin: CGPoint(x: 70, y: 38)))
        // Or above the mode's name.
        #expect(two.height(showing: [CGSize(width: 320, height: 100)]) == 150)
        #expect(two.placement(of: CGSize(width: 320, height: 100), height: 150).origin.y == 20)

        for sizing in [one, two] {
            for width in stride(from: 10.0, through: 1200, by: 35) {
                for height in stride(from: 10.0, through: 700, by: 23) {
                    for stage in [sizing.height(showing: [CGSize(width: width, height: height)]), PreviewSizing.shortest] {
                        let placement = sizing.placement(of: CGSize(width: width, height: height), height: stage)
                        let window = CGRect(origin: placement.origin, size: CGSize(width: width * placement.scale, height: height * placement.scale))
                        #expect(placement.scale > 0 && placement.scale <= 1)
                        #expect(CGRect(x: 0, y: 0, width: sizing.width, height: stage).contains(window))
                        var corners: [CGRect] = []
                        if sizing.isSideBySide {
                            corners.append(CGRect(x: 0, y: stage - 23, width: 34, height: 23))
                        } else {
                            corners.append(CGRect(x: sizing.width - 94, y: 0, width: 94, height: 30))
                        }
                        if placement.scale < 1 { corners.append(CGRect(x: sizing.width - 84, y: stage - 23, width: 84, height: 23)) }
                        for corner in corners { #expect(!corner.intersects(window), "\(width)×\(height) in \(stage)") }
                    }
                }
            }
        }
    }

    @Test func theInputIsWhereTheThemePutsIt() {
        var theme = Theme()
        theme.inlinePreedit = true
        #expect(PreviewSample(theme).inline == "ni hao" && PreviewSample(theme).preedit == nil)
        theme.inlineCandidate = true
        #expect(PreviewSample(theme).inline == "你好")
        theme.inlinePreedit = false
        theme.inlineCandidate = false
        #expect(PreviewSample(theme).inline == nil && PreviewSample(theme).preedit == "ni hao‸")
        let samples = [StatusMessageType.long, .short, .mix].map(PreviewSample.statuses)
        #expect(Set(samples).count == 3)
    }

    @Test @MainActor func nothingShrinksUnderThePointer() {
        let layout = PinnedLayout()
        #expect(layout.height(.stage, wanted: 150, isHeld: false) == 150)
        #expect(layout.height(.stage, wanted: 180, isHeld: true) == 180)
        #expect(layout.height(.stage, wanted: 140, isHeld: true) == 180)
        #expect(layout.height(.notice, wanted: 0, isHeld: true) == 0)
        #expect(layout.height(.stage, wanted: 140, isHeld: false) == 140)
    }

    @Test @MainActor func thePictureOfALookIsDrawnOnce() {
        let drawings = PreviewDrawings()
        var theme = Theme()
        theme.inlinePreedit = true
        func draw() -> PreviewDrawings.Drawing {
            drawings.drawings(of: Appearance(light: theme, dark: nil), in: one, displayScale: 2).light
        }
        let first = draw()
        #expect(first.image != nil && first.size.height > (first.image?.size.height ?? 0))
        #expect(draw().image === first.image)
        theme.candidateFont.pointSize = 20
        #expect(draw().size.height > first.size.height)
    }

    /// Four candidates in a small font, fewer in a large one, and as many in
    /// light as in dark mode.
    @Test @MainActor func aLargeFontShowsFewerCandidatesInTheirRealSize() {
        let drawings = PreviewDrawings()
        func rows(_ size: Double, dark: Double? = nil) -> (light: CGFloat, dark: CGFloat, scale: CGFloat) {
            var theme = Theme()
            theme.candidateFont.pointSize = size
            var other = theme
            other.candidateFont.pointSize = dark ?? size
            let looks = drawings.drawings(of: Appearance(light: theme, dark: other), in: one, displayScale: 2)
            // Without the code above them, in lines of the font's height.
            return (looks.light.size.height / size, looks.dark.size.height / (dark ?? size),
                    one.placement(of: looks.light.size, height: one.tallest).scale)
        }
        let (small, large, huge) = (rows(14), rows(36), rows(90))
        #expect(small.scale == 1 && large.scale == 1 && huge.scale < 1)
        // One line less, and two more.
        #expect(abs(small.light - large.light - 1.2) < 0.2 && abs(large.light - huge.light - 1.2) < 0.2)
        #expect(abs(rows(14, dark: 36).light - small.light + 1.2) < 0.2)
    }

    /// The preview is the window's own drawing: with the theme of the mode, and
    /// its opacity.
    @Test @MainActor func eachModeIsDrawnAsTheWindowDrawsIt() throws {
        let model = try LooksFixture(.maxSquirrel).model()
        model.set("appearance/alpha", "0.5")
        let appearance = try #require(model.preview)
        let looks = PreviewDrawings().drawings(of: appearance, in: two, displayScale: 2)
        for (drawing, isDark) in [(looks.light, false), (looks.dark, true)] {
            let theme = appearance.theme(isDark: isDark)
            #expect(theme.alpha == 0.5)
            let snapshots = (2...4).map { PreviewDrawings.snapshot(PreviewSample(theme), candidates: $0) }
            let expected = snapshots.compactMap { CandidatePreview.render($0, theme: theme, isDark: isDark)?.tiffRepresentation }
            #expect(expected.contains(try #require(drawing.image?.tiffRepresentation)))
        }
        #expect(looks.light.image?.tiffRepresentation != looks.dark.image?.tiffRepresentation)
    }
}
