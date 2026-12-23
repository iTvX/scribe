import CoreGraphics
import ScribeConfig

/// How big the preview's stage is, and how big and where a candidate window
/// is in it.
struct PreviewSizing: Equatable {
    static let margin: CGFloat = 20
    /// The margin gives way before the window is drawn smaller than it is.
    static let leastMargin: CGFloat = 10
    static let shortest: CGFloat = 132
    /// Light and dark mode are next to each other from this width on.
    static let sideBySideWidth: CGFloat = 700
    /// A window that is this close to fitting is not blurred for the rest.
    private static let nearlyFull: CGFloat = 0.97

    // What stands in the corners of a stage, with 8 pt around it.
    /// 浅色 and 深色 to choose from, at the top.
    private static let modeSwitch = CGSize(width: 102, height: 38)
    /// The mode's name, below on the left.
    private static let modeName = CGSize(width: 42, height: 30)
    /// 已缩小到 80%, below on the right.
    private static let note = CGSize(width: 92, height: 30)

    /// Of one mode's stage.
    var width: CGFloat
    /// The tallest stage on this page: 160 in the smallest window, where the
    /// settings need the room, 200 from the usual size on.
    var tallest: CGFloat
    /// Whether both modes show, with their names, or one and the switch.
    var isSideBySide: Bool

    init(width: CGFloat, pageHeight: CGFloat) {
        isSideBySide = width >= Self.sideBySideWidth
        self.width = isSideBySide ? width / 2 : width
        tallest = (160 + (pageHeight - 620) * 40 / 140).clamped(to: 160...200).rounded()
    }

    /// As high as what it shows, within these limits.
    func height(showing contents: [CGSize]) -> CGFloat {
        let heights = contents.map { content in
            let kept = corners(beside: content.width, isScaled: false)
            return content.height + max(Self.margin, kept.top) + max(Self.margin, kept.bottom)
        }
        return (heights.max() ?? 0).rounded(.up).clamped(to: Self.shortest...tallest)
    }

    struct Placement: Equatable {
        /// 1, or less for what is too big for the stage even so.
        var scale: CGFloat
        var origin: CGPoint
    }

    func placement(of content: CGSize, height: CGFloat) -> Placement {
        var kept = (top: Self.leastMargin, bottom: Self.leastMargin)
        var scale: CGFloat = 1
        // Once more, because the note about the scale takes a corner too.
        for _ in 0..<3 {
            let room = CGSize(width: width - 2 * Self.leastMargin, height: height - kept.top - kept.bottom)
            scale = min(scale, room.width / max(1, content.width), room.height / max(1, content.height))
            let corners = corners(beside: content.width * scale, isScaled: scale < Self.nearlyFull)
            kept = (max(kept.top, corners.top), max(kept.bottom, corners.bottom))
        }
        if scale >= Self.nearlyFull { scale = 1 }
        // In the middle, or as near as the corners allow. Whole points, or the
        // drawing would be blurred.
        let free = CGSize(width: width - content.width * scale, height: height - content.height * scale)
        let y = kept.top <= free.height - kept.bottom
            ? (free.height / 2).clamped(to: kept.top...(free.height - kept.bottom))
            : (kept.top + free.height - kept.bottom) / 2
        return Placement(scale: scale, origin: CGPoint(x: (free.width / 2).rounded(.down), y: y.rounded(.down)))
    }

    /// Whether the tallest stage shows it in its real size.
    func fits(_ content: CGSize) -> Bool { placement(of: content, height: tallest).scale == 1 }

    /// What to keep free above and below something this wide in the middle.
    private func corners(beside content: CGFloat, isScaled: Bool) -> (top: CGFloat, bottom: CGFloat) {
        let side = (width - content) / 2
        let isAtBottom = isSideBySide && side < Self.modeName.width || isScaled && side < Self.note.width
        return (!isSideBySide && side < Self.modeSwitch.width ? Self.modeSwitch.height : Self.leastMargin,
                isAtBottom ? Self.modeName.height : Self.leastMargin)
    }

    /// What the corner says about a window that is not in its real size.
    static func note(scale: CGFloat) -> String? {
        scale < 1 ? "已缩小到 \(Int((scale * 100).rounded()))%" : nil
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// The input that the preview shows, as the app and the candidate window
/// share it out.
struct PreviewSample: Equatable {
    /// How many candidates there are, if the window is not too big with them.
    static let candidates = 4
    static let fewestCandidates = 2

    /// What stands in the text field after 今天; nil if the window shows it all.
    var inline: String?
    /// The code in the window, with the caret that librime puts into it there.
    var preedit: String?

    init(_ theme: Theme) {
        inline = theme.inlineCandidate ? "你好" : theme.inlinePreedit ? "ni hao" : nil
        preedit = theme.inlinePreedit ? nil : "ni hao‸"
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
