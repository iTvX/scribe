import AppKit
import ScribeConfig
import ScribeCore
@testable import ScribeUI
import Testing

/// The themes of SharedSupport/scribe.yaml, as the candidate window draws
/// them. What they look like is in `PanelSnapshotTests`.
@Suite struct ShippedThemeTests {
    static let themes = ["scribe_vermilion", "scribe_pale", "scribe_blue"]

    /// Every text is readable (WCAG AA, 4.5:1) on what is really behind it.
    /// The window is translucent, so that depends on the window below: a
    /// backdrop's channels lie between black's and white's, so do the blended
    /// ones, and the darkest and lightest results bound all others.
    @Test(arguments: themes, [false, true])
    func textIsReadable(_ id: String, dark: Bool) throws {
        let theme = Self.theme(id, dark: dark)
        let background = try RGB(theme.backgroundColor)
        let highlight = try RGB(try #require(theme.highlightedBackColor))
        #expect(highlight.alpha == 1, "The highlight is drawn over the background, so it must hide it")
        // Nothing else is drawn between the text and the background.
        #expect(theme.preeditBackgroundColor == nil)
        #expect(theme.candidateBackColor == nil)
        #expect(theme.highlightedPreeditColor == nil)

        let onBackground: [(String, NSColor)] = [
            ("candidate_text", theme.candidateTextColor),
            ("label", theme.candidateLabelColor),
            ("comment", theme.commentTextColor),
            ("preedit_text", theme.textColor),
            ("preedit_highlight_text", theme.highlightedTextColor),
            ("accent", try #require(theme.accentCommentTextColor)),
            ("warning", try #require(theme.warningCommentTextColor)),
        ]
        for (backdropName, backdrop) in Self.backdrops {
            let behind = background.over(backdrop)
            for (name, color) in onBackground {
                let ratio = try RGB(color).contrast(with: behind)
                #expect(ratio >= 4.5, "\(id) \(dark ? "dark" : "light") \(name) over \(backdropName): \(ratio)")
            }
        }
        let onHighlight = [
            ("highlight_text", theme.highlightedCandidateTextColor),
            ("highlight_label", theme.highlightedCandidateLabelColor),
            ("highlight_comment", theme.highlightedCommentTextColor),
        ]
        for (name, color) in onHighlight {
            let ratio = try RGB(color).contrast(with: highlight)
            #expect(ratio >= 4.5, "\(id) \(dark ? "dark" : "light") \(name): \(ratio)")
        }
    }

    /// The theme's own fonts are used, whatever fonts Squirrel's style names.
    @Test(arguments: themes)
    func fontsAreTheThemesOwn(_ id: String) {
        let theme = Self.theme(id, dark: false, style: [
            "font_face": "Menlo", "label_font_face": "Menlo", "comment_font_face": "Menlo",
        ])
        #expect(theme.font.fontName == "PingFangSC-Regular")
        #expect(theme.commentFont.fontName == "PingFangSC-Regular")
        #expect(theme.preeditFont.fontName == "PingFangSC-Regular")
        // Every digit is equally wide, so candidates line up in a list.
        #expect(theme.labelFont.fontName == "HelveticaNeue")
        let widths = Set((0...9).map { ("\($0)" as NSString).size(withAttributes: [.font: theme.labelFont]).width })
        #expect(widths.count == 1)
    }

    /// The highlight keeps the same distance from the window's edge all
    /// round, with corners that follow the window's.
    @MainActor
    @Test(arguments: themes, [false, true])
    func highlightIsInset(_ id: String, linear: Bool) throws {
        let theme = Self.theme(id, dark: false, style: ["candidate_list_layout": linear ? "linear" : "stacked"])
        let content = PanelContent(
            CandidateSnapshot(
                entries: [CandidateSnapshot.Entry(label: "1", text: "中文", comment: nil)],
                highlightedIndex: 0, pageNumber: 0, isLastPage: true, preedit: nil
            ),
            statusMessage: nil
        )
        let image = try #require(PanelRenderer.render(content, theme: theme, appearance: Fixtures.light))
        let highlight = try RGB(try #require(theme.highlightedBackColor))
        func isHighlight(x: Int, y: Int) -> Bool {
            let pixel = Snapshot.pixel(of: image, x: CGFloat(x) / 2, y: CGFloat(y) / 2)
            return zip(pixel, [highlight.red, highlight.green, highlight.blue]).allSatisfy { abs(Double($0) / 255 - $1) < 0.02 }
        }
        let (width, height) = (image.width, image.height)
        let insets = [
            (0..<width).first { isHighlight(x: $0, y: height / 2) },
            (0..<width).first { isHighlight(x: width - 1 - $0, y: height / 2) },
            (0..<height).first { isHighlight(x: width / 2, y: $0) },
            (0..<height).first { isHighlight(x: width / 2, y: height - 1 - $0) },
        ]
        // 2 points, plus what rounding the window up to whole pixels adds.
        #expect(insets.allSatisfy { (4...5).contains($0 ?? 0) }, "\(insets) pixels at 2×")
    }

    private static func theme(_ id: String, dark: Bool, style: [String: String] = [:]) -> PanelTheme {
        let squirrel: ConfigNode = .map(["style": .map(style.mapValues(ConfigNode.scalar))])
        let theme = Appearance(squirrel: squirrel, scribe: SnapshotCases.scribeConfig(choosing: id)).theme(isDark: dark)
        return PanelTheme(theme, palette: dark ? Fixtures.darkPalette : Fixtures.lightPalette)
    }

    /// nil is the solid case: the background without its transparency.
    private static let backdrops: [(String, RGB?)] = [
        ("itself", nil),
        ("white", RGB(red: 1, green: 1, blue: 1)),
        ("black", RGB(red: 0, green: 0, blue: 0)),
        ("grey", RGB(red: 0.5, green: 0.5, blue: 0.5)),
        ("red", RGB(red: 1, green: 0, blue: 0)),
        ("green", RGB(red: 0, green: 1, blue: 0)),
        ("blue", RGB(red: 0, green: 0, blue: 1)),
        ("yellow", RGB(red: 1, green: 1, blue: 0)),
    ]
}

/// An sRGB colour, with the contrast ratio of WCAG 2.
private struct RGB {
    var red, green, blue: Double
    var alpha: Double = 1

    init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }

    init(_ color: NSColor) throws {
        let color = try #require(color.usingColorSpace(.sRGB))
        self.init(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alphaComponent)
    }

    /// This colour drawn over an opaque one, blended as Core Graphics does,
    /// or without its transparency when there is nothing below.
    func over(_ backdrop: RGB?) -> RGB {
        guard let backdrop else { return RGB(red: red, green: green, blue: blue) }
        func blend(_ top: Double, _ bottom: Double) -> Double { top * alpha + bottom * (1 - alpha) }
        return RGB(red: blend(red, backdrop.red), green: blend(green, backdrop.green), blue: blend(blue, backdrop.blue))
    }

    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: RGB) -> Double {
        let (first, second) = (luminance, other.luminance)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
}
