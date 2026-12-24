import CoreGraphics

/// How big the panel is and where it goes, following Squirrel's
/// `SquirrelPanel.show()`. Screen coordinates are AppKit's: y grows upwards.
enum PanelPlacement {
    /// Space between the caret and the panel.
    static let caretGap: CGFloat = 5
    /// How far left of the caret a held panel may end.
    static let reach: CGFloat = 100

    /// The longest line the text may have on `screen`: a third of the screen
    /// width (a quarter of its height in vertical mode), more for larger
    /// fonts.
    static func maxTextWidth(fontSize: CGFloat, vertical: Bool, edgeInset: CGSize, screen: CGRect) -> CGFloat {
        let ratio = min(1, 1 / (vertical ? 4 : 3) + fontSize / 12 / 12)
        if vertical {
            return screen.height * ratio - edgeInset.height * 2
        } else {
            return screen.width * ratio - edgeInset.width * 2
        }
    }

    /// The panel size around `contentRect` in screen orientation: in
    /// vertical mode lines run down the screen.
    static func naturalSize(contentRect: CGRect, edgeInset: CGSize, pagingOffset: CGFloat, vertical: Bool) -> CGSize {
        if vertical {
            CGSize(
                width: contentRect.height + edgeInset.height * 2,
                height: contentRect.width + edgeInset.width * 2 + pagingOffset
            )
        } else {
            CGSize(
                width: contentRect.width + edgeInset.width * 2 + pagingOffset,
                height: contentRect.height + edgeInset.height * 2
            )
        }
    }

    /// Whether a panel of `size` needs scaling down to fit `screen`.
    static func isOversized(_ size: CGSize, screen: CGRect) -> Bool {
        size.width > screen.width * 0.95 || size.height > screen.height * 0.95
    }

    /// For an oversized panel, the line length that gives the text the
    /// screen's proportions, so it scales down as little as possible.
    static func oversizedTextWidth(contentRect: CGRect, vertical: Bool, screen: CGRect) -> CGFloat {
        let area = contentRect.width * contentRect.height
        let screenRatio = (screen.width * 0.95) / (screen.height * 0.95)
        return vertical ? (area / screenRatio).squareRoot() : (area * screenRatio).squareRoot()
    }

    /// The factor that fits an oversized panel into 95% of `screen`.
    static func oversizedScale(_ size: CGSize, screen: CGRect) -> CGFloat {
        min(screen.width * 0.95 / size.width, screen.height * 0.95 / size.height)
    }

    struct Input {
        /// The caret, in screen coordinates.
        var caret: CGRect
        var screen: CGRect
        /// From `naturalSize`.
        var size: CGSize
        var contentRect: CGRect
        var isOversized: Bool
        /// The height of the preedit text, which a vertical panel keeps
        /// clear of the caret; nil without a preedit.
        var preeditHeight: CGFloat?
        var vertical: Bool
        var memorizeSize: Bool
        var edgeInset: CGSize
        var pagingOffset: CGFloat
        /// The longest line seen while this panel stays up (Squirrel's
        /// `maxHeight`); 0 at first.
        var memorizedLength: CGFloat = 0
        /// From the last placement; nil at first.
        var hold: Hold?
    }

    struct Placement: Equatable {
        /// The window frame.
        var frame: CGRect
        /// The panel size before any scaling, in screen orientation; longer
        /// than `Input.size` when a vertical panel keeps its longest length.
        var size: CGSize
        var memorizedLength: CGFloat
        /// For the next placement; nil where nothing is held.
        var hold: Hold?
    }

    /// What `memorize_size` keeps of a panel of horizontal text, so that it
    /// stays put near the right and the bottom edge of the screen while one
    /// word is typed. Squirrel places it afresh with every key, so candidate 1
    /// moves with the width, and the panel jumps over the line with its number
    /// of rows.
    struct Hold: Equatable {
        /// The caret and the screen this is for.
        var caret: CGRect
        var screen: CGRect
        /// The leftmost x the right edge has pushed the panel to, unless the
        /// panel would then end too far from the caret.
        var x = CGFloat.infinity
        /// The panel went above the caret, for want of room below.
        var isAbove = false

        /// Whether the word is still where it was. Only the caret's left edge
        /// and its line tell: some apps report the box of the first character
        /// and some of all of them, so its width and height change with what
        /// is typed, and browsers round it to whole points. After a commit the
        /// rest of the input starts further along the line or on another one,
        /// and the panel has to follow.
        func applies(to caret: CGRect, on screen: CGRect) -> Bool {
            let noise: CGFloat = 1
            return screen == self.screen
                && abs(caret.minX - self.caret.minX) <= noise
                && abs(caret.midY - self.caret.midY) <= max(caret.height, self.caret.height) / 2 + noise
        }
    }

    /// Where the panel goes: below the caret, or for vertical text left of
    /// it, flipped and pushed back inside the screen as needed, and then held
    /// there.
    static func place(_ input: Input) -> Placement {
        let screen = input.screen
        // An app can answer NaN, and AppKit raises an exception for such a
        // window frame. Zero is what apps that do not know answer.
        let isNaN = [input.caret.minX, input.caret.minY, input.caret.maxY].contains(where: \.isNaN)
        let caret = isNaN ? .zero : input.caret
        var size = input.size
        if input.isOversized {
            let scale = oversizedScale(size, screen: screen)
            let scaled = CGSize(width: size.width * scale, height: size.height * scale)
            let origin = CGPoint(x: screen.minX + (screen.width - scaled.width) / 2, y: screen.minY + (screen.height - scaled.height) / 2)
            return Placement(frame: CGRect(origin: origin, size: scaled), size: size, memorizedLength: 0)
        }

        var memorizedLength = input.memorizedLength
        var contentRect = input.contentRect
        // How far up its screen the caret is. Squirrel divides by the height
        // alone, which picks the wrong side on a screen not at y = 0.
        let caretHeightOnScreen = (caret.midY - screen.minY) / screen.height
        // Squirrel's condition, operator precedence included: the second
        // half applies even without memorize_size.
        if input.memorizeSize && (input.vertical && caretHeightOnScreen < 0.5)
            || (input.vertical && caret.minX + max(contentRect.width, memorizedLength) + input.edgeInset.width * 2 > screen.maxX) {
            if contentRect.width >= memorizedLength {
                memorizedLength = contentRect.width
            } else {
                contentRect.size.width = memorizedLength
                if input.vertical {
                    size.height = contentRect.width + input.edgeInset.width * 2 + input.pagingOffset
                } else {
                    size.width = contentRect.width + input.edgeInset.width * 2 + input.pagingOffset
                }
            }
        }

        var frame = CGRect(origin: .zero, size: size)
        var hold: Hold?
        if input.vertical {
            // Stay on one side of the caret so the panel does not jump.
            if caretHeightOnScreen >= 0.5 {
                frame.origin.y = caret.minY - caretGap - frame.height + input.pagingOffset
            } else {
                frame.origin.y = caret.maxY + caretGap
            }
            frame.origin.x = caret.minX - frame.width - caretGap
            if let preeditHeight = input.preeditHeight {
                frame.origin.x += preeditHeight + input.edgeInset.width
            }
        } else {
            frame.origin = CGPoint(x: caret.minX - input.pagingOffset, y: caret.minY - caretGap - frame.height)
            if input.memorizeSize {
                hold = if let last = input.hold, last.applies(to: caret, on: screen) { last } else { Hold(caret: caret, screen: screen) }
            }
        }
        let nextToCaret = frame.origin
        if let held = hold, min(caret.minX, screen.maxX) - (held.x + frame.width) > reach {
            // As after deleting most of a long sentence.
            hold?.x = .infinity
        }
        if let hold {
            frame.origin.x = min(frame.minX, hold.x)
            if hold.isAbove && caret.maxY + caretGap + frame.height <= screen.maxY {
                frame.origin.y = caret.maxY + caretGap
            }
        }

        if frame.maxX > screen.maxX { frame.origin.x = screen.maxX - frame.width }
        if frame.minX < screen.minX { frame.origin.x = screen.minX }
        if frame.minY < screen.minY {
            frame.origin.y = input.vertical ? screen.minY : caret.maxY + caretGap
        }
        if frame.maxY > screen.maxY { frame.origin.y = screen.maxY - frame.height }
        if frame.minY < screen.minY { frame.origin.y = screen.minY }

        if frame.minX < nextToCaret.x { hold?.x = frame.minX }
        hold?.isAbove = frame.minY > nextToCaret.y
        return Placement(frame: frame, size: size, memorizedLength: memorizedLength, hold: hold)
    }
}
