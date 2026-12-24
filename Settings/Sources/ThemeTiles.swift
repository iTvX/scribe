import Foundation
import ScribeConfig

/// One choice in the gallery of themes.
struct ThemeTile: Identifiable, Equatable {
    /// 跟随浅色主题, which is not a theme.
    static let followID = ""

    /// The theme's ID, or `followID`.
    var id: String
    /// Short, and different from every other tile's.
    var name: String
    /// The full name and the author.
    var help: String
    /// Whether it is the user's own copy of a theme.
    var isCopy = false
}

/// Which themes the gallery shows, in which order and under which names.
enum ThemeTiles {
    static let minimumWidth: CGFloat = 116
    static let spacing: CGFloat = 12
    /// How many rows it shows until 显示全部 is clicked.
    static let collapsedRows = 2
    /// Scribe's own themes, the plainest last.
    private static let scribeThemes = ["scribe_vermilion", "scribe_pale", "scribe_blue"]

    /// The user's copies and own themes come first, then 系统, Scribe's themes
    /// and Squirrel's presets; in dark mode 跟随浅色主题 is before them all.
    /// `missing` is the selected theme if it does not exist: it is listed too,
    /// so it can be chosen again after another one was tried.
    static func all(_ themes: [ThemeInfo], shipped: Set<String>, isDark: Bool, missing: String? = nil) -> [ThemeTile] {
        func rank(_ theme: ThemeInfo) -> Int {
            if case .native = theme.origin { return 3 }
            if theme.isCopy { return 1 }
            if !shipped.contains(theme.id) { return 2 }
            return scribeThemes.firstIndex(of: theme.id).map { 4 + $0 } ?? 10
        }
        let ordered = themes.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        let names = names(of: ordered)
        var tiles = ordered.map { theme in
            ThemeTile(id: theme.id, name: names[theme.id] ?? theme.id, help: help(for: theme), isCopy: theme.isCopy)
        }
        if let missing, !themes.contains(where: { $0.id == missing }) {
            tiles.insert(ThemeTile(id: missing, name: missing, help: "没有这个主题：\(missing)"), at: 0)
        }
        if isDark {
            tiles.insert(ThemeTile(id: ThemeTile.followID, name: "跟随浅色主题", help: "深色模式下也用浅色模式的主题；它自带深色配色时用那一套"), at: 0)
        }
        return tiles
    }

    static func columns(in width: CGFloat) -> Int {
        max(1, Int((width + spacing) / (minimumWidth + spacing)))
    }

    /// The tiles of the first rows, with the selected one among them. Not
    /// worked out again when another tile is clicked, so none moves then.
    static func collapsed(_ tiles: [ThemeTile], selected: String, columns: Int) -> Set<String> {
        var ids = tiles.prefix(columns * collapsedRows).map(\.id)
        if !ids.contains(selected), tiles.contains(where: { $0.id == selected }) {
            ids[ids.count - 1] = selected
        }
        return Set(ids)
    }

    // MARK: - Names

    /// 系统 for native; otherwise the Chinese part of the name, with as much
    /// of the rest as tells it from another theme's.
    static func names(of themes: [ThemeInfo]) -> [String: String] {
        let parts = themes.map(NameParts.init)
        var names = parts.map { $0.short(adding: "") }
        // A copy says which one of them it is of, as they do.
        for group in Dictionary(grouping: parts.indices, by: { parts[$0].chinese }).values where group.count > 1 {
            // 純粹的形式 and 純粹的形式 Custom, not all of Purity of Form Custom.
            let rests = group.map { parts[$0].rest.split(separator: " ") }
            let shared = rests.dropFirst().reduce(rests[0]) { common, words in
                Array(zip(common, words).prefix { $0 == $1 }.map(\.0))
            }.count
            for (index, rest) in zip(group, rests) {
                names[index] = parts[index].short(adding: rest.dropFirst(shared).joined(separator: " "))
            }
        }
        for group in Dictionary(grouping: names.indices, by: { names[$0] }).values where group.count > 1 {
            for index in group where themes[index].id != names[index] { names[index] += " · \(themes[index].id)" }
        }
        return Dictionary(zip(themes.map(\.id), names)) { first, _ in first }
    }

    /// 純粹的形式／Purity of Form Custom（自定义 2） in its three parts.
    private struct NameParts {
        var chinese: String
        var rest: String
        var copyMark: String

        init(_ theme: ThemeInfo) {
            if case .native = theme.origin {
                (chinese, rest, copyMark) = ("系统", "", "")
                return
            }
            var name = theme.name ?? ""
            if name.isEmpty { name = theme.id }
            copyMark = ""
            if theme.isCopy, let mark = name.firstMatch(of: /（自定义( \d+)?）$/) {
                copyMark = String(mark.output.0)
                name.removeSubrange(mark.range)
            }
            let split = name.split(separator: "／", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            chinese = split.first ?? name
            rest = split.count > 1 ? split[1] : ""
        }

        func short(adding words: String) -> String {
            chinese + (words.isEmpty ? "" : " \(words)") + copyMark
        }
    }

    private static func help(for theme: ThemeInfo) -> String {
        if case .native = theme.origin { return "系统的颜色，随浅色和深色模式变化" }
        let name = theme.name.flatMap { $0.isEmpty ? nil : $0 } ?? theme.id
        return [name, theme.author.flatMap { $0.isEmpty ? nil : "作者：\($0)" }].compactMap(\.self).joined(separator: "\n")
    }
}
