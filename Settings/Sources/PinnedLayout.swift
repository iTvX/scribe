import AppKit
import SwiftUI

/// Keeps the settings where they are on screen while what is pinned above them
/// grows or shrinks, as it does when an edit makes the candidate window bigger.
@MainActor
final class PinnedLayout {
    enum Part { case stage, notice }

    weak var scrollView: NSScrollView?
    private var heights: [Part: CGFloat] = [:]
    private var pinnedHeight: CGFloat?

    /// The height a part gets. It grows at once. It shrinks only while the
    /// pointer is elsewhere: scrolled to the top, the settings have to follow.
    func height(_ part: Part, wanted: CGFloat, isHeld: Bool) -> CGFloat {
        let height = isHeld ? max(wanted, heights[part] ?? 0) : wanted
        heights[part] = height
        return height
    }

    /// Scrolls by as much as the visible part of the settings lost or won.
    fileprivate func setPinnedHeight(_ height: CGFloat) {
        defer { pinnedHeight = height }
        if let old = pinnedHeight, old != height { scroll(by: height - old) }
    }

    fileprivate func scroll(by distance: CGFloat) {
        guard let scrollView else { return }
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: max(0, clip.bounds.origin.y + distance)))
        scrollView.reflectScrolledClipView(clip)
    }
}

/// Tells the layout how high the pinned part is, before the new height shows.
struct PinnedHeight: NSViewRepresentable {
    var height: CGFloat
    var layout: PinnedLayout

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { layout.setPinnedHeight(height) }
}

/// Behind the gallery, the first thing that scrolls: finds the scroll view,
/// and keeps the rows below where they are when an edit there gives the
/// gallery one more row of tiles, or one less.
struct PinnedScroll: View {
    var model: LooksModel
    var layout: PinnedLayout

    var body: some View { Representable(edits: model.rowEdits, layout: layout) }

    private struct Representable: NSViewRepresentable {
        var edits: Int
        var layout: PinnedLayout

        func makeNSView(context: Context) -> Finder {
            let view = Finder()
            view.layout = layout
            view.edits = edits
            return view
        }

        func updateNSView(_ view: Finder, context: Context) {
            guard view.edits != edits else { return }
            view.edits = edits
            view.isAfterEdit = true
            // The new height comes with this update. A later one has another
            // reason, such as 显示全部 or a wider window.
            Task { view.isAfterEdit = false }
        }
    }

    private final class Finder: NSView {
        var layout: PinnedLayout?
        var edits = 0
        var isAfterEdit = false

        override func viewDidMoveToWindow() { layout?.scrollView = enclosingScrollView }

        override func setFrameSize(_ size: NSSize) {
            let change = size.height - frame.height
            super.setFrameSize(size)
            if isAfterEdit, change != 0 { layout?.scroll(by: change) }
        }
    }
}
