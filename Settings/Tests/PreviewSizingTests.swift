import CoreGraphics
import ScribeConfig
import Testing

struct PreviewSizingTests {
    @Test func theStageIsAsHighAsItsContentWithinLimits() {
        func height(_ content: CGFloat, page: CGFloat = 760) -> CGFloat {
            PreviewSizing.height(showing: [CGSize(width: 100, height: 10), CGSize(width: 100, height: content)], pageHeight: page)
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
        let stage = CGSize(width: 640, height: 160)
        #expect(PreviewSizing.scale(of: CGSize(width: 100, height: 120), in: stage) == 1)
        // The margins go first.
        #expect(PreviewSizing.scale(of: CGSize(width: 100, height: 140), in: stage) == 1)
        #expect(PreviewSizing.scale(of: CGSize(width: 100, height: 280), in: stage) == 0.5)
        #expect(PreviewSizing.scale(of: CGSize(width: 1240, height: 20), in: stage) == 0.5)
        #expect(PreviewSizing.scale(of: .zero, in: stage) == 1)
        #expect(PreviewSizing.note(scale: 1) == nil)
        #expect(PreviewSizing.note(scale: 0.8) == "已缩小到 80%")
    }

    @Test func bothModesAreShownWhereThereIsRoom() {
        #expect(!PreviewSizing.isSideBySide(640))
        #expect(PreviewSizing.isSideBySide(774))
    }

    @Test func theInputIsWhereTheThemePutsIt() {
        var theme = Theme()
        theme.inlinePreedit = true
        #expect(PreviewSample(theme).inline == "ni hao" && PreviewSample(theme).preedit == nil)
        theme.inlineCandidate = true
        #expect(PreviewSample(theme).inline == "你好")
        theme.inlinePreedit = false
        theme.inlineCandidate = false
        #expect(PreviewSample(theme).inline == nil && PreviewSample(theme).preedit == "ni hao")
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
        let first = drawings.drawing(of: Appearance(light: theme, dark: nil), isDark: false, displayScale: 2)
        #expect(first.image != nil && first.size.height > (first.image?.size.height ?? 0))
        #expect(drawings.drawing(of: Appearance(light: theme, dark: nil), isDark: false, displayScale: 2).image === first.image)
        theme.candidateFont.pointSize = 30
        let larger = drawings.drawing(of: Appearance(light: theme, dark: nil), isDark: false, displayScale: 2)
        #expect(larger.size.height > first.size.height)
    }
}
