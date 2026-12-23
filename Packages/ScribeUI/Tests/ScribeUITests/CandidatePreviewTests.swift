import AppKit
import ScribeConfig
import ScribeCore
import Testing

@testable import ScribeUI

@MainActor struct CandidatePreviewTests {
    @Test func preservesRetinaPointSizeAndThemeColors() throws {
        let image = try #require(CandidatePreview.render(Fixtures.pinyinPage, theme: Fixtures.wechatLight, isDark: false))
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(CGFloat(cg.width) == image.size.width * 2)
        #expect(CGFloat(cg.height) == image.size.height * 2)
        #expect(Snapshot.pixel(of: cg, x: 6, y: 4) == [0x00, 0xB1, 0x75, 0xFF])
    }

    @Test func supportsVerticalPreviewWithoutAWindow() throws {
        var theme = Fixtures.wechatLight
        theme.orientation = .vertical
        let image = try #require(CandidatePreview.render(Fixtures.pinyinPage, theme: theme, isDark: false))
        #expect(image.size.height > image.size.width)
    }

    @Test func ignoresEmptyContentAndInvalidScale() {
        #expect(CandidatePreview.render(.init(entries: []), theme: Theme(), isDark: false) == nil)
        #expect(CandidatePreview.render(Fixtures.pinyinPage, theme: Theme(), isDark: false, scale: 0) == nil)
    }

    @Test func drawsAStatusMessage() throws {
        let long = try #require(CandidatePreview.render(status: "中文", theme: Fixtures.wechatLight, isDark: false))
        let short = try #require(CandidatePreview.render(status: "中", theme: Fixtures.wechatLight, isDark: false))
        #expect(long.size.width > short.size.width)
        #expect(long.size.height == short.size.height)
        #expect(CandidatePreview.render(status: "", theme: Theme(), isDark: false) == nil)
    }

    @Test func thePagingStripIsPartOfThePicture() throws {
        var theme = Fixtures.wechatLight
        #expect(CandidatePreview.pagingStrip(of: theme) == 0)
        let without = try #require(CandidatePreview.render(Fixtures.pinyinPage, theme: theme, isDark: false))
        theme.showPaging = true
        let with = try #require(CandidatePreview.render(Fixtures.pinyinPage, theme: theme, isDark: false))
        #expect(abs(with.size.width - without.size.width - CandidatePreview.pagingStrip(of: theme)) < 1)
    }

    @Test func saysWhichFontNamesTheWindowFinds() {
        func finds(_ name: String) -> [Bool] { FontFace.list(squirrel: name).map(CandidatePreview.findsFont) }
        #expect(finds("PingFang SC, PingFangSC-Regular,Helvetica-Bold") == [true, true, true])
        // The name in the font menu of a Chinese system is not one of them.
        #expect(finds("苹方,没有这个字体,No Such Font-Bold") == [false, false, false])
    }
}
