import AppKit
import ScribeConfig
import ScribeCore

/// What the user does with the mouse in the candidate window.
@MainActor
public protocol CandidatePanelDelegate: AnyObject {
    /// A click on a candidate of the current page: pressed and released on
    /// the same one.
    func candidatePanel(_ panel: CandidatePanel, didSelectCandidateAt index: Int)
    /// A click on a paging arrow, a scroll, or a horizontal swipe.
    func candidatePanel(_ panel: CandidatePanel, didRequestPage direction: PageDirection)
    /// A click on the preedit before or after the caret: one step that way.
    func candidatePanel(_ panel: CandidatePanel, didRequestCaretMove direction: CaretMove)
}

/// The candidate window, drawn and placed like Squirrel's. Holds no input
/// state: it shows what it is given next to the caret, without taking focus
/// from the client, and reports clicks and scrolls to its delegate.
@MainActor
public final class CandidatePanel {
    public weak var delegate: (any CandidatePanelDelegate)?
    /// The themes to draw with; dark mode uses the dark one when there is
    /// one.
    public var appearance = Appearance(light: Theme(), dark: nil) {
        didSet { if appearance != oldValue { CandidatePreview.prepareFonts(of: appearance) } }
    }
    public private(set) var isVisible = false

    /// How long a short status message stays up, such as a mode or a schema.
    var statusDuration: Duration = .seconds(1.2)
    /// The system colours for an appearance; tests pass fixed ones.
    var palette: (NSAppearance) -> SystemPalette = { SystemPalette(resolvingIn: $0) }
    /// The system's light or dark appearance; tests pass a fixed one.
    var systemAppearance: () -> NSAppearance = { NSApplication.shared.effectiveAppearance }
    /// The frame of the screen a caret point is on; tests pass a fixed one.
    var screenFrame: (NSPoint) -> NSRect = { CandidatePanel.screenFrame(containing: $0) }
    /// Where the panel last went, before AppKit rounds the window frame.
    private(set) var placement: PanelPlacement.Placement?

    private lazy var window = makeWindow()
    private let panelView: PanelView
    private let backdrop = PanelBackground.makeView()
    private let backdropMask = CAShapeLayer()

    private var content = PanelContent(nil)
    private var caretRect = NSRect.zero
    /// The row Rime highlights, which is the one Space commits.
    private var highlightedIndex = 0
    /// The row drawn highlighted, which follows the mouse.
    private(set) var displayedIndex = 0
    /// What the mouse went down on, until it is let go or leaves the window.
    private var pressed: Target?
    private var memorizedLength: CGFloat = 0
    /// Where the window stays while one word is typed.
    private var hold: PanelPlacement.Hold?
    private var scrollPager = ScrollPager()
    private var statusTask: Task<Void, Never>?

    public convenience init() {
        self.init(panelView: PanelView())
    }

    init(panelView: PanelView) {
        self.panelView = panelView
    }

    /// Allocate the hidden window when the input method starts, so its first
    /// key does not have to create an AppKit window and backing layers, and
    /// find out what fonts are installed.
    public func prepare() {
        CandidatePreview.prepareFonts()
        _ = window
    }

    /// Shows `snapshot` next to the caret. `caretRect` is in screen
    /// coordinates, as InputMethodKit reports it. With nothing to show the
    /// window hides, unless a status message is still up.
    public func show(_ snapshot: CandidateSnapshot, near caretRect: NSRect) {
        let content = PanelContent(snapshot)
        let drawingTheme = currentTheme()
        guard let text = PanelText(content, theme: drawingTheme.theme) else {
            if statusTask == nil {
                hide()
            }
            return
        }
        cancelStatus()
        self.content = content
        self.caretRect = caretRect
        highlightedIndex = snapshot.highlightedIndex
        display(text, highlighting: highlightedIndex, drawingTheme: drawingTheme)
    }

    /// Shows `message` alone, such as a new input mode, for a moment.
    ///
    /// Nothing happens while the window shows candidates or input: librime
    /// announces a mode change after the key's own update, and the message
    /// would replace the composition and then hide the window in the middle
    /// of it. Squirrel drops the message then too.
    public func showStatus(_ message: String, near caretRect: NSRect) {
        guard !message.isEmpty, !(isVisible && content.snapshot != nil) else { return }
        cancelStatus()
        content = PanelContent(nil, statusMessage: message)
        self.caretRect = caretRect
        highlightedIndex = -1
        display(highlighting: -1)
        // The size of a message says nothing about where candidates should go.
        hold = nil
        let duration = duration(ofStatus: message)
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.statusTask = nil
            self?.hide()
        }
    }

    /// A sentence, such as one about a broken file, takes time to read.
    func duration(ofStatus message: String) -> Duration {
        min(statusDuration + .milliseconds(100) * max(0, message.count - 10), .seconds(6))
    }

    public func hide() {
        cancelStatus()
        if isVisible {
            window.orderOut(nil)
        }
        isVisible = false
        memorizedLength = 0
        hold = nil
        pressed = nil
        highlightedIndex = 0
        displayedIndex = 0
    }

    private func cancelStatus() {
        statusTask?.cancel()
        statusTask = nil
    }

    // MARK: Showing

    private typealias DrawingTheme = (theme: PanelTheme, appearance: NSAppearance)

    /// The theme for the current system appearance, and the appearance the
    /// window draws in.
    private func currentTheme() -> DrawingTheme {
        let system = systemAppearance()
        let isDark = system.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let windowAppearance = appearance.forcesLightAppearance ? NSAppearance(named: .aqua)! : system
        return (PanelTheme(appearance.theme(isDark: isDark), palette: palette(windowAppearance)), windowAppearance)
    }

    /// Lays out, places and shows the window, with row `index` highlighted.
    private func display(highlighting index: Int) {
        let drawingTheme = currentTheme()
        var content = content
        content.snapshot?.highlightedIndex = index
        guard let text = PanelText(content, theme: drawingTheme.theme) else {
            hide()
            return
        }
        display(text, highlighting: index, drawingTheme: drawingTheme)
    }

    private func display(_ text: PanelText, highlighting index: Int, drawingTheme: DrawingTheme) {
        let (theme, windowAppearance) = drawingTheme
        displayedIndex = index

        let screen = screenFrame(caretRect.origin)
        let sizing = panelView.update(text, theme: theme, screen: screen)
        let placement = PanelPlacement.place(PanelPlacement.Input(
            caret: caretRect,
            screen: screen,
            size: sizing.size,
            contentRect: sizing.contentRect,
            isOversized: sizing.isOversized,
            preeditHeight: sizing.preeditHeight,
            vertical: theme.vertical,
            memorizeSize: theme.memorizeSize,
            edgeInset: theme.edgeInset,
            pagingOffset: theme.pagingOffset,
            memorizedLength: memorizedLength,
            hold: hold
        ))
        memorizedLength = placement.memorizedLength
        hold = placement.hold
        self.placement = placement

        window.appearance = windowAppearance
        window.setFrame(placement.frame, display: false)
        // The content view draws at the natural size and scales to the
        // window, which is smaller only for oversized panels.
        let contentView = window.contentView!
        contentView.frame = NSRect(origin: .zero, size: placement.frame.size)
        contentView.bounds = NSRect(origin: .zero, size: placement.size)
        if theme.vertical {
            contentView.boundsRotation = -90
            contentView.setBoundsOrigin(NSPoint(x: 0, y: placement.size.width))
        } else {
            contentView.boundsRotation = 0
            contentView.setBoundsOrigin(.zero)
        }
        // Read back after rotating: AppKit swaps the bounds in vertical mode.
        let viewFrame = contentView.bounds
        panelView.frame = viewFrame

        if theme.translucency {
            var backdropFrame = viewFrame
            backdropFrame.size.width += theme.pagingOffset
            backdrop.frame = backdropFrame
            backdrop.appearance = systemAppearance()
            backdropMask.path = panelView.outline()
            backdrop.isHidden = false
        } else {
            backdrop.isHidden = true
        }

        window.alphaValue = theme.alpha
        window.displayIfNeeded()
        // displayIfNeeded does not draw a hidden, layer-backed view. Paint
        // the first frame before ordering the window in, rather than leaving
        // it to a later run-loop turn after the synchronous IMK key callback.
        let firstFrame = !isVisible
        if firstFrame {
            panelView.display()
        }
        window.invalidateShadow()
        window.orderFront(nil)
        if firstFrame {
            CATransaction.flush()
        }
        isVisible = true
    }

    /// The screen under `point`, else the main screen, as Squirrel picks it.
    static func screenFrame(containing point: NSPoint) -> NSRect {
        NSScreen.screens.first { $0.frame.contains(point) }?.frame
            ?? NSScreen.main?.frame
            ?? PanelRenderer.referenceScreen
    }

    private func makeWindow() -> PanelWindow {
        let window = PanelWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.level = NSWindow.Level(Int(CGShieldingWindowLevel()))
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        // Candidates must appear fully visible with the first key, without
        // AppKit choosing a utility-window transition for this panel.
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.eventHandler = { [weak self] event in self?.handle(event) }

        let contentView = NSView()
        contentView.wantsLayer = true
        backdrop.wantsLayer = true
        backdrop.layer?.mask = backdropMask
        backdrop.isHidden = true
        contentView.addSubview(backdrop)
        contentView.addSubview(panelView)
        panelView.addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: panelView
        ))
        window.contentView = contentView
        return window
    }

    // MARK: Mouse

    /// AppKit still delivers mouse events, mouseExited among them, to a
    /// window just ordered out with the pointer in it. They must neither
    /// bring it back nor reach the delegate.
    private func handle(_ event: NSEvent) {
        guard isVisible else { return }
        let point = { [panelView] in panelView.convert(event.locationInWindow, from: nil) }
        switch event.type {
        case .leftMouseDown:
            mouseDown(at: point())
        case .leftMouseUp:
            mouseUp(at: point())
        case .mouseEntered:
            window.acceptsMouseMovedEvents = true
        case .mouseExited:
            window.acceptsMouseMovedEvents = false
            mouseExited()
        case .mouseMoved:
            mouseMoved(to: point())
        case .scrollWheel:
            if let direction = scrollPager.page(for: ScrollPager.Event(event), vertical: panelView.theme?.vertical ?? false) {
                delegate?.candidatePanel(self, didRequestPage: direction)
            }
        default:
            break
        }
    }

    /// Something in the window that answers a click.
    private enum Target: Equatable {
        /// With what it said, since a key typed before the button is let go
        /// may put another candidate in its place.
        case candidate(Int, CandidateSnapshot.Entry)
        case page(PageDirection)
        case caret(CaretMove)
    }

    private func target(at point: CGPoint) -> Target? {
        let hit = panelView.hit(at: point)
        if let page = hit.page {
            return .page(page)
        }
        guard let snapshot = content.snapshot else { return nil }
        if let index = hit.preeditIndex, let preedit = snapshot.preedit, index != preedit.caret {
            return .caret(index < preedit.caret ? .towardStart : .towardEnd)
        }
        if let index = hit.candidate, snapshot.entries.indices.contains(index) {
            return .candidate(index, snapshot.entries[index])
        }
        return nil
    }

    func mouseDown(at point: CGPoint) {
        guard isVisible else { return }
        pressed = target(at: point)
    }

    /// A click counts when it was pressed and let go on the same thing.
    /// Anything else leaves the window as if the mouse had only moved there.
    func mouseUp(at point: CGPoint) {
        guard isVisible else { return }
        defer { pressed = nil }
        guard let pressed, pressed == target(at: point) else {
            mouseMoved(to: point)
            return
        }
        switch pressed {
        case let .candidate(index, _):
            delegate?.candidatePanel(self, didSelectCandidateAt: index)
        case let .page(direction):
            delegate?.candidatePanel(self, didRequestPage: direction)
        case let .caret(direction):
            delegate?.candidatePanel(self, didRequestCaretMove: direction)
        }
    }

    /// Highlights the candidate under the mouse, only in the window. Beside
    /// the candidates, where a click selects none, Rime's row is back.
    func mouseMoved(to point: CGPoint) {
        guard isVisible else { return }
        if case let .candidate(index, _) = target(at: point) {
            highlight(index)
        } else {
            highlight(highlightedIndex)
        }
    }

    /// Leaving the window gives up a press. The highlight is back on Rime's
    /// row, and AppKit does not report the pointer coming back with the button
    /// down, so letting go there would select what is not highlighted.
    func mouseExited() {
        guard isVisible else { return }
        pressed = nil
        highlight(highlightedIndex)
    }

    private func highlight(_ index: Int) {
        if index != displayedIndex {
            display(highlighting: index)
        }
    }

    /// The panel view, for tests.
    var view: PanelView {
        panelView
    }

    /// The window frame, for tests.
    var frame: NSRect {
        window.frame
    }

    /// The appearance the window draws in, for tests.
    var windowAppearance: NSAppearance? {
        window.appearance
    }

    /// The window's content view, for tests.
    var contentView: NSView? {
        window.contentView
    }

    /// The scale of the window's screen, for tests.
    var backingScale: CGFloat {
        window.backingScaleFactor
    }
}

/// A panel that never becomes key and hands mouse events to the candidate
/// panel before the usual handling.
private final class PanelWindow: NSPanel {
    var eventHandler: ((NSEvent) -> Void)?

    override var canBecomeKey: Bool {
        false
    }

    override func sendEvent(_ event: NSEvent) {
        eventHandler?(event)
        super.sendEvent(event)
    }
}
