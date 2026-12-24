import AppKit
import SwiftUI
import Testing

@MainActor struct SettingsStyleTests {
    /// WCAG's contrast of `text` drawn on `background`, which may both let
    /// through what is below.
    private func contrast(_ text: NSColor, on layers: [NSColor], _ appearance: NSAppearance.Name) -> Double {
        var result = 0.0
        NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
            func components(_ color: NSColor) -> [Double] {
                let color = color.usingColorSpace(.sRGB)!
                return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map(Double.init)
            }
            func over(_ top: [Double], _ bottom: [Double]) -> [Double] {
                (0..<3).map { top[$0] * top[3] + bottom[$0] * (1 - top[3]) } + [1]
            }
            func luminance(_ color: [Double]) -> Double {
                let linear = color.prefix(3).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
                return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
            }
            let background = layers.reduce([0, 0, 0, 1]) { over(components($1), $0) }
            let (a, b) = (luminance(over(components(text), background)), luminance(background))
            result = (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        return result
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func everyTextIsEasyToRead(_ appearance: NSAppearance.Name) {
        typealias Palette = SettingsStyle.Palette
        let box = NSColor.labelColor.withAlphaComponent(0.08)
        let selection = Palette.accent.withAlphaComponent(0.085)
        for (name, text, layers) in [
            ("quiet text on a card", Palette.secondary, [Palette.card]),
            ("quiet text on the canvas", Palette.secondary, [Palette.canvas]),
            ("a badge", Palette.secondary, [Palette.card, box]),
            ("the selected page", Palette.accent, [Palette.canvas, selection]),
            ("the prominent button", .white, [Palette.fill]),
            ("the selected segment", .white, [Palette.segment]),
        ] {
            #expect(contrast(text, on: layers, appearance) >= 4.5, "\(name)")
        }
    }

    /// Cards, preview and header share one column, and its width is not the
    /// scrolling part's.
    @Test func theColumnFollowsThePage() {
        func column(_ width: CGFloat) -> [CGFloat] {
            let column = SettingsColumn(page: CGSize(width: width, height: 620))
            return [column.leading, column.width]
        }
        #expect(column(661) == [28, 605])
        #expect(column(956) == [28, 900])
        #expect(column(1251) == [175, 900])
        #expect(column(20) == [10, 0])
    }
}
