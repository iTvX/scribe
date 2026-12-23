import ScribeConfig
import SwiftUI

/// 主题: every theme as a small candidate window, for light or for dark mode.
struct ThemeSection: View {
    var model: LooksModel
    /// Whether a theme is chosen for dark mode.
    @Binding var isDark: Bool
    @State private var showsAll = false
    /// The tiles shown while collapsed, kept so that none moves when one is
    /// clicked; nil before they are worked out.
    @State private var collapsed: Collapsed?
    @State private var deleting: ThemeInfo?
    @Environment(\.settingsColumn) private var column

    private struct Collapsed: Equatable {
        var ids: Set<String>
        var key: Key

        /// What they are worked out again for.
        struct Key: Equatable {
            var isDark: Bool
            var columns: Int
            var all: [String]
        }
    }

    var body: some View {
        let path = isDark ? LooksModel.darkThemePath : LooksModel.themePath
        let row = model.row(path)
        let selected = row.value
        let tiles = ThemeTiles.all(model.themes, shipped: model.settings?.shippedThemeIDs ?? [], isDark: isDark, missing: model.missingThemes[isDark])
        let columns = ThemeTiles.columns(in: column.width - 2 * SettingsCard<EmptyView>.margin)
        let key = Collapsed.Key(isDark: isDark, columns: columns, all: tiles.map(\.id))
        let ids = collapsed.flatMap { $0.key == key && $0.ids.contains(selected) ? $0.ids : nil }
            ?? ThemeTiles.collapsed(tiles, selected: selected, columns: columns)
        let shown = showsAll ? tiles : tiles.filter { ids.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("主题").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if model.isThemeEdited { UnsavedDot() }
                Spacer(minLength: 12)
                LooksRowButtons(model: model, path: path, title: isDark ? "深色主题" : "浅色主题", row: row, showsLock: false)
                Picker("为哪种模式选主题", selection: $isDark) {
                    Text("浅色模式").tag(false)
                    Text("深色模式").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if row.lockReason != nil {
                SettingsHint(text: "当前方案「\(model.schemaName ?? model.schemaID ?? "")」指定了\(isDark ? "深色" : "浅色")模式的主题，在这里不能换", icon: "lock.fill")
            }
            TileGrid(columns: columns) {
                ForEach(shown) { tile in
                    ThemeTileButton(
                        tile: tile, isSelected: tile.id == selected, isDark: isDark,
                        picture: model.themePictures.picture(of: tile.id, isDark: isDark),
                        choose: { choose(tile.id) }, delete: deletion(of: tile.id))
                }
            }
            .padding(.top, 2)
            .disabled(row.lockReason != nil || model.readOnlyReason != nil)
            footer(selected: selected, canCollapse: tiles.count > columns * ThemeTiles.collapsedRows)
        }
        .padding(.horizontal, SettingsCard<EmptyView>.margin).padding(.top, 13).padding(.bottom, 14)
        .settingsCardShape()
        .onChange(of: Collapsed(ids: ids, key: key), initial: true) { collapsed = $1 }
        .task(id: Drawing(version: model.thumbnailVersion, isDark: isDark, ids: shown.map(\.id), light: model.lightThemeID)) {
            await draw(shown.map(\.id))
        }
        .confirmationDialog(
            deleting.map { "删除「\(model.themeName($0.id))」？" } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { copy in
            Button("删除", role: .destructive) { model.deleteCopy(copy.id) }
        } message: { copy in
            Text(model.isSelected(copy.id) ? "会改回原来的主题，保存后生效。" : "现在用的主题不变，保存后生效。")
        }
    }

    @ViewBuilder private func footer(selected: String, canCollapse: Bool) -> some View {
        let copy = model.themes.first { $0.id == selected && model.canDeleteCopy($0.id) }
        if copy != nil || canCollapse {
            HStack(spacing: 10) {
                if let copy {
                    Text("「\(model.themeName(copy.id))」是你的自定义副本").font(.callout).foregroundStyle(SettingsStyle.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    Button("删除…") { deleting = copy }.controlSize(.small).disabled(model.readOnlyReason != nil)
                }
                Spacer(minLength: 12)
                if canCollapse {
                    Button(showsAll ? "收起" : "显示全部 \(model.themes.count) 个") { showsAll.toggle() }.controlSize(.small)
                }
            }
        }
    }

    private func choose(_ id: String) {
        if isDark {
            model.selectDarkTheme(id == ThemeTile.followID ? nil : id)
        } else {
            model.selectTheme(id)
        }
    }

    private func deletion(of id: String) -> (() -> Void)? {
        guard model.canDeleteCopy(id), let copy = model.themes.first(where: { $0.id == id }) else { return nil }
        return { deleting = copy }
    }

    // MARK: - Pictures

    /// What the pictures are drawn again for.
    private struct Drawing: Equatable {
        var version: Int
        var isDark: Bool
        var ids: [String]
        /// 跟随浅色主题 shows this one.
        var light: String
    }

    private func draw(_ ids: [String]) async {
        if model.needsThumbnails {
            // While a slider is dragged there is a new version many times a second.
            if !model.thumbnails.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            await model.updateThumbnails()
        }
        let following = ids.contains(ThemeTile.followID) ? await model.followingLook() : nil
        await model.themePictures.draw(ids, isDark: isDark) { [model] id in
            id == ThemeTile.followID ? following : model.thumbnails[id]
        }
    }
}

/// Rows of tiles of the same size. SwiftUI's lazy grid is at times higher than
/// its rows after one is gone, which would move the settings below it.
private struct TileGrid: Layout {
    static let rowSpacing: CGFloat = 14

    var columns: Int

    private func tile(in width: CGFloat, _ subviews: Subviews) -> CGSize {
        let width = max(0, (width - CGFloat(columns - 1) * ThemeTiles.spacing) / CGFloat(columns))
        return CGSize(width: width, height: subviews.first?.sizeThatFits(.init(width: width, height: nil)).height ?? 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let rows = CGFloat((subviews.count + columns - 1) / columns)
        return CGSize(width: width, height: max(0, rows * (tile(in: width, subviews).height + Self.rowSpacing) - Self.rowSpacing))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let tile = tile(in: bounds.width, subviews)
        for (index, subview) in subviews.enumerated() {
            let (row, column) = index.quotientAndRemainder(dividingBy: columns)
            subview.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(column) * (tile.width + ThemeTiles.spacing),
                    y: bounds.minY + CGFloat(row) * (tile.height + Self.rowSpacing)),
                proposal: ProposedViewSize(tile))
        }
    }
}

struct ThemeTileButton: View {
    static let stageHeight: CGFloat = 58

    var tile: ThemeTile
    var isSelected: Bool
    /// The mode the theme is for, whatever mode the Mac is in.
    var isDark: Bool
    var picture: ThemePictures.Picture
    var choose: () -> Void
    var delete: (() -> Void)?

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(isDark ? Color(red: 0.23, green: 0.23, blue: 0.25) : Color(red: 0.91, green: 0.91, blue: 0.925))
                    .frame(height: Self.stageHeight)
                    .overlay { ThemeTilePicture(picture: picture, isDark: isDark) }
                    .overlay(alignment: .topTrailing) {
                        if tile.isCopy {
                            Image(systemName: "pencil").font(.system(size: 9, weight: .semibold))
                                .foregroundStyle((isDark ? Color.white : .black).opacity(0.65)).padding(5)
                        }
                    }
                    .overlay {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12.5).strokeBorder(SettingsStyle.accent, lineWidth: 2.5).padding(-4)
                        }
                    }
                Text(verbatim: tile.name).font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1).truncationMode(.middle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tile.name + (tile.isCopy ? "，自定义副本" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(tile.help)
        .contextMenu {
            if let delete { Button("删除自定义副本…", role: .destructive, action: delete) }
        }
    }
}

/// Apart from the button, so a new picture draws only this again.
private struct ThemeTilePicture: View {
    var picture: ThemePictures.Picture
    var isDark: Bool

    var body: some View {
        if let image = picture.image {
            GeometryReader { stage in
                let scale = min(1, (stage.size.width - 16) / image.size.width, (stage.size.height - 18) / image.size.height)
                Image(nsImage: image).resizable()
                    .frame(width: image.size.width * scale, height: image.size.height * scale)
                    .shadow(color: .black.opacity(isDark ? 0.35 : 0.15), radius: 4, y: 1.5)
                    // Dimmed as one, or the shadow would show through the window.
                    .compositingGroup()
                    .frame(width: stage.size.width, height: stage.size.height)
            }
        }
    }
}
