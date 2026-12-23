import AppKit
import ScribeConfig
import ScribeCore

/// A window-free preview using the candidate panel's actual text/layout and
/// drawing code. The caller supplies sample content and displays the image.
@MainActor
public enum CandidatePreview {
    public static func render(_ snapshot: CandidateSnapshot, theme: Theme, isDark: Bool, scale: CGFloat = 2) -> NSImage? {
        render(PanelContent(snapshot), theme: theme, isDark: isDark, scale: scale)
    }

    /// The size of `render`'s picture, for less than the picture costs.
    public static func size(of snapshot: CandidateSnapshot, theme: Theme, scale: CGFloat = 2) -> CGSize? {
        guard scale.isFinite, scale > 0 else { return nil }
        // No colour changes a size.
        let drawing = PanelTheme(theme, palette: SystemPalette(resolvingIn: NSAppearance(named: .aqua)!))
        return PanelRenderer.pixelSize(of: PanelContent(snapshot), theme: drawing, scale: scale)
            .map { CGSize(width: $0.width / scale, height: $0.height / scale) }
    }

    /// The window as it announces something for a moment, such as 中文 after
    /// the input mode changed.
    public static func render(status: String, theme: Theme, isDark: Bool, scale: CGFloat = 2) -> NSImage? {
        render(PanelContent(nil, statusMessage: status), theme: theme, isDark: isDark, scale: scale)
    }

    /// The PostScript name of the font that the window finds for one name of
    /// `font_face`. A name it does not find is passed over; with none found it
    /// uses the system's font.
    public nonisolated static func fontName(for face: FontFace) -> String? {
        PanelTheme.font(ThemeFont(faces: [face]))?.fontName
    }

    /// Whether the window finds a font for one name of `font_face`.
    public nonisolated static func findsFont(_ face: FontFace) -> Bool {
        fontName(for: face) != nil
    }

    /// Finds out what fonts are installed ahead of the first picture.
    public nonisolated static func prepareFonts() {
        Task.detached(priority: .userInitiated) { InstalledFontNames.shared.prepare() }
    }

    /// The same for the fonts that these themes name: one that is not
    /// installed takes longer to be sure of.
    nonisolated static func prepareFonts(of appearance: Appearance) {
        let fonts = [appearance.light, appearance.dark].compactMap(\.self)
            .flatMap { [$0.candidateFont, $0.labelFont, $0.commentFont, $0.preeditFont] }
        Task.detached(priority: .userInitiated) {
            for font in fonts { _ = PanelTheme.fonts(font.faces, find: { _ in nil }) }
        }
    }

    /// How much of the picture's leading edge, or of its top with vertical
    /// text, is the room for the paging arrows next to the window itself.
    public nonisolated static func pagingStrip(of theme: Theme) -> CGFloat {
        PanelTheme.pagingOffset(showPaging: theme.showPaging, labelPointSize: theme.labelFont.pointSize ?? NSFont.systemFontSize)
    }

    private static func render(_ content: PanelContent, theme: Theme, isDark: Bool, scale: CGFloat) -> NSImage? {
        guard scale.isFinite, scale > 0 else { return nil }
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        let drawing = PanelTheme(theme, palette: SystemPalette(resolvingIn: appearance))
        guard let image = PanelRenderer.render(content, theme: drawing, appearance: appearance, scale: scale) else {
            return nil
        }
        return NSImage(cgImage: image, size: CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }
}
