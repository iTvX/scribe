import AppKit
import Observation
import ScribeConfig
import ScribeCore
import ScribeUI

/// The small candidate windows on the gallery's tiles. They are kept while the
/// app runs, so the page opens with them the next time.
@MainActor
final class ThemePictures {
    /// A picture of its own per tile, so a new one draws only its tile again.
    @MainActor @Observable
    final class Picture {
        fileprivate(set) var image: NSImage?
        /// What `image` shows.
        @ObservationIgnored fileprivate var drawn: Look?
    }

    fileprivate struct Look: Equatable {
        var theme: Theme
        var isDark: Bool
    }

    private struct Key: Hashable {
        var id: String
        var isDark: Bool
    }

    private var pictures: [Key: Picture] = [:]

    func picture(of id: String, isDark: Bool) -> Picture {
        let key = Key(id: id, isDark: isDark)
        if let picture = pictures[key] { return picture }
        let picture = Picture()
        pictures[key] = picture
        return picture
    }

    /// Draws what has changed, one picture at a time with room for other work
    /// in between. An old picture stays until its new one is there.
    func draw(_ ids: [String], isDark: Bool, look: (String) -> Appearance?) async {
        for id in ids {
            guard !Task.isCancelled else { return }
            guard let appearance = look(id) else { continue }
            let small = Look(theme: Self.small(appearance.theme(isDark: isDark)), isDark: isDark && !appearance.forcesLightAppearance)
            let picture = picture(of: id, isDark: isDark)
            guard picture.drawn != small else { continue }
            if let image = CandidatePreview.render(Self.sample, theme: small.theme, isDark: small.isDark) {
                picture.image = image
                picture.drawn = small
            }
            await Task.yield()
        }
    }

    static let sample = CandidateSnapshot(entries: [.init(label: "1", text: "你好"), .init(label: "2", text: "你")])

    /// The theme in small type and one row: its colours and shapes matter here,
    /// not the sizes and the layout, which are the same for most themes. What
    /// the user set to extremes would leave a tile with nothing to see.
    static func small(_ theme: Theme) -> Theme {
        var theme = theme
        theme.layout = .linear
        theme.orientation = .horizontal
        theme.showPaging = false
        theme.candidateFont.pointSize = 13
        theme.labelFont.pointSize = 10
        theme.commentFont.pointSize = 10
        theme.preeditFont.pointSize = 13
        theme.borderWidth = min(theme.borderWidth, 8)
        theme.borderHeight = min(theme.borderHeight, 8)
        theme.cornerRadius = min(theme.cornerRadius, 16)
        theme.hilitedCornerRadius = min(theme.hilitedCornerRadius, 16)
        theme.alpha = 1
        return theme
    }
}
