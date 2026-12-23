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
        guard let old = pinnedHeight, old != height, let scrollView else { return }
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: max(0, clip.bounds.origin.y + height - old)))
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

/// Inside the settings that scroll: finds their scroll view.
struct PinnedScroll: NSViewRepresentable {
    var layout: PinnedLayout

    final class Finder: NSView {
        var layout: PinnedLayout?
        override func viewDidMoveToWindow() { layout?.scrollView = enclosingScrollView }
    }

    func makeNSView(context: Context) -> Finder {
        let view = Finder()
        view.layout = layout
        return view
    }
    func updateNSView(_ view: Finder, context: Context) {}
}
