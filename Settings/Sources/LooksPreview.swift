import AppKit
import ScribeConfig
import ScribeCore
import ScribeUI
import SwiftUI

/// What stays above the settings while they scroll: the candidate window as it
/// looks with the edits applied, and the notice about a new copy of a theme.
///
/// The notice is here and not at the row that caused it. Such a row is always
/// in a lower card, and an edit makes the user look at this preview, so here
/// it is seen from everywhere without moving a row.
struct LooksPinned: View {
    var model: LooksModel
    @Binding var isDark: Bool
    var layout: PinnedLayout
    /// The pointer is over the settings, where nothing may move under it.
    var isHeld: Bool
    @State private var drawings = PreviewDrawings()
    @Environment(\.settingsColumn) private var column
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let appearance = model.preview {
            let sizing = PreviewSizing(width: column.width, pageHeight: column.pageHeight)
            let modes = sizing.isSideBySide ? [false, true] : [isDark]
            // Both looks count in either layout, so switching the mode moves nothing.
            let looks = drawings.drawings(of: appearance, in: sizing, displayScale: displayScale)
            let stage = min(
                sizing.tallest,
                layout.height(.stage, wanted: sizing.height(showing: [looks.light.size, looks.dark.size]), isHeld: isHeld))
            let notice = layout.height(.notice, wanted: model.copyNotice == nil ? 0 : 44, isHeld: isHeld)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(modes, id: \.self) { mode in
                        PreviewStage(
                            drawings: drawings, appearance: appearance, drawing: mode ? looks.dark : looks.light, isDark: mode,
                            sizing: sizing, height: stage)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(description(of: appearance, modes: modes))
                .overlay(alignment: .topTrailing) {
                    if !sizing.isSideBySide { modeSwitch }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(SettingsStyle.line, lineWidth: 1))
                CopyNotice(model: model).frame(height: notice)
            }
            .inSettingsColumn()
            .padding(.top, SettingsScroll<EmptyView>.top)
            .background(PinnedHeight(height: stage + notice, layout: layout))
        }
    }

    /// The gallery's 浅色模式 and 深色模式 are the same choice.
    private var modeSwitch: some View {
        Picker("预览的模式", selection: $isDark) {
            Text("浅色").tag(false)
            Text("深色").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
        .environment(\.colorScheme, isDark ? .dark : .light)
        .padding(10)
    }

    private func description(of appearance: Appearance, modes: [Bool]) -> String {
        let themes = modes.map { isDark in
            "\(isDark ? "深色" : "浅色")模式是\(model.themeName(isDark ? model.darkThemeID ?? model.lightThemeID : model.lightThemeID))"
        }
        let theme = appearance.theme(isDark: modes[0])
        return "候选窗预览：" + themes.joined(separator: "，") + "，" + (theme.layout == .linear ? "横向" : "纵向") + "排列，"
            + "\((theme.candidateFont.pointSize ?? 13).formatted()) 号字"
    }
}

private struct CopyNotice: View {
    var model: LooksModel

    var body: some View {
        if let notice = model.copyNotice {
            HStack(spacing: 10) {
                Label(notice, systemImage: "doc.on.doc").font(.callout).lineLimit(2).help(notice)
                Spacer(minLength: 12)
                Button("撤销", action: model.undoCopies)
                Button("知道了", action: model.dismissCopyNotice)
            }
            .padding(.top, 10).padding(.horizontal, SettingsCard<EmptyView>.margin)
            .frame(maxHeight: .infinity)
        }
    }
}

/// One mode's half of the preview, or all of it: a piece of a screen with the
/// candidate window in its real size.
private struct PreviewStage: View {
    var drawings: PreviewDrawings
    var appearance: Appearance
    var drawing: PreviewDrawings.Drawing
    var isDark: Bool
    var sizing: PreviewSizing
    var height: CGFloat
    /// Counts the changes of 状态提示, each of which shows examples for a moment.
    @State private var statusTurn = 0
    @State private var showsStatus = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let theme = appearance.theme(isDark: isDark)
        let statuses = showsStatus ? drawings.statuses(of: appearance, isDark: isDark, displayScale: displayScale) : []
        let content = statuses.isEmpty ? drawing.size : CGSize(
            width: statuses.map(\.size.width).reduce(0, +) + CGFloat(statuses.count - 1) * PreviewDrawings.statusGap,
            height: statuses.map(\.size.height).max() ?? 0)
        let placement = sizing.placement(of: content, height: height)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: isDark ? Self.darkScreen : Self.lightScreen, startPoint: .topLeading, endPoint: .bottomTrailing)
            Group {
                if statuses.isEmpty {
                    composition(drawing, of: theme)
                } else {
                    HStack(spacing: PreviewDrawings.statusGap) {
                        ForEach(statuses.indices, id: \.self) { window(statuses[$0]) }
                    }
                }
            }
            .frame(width: content.width, height: content.height, alignment: .topLeading)
            .scaleEffect(placement.scale, anchor: .topLeading)
            .offset(x: placement.origin.x, y: placement.origin.y)
        }
        .frame(width: sizing.width, height: height, alignment: .topLeading)
        .overlay(alignment: .bottomLeading) {
            if sizing.isSideBySide { Text(isDark ? "深色" : "浅色").padding(.horizontal, 12).padding(.vertical, 9) }
        }
        .overlay(alignment: .bottomTrailing) {
            if let note = PreviewSizing.note(scale: placement.scale) { Text(note).padding(.horizontal, 12).padding(.vertical, 9) }
        }
        .font(.system(size: 11))
        .foregroundStyle((isDark ? Color.white : .black).opacity(0.65))
        .clipped()
        .onChange(of: theme.statusMessageType) { statusTurn += 1 }
        .task(id: statusTurn) {
            guard statusTurn > 0 else { return }
            showsStatus = true
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { showsStatus = false }
        }
    }

    @ViewBuilder private func composition(_ drawing: PreviewDrawings.Drawing, of theme: Theme) -> some View {
        // The text is in line with the candidates, not with the arrows before them.
        let strip = CandidatePreview.pagingStrip(of: theme)
        if theme.orientation == .vertical {
            // The window of vertical text stands to the left of the caret.
            HStack(alignment: .top, spacing: PreviewDrawings.inlineGap) {
                window(drawing.image)
                inline(drawing.inline).padding(.top, strip)
            }
        } else {
            VStack(alignment: .leading, spacing: PreviewDrawings.inlineGap) {
                inline(drawing.inline).padding(.leading, strip)
                window(drawing.image)
            }
        }
    }

    /// The shadow is the system's, which the theme's own `shadow_size` does
    /// not change; that one is part of the drawing.
    @ViewBuilder private func window(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image).shadow(color: .black.opacity(isDark ? 0.45 : 0.22), radius: 9, y: 4)
        }
    }

    @ViewBuilder private func inline(_ text: String?) -> some View {
        if let text {
            HStack(spacing: 1) {
                Text(PreviewDrawings.committed) + Text(text).underline()
                Rectangle().fill(Color(nsColor: .textInsertionPointColor)).frame(width: 2, height: 18)
            }
            .font(.system(size: PreviewDrawings.inlineSize)).foregroundStyle(isDark ? .white : .black)
            .fixedSize().frame(height: PreviewDrawings.inlineHeight)
        }
    }

    // Calm, with some colour, so a translucent window can be told from an
    // opaque one. The dark one is light enough for the paging arrows, which
    // are as dark as the window.
    private static let lightScreen = [Color(red: 0.90, green: 0.93, blue: 0.97), Color(red: 0.97, green: 0.93, blue: 0.90)]
    private static let darkScreen = [Color(red: 0.20, green: 0.23, blue: 0.30), Color(red: 0.28, green: 0.25, blue: 0.33)]
}

/// The preview's pictures, drawn again only when a look changes. Their sizes
/// are known before the stage is laid out, so the page never opens at one
/// height and jumps to another.
@MainActor
final class PreviewDrawings {
    struct Drawing {
        var image: NSImage?
        var inline: String?
        /// Of the window and the text that is being typed.
        var size: CGSize
    }

    static let committed = "今天"
    static let inlineSize: CGFloat = 15
    static let inlineHeight: CGFloat = 20
    static let inlineGap: CGFloat = 6
    static let statusGap: CGFloat = 14

    private struct Look: Equatable {
        var theme: Theme
        var isDark: Bool
        var displayScale: CGFloat
        var candidates = PreviewSample.candidates

        @MainActor init(_ appearance: Appearance, isDark: Bool, displayScale: CGFloat) {
            theme = appearance.theme(isDark: isDark)
            self.isDark = isDark && !appearance.forcesLightAppearance
            self.displayScale = displayScale
        }
    }

    private var chosen: (looks: [Look], sizing: PreviewSizing, candidates: Int)?
    private var drawn: [Bool: (look: Look, drawing: Drawing)] = [:]
    private var drawnStatuses: [Bool: (look: Look, images: [NSImage])] = [:]

    /// Both modes, with as many candidates as fit in their real size: in a
    /// large font two of them say more than four that are drawn smaller.
    func drawings(of appearance: Appearance, in sizing: PreviewSizing, displayScale: CGFloat) -> (light: Drawing, dark: Drawing) {
        var looks = [false, true].map { Look(appearance, isDark: $0, displayScale: displayScale) }
        let candidates: Int
        if let chosen, chosen.looks == looks, chosen.sizing == sizing {
            candidates = chosen.candidates
        } else {
            candidates = (PreviewSample.fewestCandidates...PreviewSample.candidates).reversed().first { count in
                looks.allSatisfy { sizing.fits(size(of: $0, candidates: count)) }
            } ?? PreviewSample.fewestCandidates
            chosen = (looks, sizing, candidates)
        }
        for index in looks.indices { looks[index].candidates = candidates }
        return (drawing(of: looks[0], for: false), drawing(of: looks[1], for: true))
    }

    private func drawing(of look: Look, for mode: Bool) -> Drawing {
        if let last = drawn[mode], last.look == look { return last.drawing }
        let snapshot = Self.snapshot(PreviewSample(look.theme), candidates: look.candidates)
        let image = CandidatePreview.render(snapshot, theme: look.theme, isDark: look.isDark, scale: look.displayScale)
        let drawing = Drawing(image: image, inline: PreviewSample(look.theme).inline, size: Self.size(of: image?.size ?? .zero, in: look.theme))
        drawn[mode] = (look, drawing)
        return drawing
    }

    private func size(of look: Look, candidates: Int) -> CGSize {
        let snapshot = Self.snapshot(PreviewSample(look.theme), candidates: candidates)
        return Self.size(of: CandidatePreview.size(of: snapshot, theme: look.theme, scale: look.displayScale) ?? .zero, in: look.theme)
    }

    static func snapshot(_ sample: PreviewSample, candidates: Int) -> CandidateSnapshot {
        let entries: [CandidateSnapshot.Entry] = [
            .init(label: "1", text: "你好"), .init(label: "2", text: "你", comment: "nǐ"),
            .init(label: "3", text: "拟好"), .init(label: "4", text: "呢好"),
        ]
        return CandidateSnapshot(
            entries: Array(entries.prefix(candidates)), isLastPage: false,
            preedit: sample.preedit.map { code in
                let caret = code.utf16.count - 1
                return Preedit(text: code, selectedRange: 0..<caret, caret: caret)
            })
    }

    /// The window's size with that of the text field's text beside it.
    private static func size(of window: CGSize, in theme: Theme) -> CGSize {
        guard let inline = PreviewSample(theme).inline else { return window }
        let text = NSAttributedString(string: committed + inline, attributes: [.font: NSFont.systemFont(ofSize: inlineSize)])
        let width = (text.size().width + 4).rounded(.up)
        let strip = CandidatePreview.pagingStrip(of: theme)
        if theme.orientation == .vertical {
            return CGSize(width: window.width + inlineGap + width, height: max(window.height, strip + inlineHeight))
        }
        return CGSize(width: max(window.width, strip + width), height: inlineHeight + inlineGap + window.height)
    }

    func statuses(of appearance: Appearance, isDark: Bool, displayScale: CGFloat) -> [NSImage] {
        let look = Look(appearance, isDark: isDark, displayScale: displayScale)
        if let last = drawnStatuses[isDark], last.look == look { return last.images }
        let images = PreviewSample.statuses(look.theme.statusMessageType).compactMap {
            CandidatePreview.render(status: $0, theme: look.theme, isDark: look.isDark, scale: displayScale)
        }
        drawnStatuses[isDark] = (look, images)
        return images
    }
}
