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

    /// The window as it announces something for a moment, such as 中文 after
    /// the input mode changed.
    public static func render(status: String, theme: Theme, isDark: Bool, scale: CGFloat = 2) -> NSImage? {
        render(PanelContent(nil, statusMessage: status), theme: theme, isDark: isDark, scale: scale)
    }

    /// Whether the window finds a font for one name of `font_face`. A name it
    /// does not find is passed over; with none found it uses the system's font.
    public nonisolated static func findsFont(_ face: FontFace) -> Bool {
        PanelTheme.font(ThemeFont(faces: [face])) != nil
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
