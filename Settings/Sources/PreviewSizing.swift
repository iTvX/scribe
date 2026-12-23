import CoreGraphics
import ScribeConfig

/// How big the preview's stage is and how a candidate window fits into it.
enum PreviewSizing {
    static let margin: CGFloat = 20
    /// The margin gives way before the window is drawn smaller than it is.
    static let leastMargin: CGFloat = 10
    static let shortest: CGFloat = 132
    /// Light and dark mode are next to each other from this width on.
    static let sideBySideWidth: CGFloat = 700

    static func isSideBySide(_ width: CGFloat) -> Bool { width >= sideBySideWidth }

    /// The tallest stage on a page this high: 160 in the smallest window,
    /// where the settings need the room, 200 from the usual size on.
    static func tallest(pageHeight: CGFloat) -> CGFloat {
        (160 + (pageHeight - 620) * 40 / 140).clamped(to: 160...200).rounded()
    }

    /// As high as what it shows, within these limits.
    static func height(showing contents: [CGSize], pageHeight: CGFloat) -> CGFloat {
        ((contents.map(\.height).max() ?? 0) + 2 * margin).rounded(.up).clamped(to: shortest...tallest(pageHeight: pageHeight))
    }

    /// 1, or less for what is too big for the stage even so.
    static func scale(of content: CGSize, in stage: CGSize) -> CGFloat {
        min(1, (stage.width - 2 * leastMargin) / max(1, content.width), (stage.height - 2 * leastMargin) / max(1, content.height))
    }

    /// What the corner says about a window that is not in its real size.
    static func note(scale: CGFloat) -> String? {
        scale < 0.995 ? "已缩小到 \(Int((scale * 100).rounded()))%" : nil
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// The input that the preview shows, as the app and the candidate window
/// share it out.
struct PreviewSample: Equatable {
    /// What stands in the text field after 今天; nil if the window shows it all.
    var inline: String?
    /// The code in the window.
    var preedit: String?

    init(_ theme: Theme) {
        inline = theme.inlineCandidate ? "你好" : theme.inlinePreedit ? "ni hao" : nil
        preedit = theme.inlinePreedit ? nil : "ni hao"
    }

    /// What the window says after two switches: the first has no short name of
    /// its own in the schema, the second has one, so all three ways differ.
    static func statuses(_ type: StatusMessageType) -> [String] {
        switch type {
        case .long: ["中文", "单字"]
        case .short: ["中", "单"]
        case .mix: ["中文", "单"]
        }
    }
}
