import AppKit
import SwiftUI

/// Keeps the settings where they are on screen while the notice about a copy,
/// which is pinned above them, comes and goes.
@MainActor
final class PinnedLayout {
    weak var scrollView: NSScrollView?
    private var height: CGFloat = 0
    private var scrolledHeight: CGFloat?

    /// The height the notice gets. It has it at once. It gives it back only
    /// while the pointer is elsewhere: scrolled to the top, the settings have
    /// to follow.
    func noticeHeight(wanted: CGFloat, isHeld: Bool) -> CGFloat {
        height = isHeld ? max(wanted, height) : wanted
        return height
    }

    /// Scrolls by as much as the visible part of the settings lost or won.
    fileprivate func setNoticeHeight(_ height: CGFloat) {
        defer { scrolledHeight = height }
        if let old = scrolledHeight, old != height { scroll(by: height - old) }
    }

    fileprivate func scroll(by distance: CGFloat) {
        guard let scrollView else { return }
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: max(0, clip.bounds.origin.y + distance)))
        scrollView.reflectScrolledClipView(clip)
    }
}

/// Tells the layout how high the notice is, before the new height shows.
struct NoticeHeight: NSViewRepresentable {
    var height: CGFloat
    var layout: PinnedLayout

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { layout.setNoticeHeight(height) }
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
