import AppKit
import SwiftUI

/// One visual vocabulary for every settings page, including error/report states.
///
/// Red is for the selected page, switches that are on, the selected theme, the
/// dot of an unsaved edit and the page's one prominent button; everything else
/// is neutral.
enum SettingsStyle {
    /// Red as a line, a dot or text.
    static let accent = Color(nsColor: Palette.accent)
    /// Red under white: switches that are on and the prominent button.
    static let fill = Color(nsColor: Palette.fill)
    static let canvas = Color(nsColor: Palette.canvas)
    static let card = Color(nsColor: Palette.card)
    static let line = Color(nsColor: Palette.line)
    /// Quiet text. The system's secondary label colour is too faint on white.
    static let secondary = Color(nsColor: Palette.secondary)
    /// Under the white name of the selected segment while the window is active.
    static let segment = Color(nsColor: Palette.segment)
    /// Key caps, commands and similar boxes on a card.
    static let boxFill = Color.primary.opacity(0.08)
    static let boxLine = Color.primary.opacity(0.12)

    /// The colours themselves, for tests of their contrast.
    enum Palette {
        static let accent = dynamic(light: rgb(0.64, 0.20, 0.16), dark: rgb(0.94, 0.48, 0.39))
        static let fill = dynamic(light: rgb(0.64, 0.20, 0.16), dark: hex(0xB33D30))
        static let segment = hex(0x6E6E73)
        static let canvas = dynamic(light: rgb(0.97, 0.96, 0.94), dark: hex(0x1C1C1E))
        static let card = dynamic(light: .white, dark: hex(0x2A2A2C))
        static let line = dynamic(light: NSColor(white: 0, alpha: 0.075), dark: NSColor(white: 1, alpha: 0.1))
        static let secondary = dynamic(light: NSColor(white: 0, alpha: 0.6), dark: NSColor(white: 1, alpha: 0.6))

        private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
            NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light }
        }

        private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
            NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        }

        private static func hex(_ value: UInt32) -> NSColor {
            rgb(CGFloat(value >> 16 & 0xFF) / 255, CGFloat(value >> 8 & 0xFF) / 255, CGFloat(value & 0xFF) / 255)
        }
    }
}

/// Where a page's header, cards and save bar stand. Worked out from the width
/// of the page, not of the scrolling part: scroll bars that are always visible
/// then change no card.
struct SettingsColumn: Equatable {
    static let margin: CGFloat = 28
    static let maximumWidth: CGFloat = 900

    var leading: CGFloat
    var width: CGFloat
    /// The whole page's height, header and save bar included.
    var pageHeight: CGFloat

    init(page: CGSize) {
        width = max(0, min(Self.maximumWidth, page.width - 2 * Self.margin))
        leading = max(0, ((page.width - width) / 2).rounded(.down))
        pageHeight = page.height
    }
}

extension EnvironmentValues {
    @Entry var settingsColumn = SettingsColumn(page: CGSize(width: 832, height: 760))
}

extension View {
    /// Puts something across the page's column.
    func inSettingsColumn() -> some View { modifier(ColumnModifier()) }

    /// The look of a key cap or a command on a card.
    func settingsBox(cornerRadius: CGFloat = 6) -> some View {
        background(SettingsStyle.boxFill, in: RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(SettingsStyle.boxLine, lineWidth: 1))
    }

    /// A choice between a few words. The system's accent colour would be one
    /// more colour next to the red.
    func settingsSegments() -> some View {
        pickerStyle(.segmented).labelsHidden().fixedSize().tint(SettingsStyle.segment)
    }

    /// The page's one prominent button.
    func settingsProminent() -> some View {
        buttonStyle(.borderedProminent).tint(SettingsStyle.fill)
    }
}

private struct ColumnModifier: ViewModifier {
    @Environment(\.settingsColumn) private var column

    func body(content: Content) -> some View {
        content.frame(width: column.width, alignment: .leading)
            .padding(.leading, column.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A page: its header, what it shows and, where it edits something, its save bar.
struct SettingsPageView<Content: View, Bar: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var bar: () -> Bar

    var body: some View {
        GeometryReader { page in
            VStack(spacing: 0) {
                SettingsHeader(title: title, subtitle: subtitle)
                content().frame(maxWidth: .infinity, maxHeight: .infinity)
                bar()
            }
            .environment(\.settingsColumn, SettingsColumn(page: page.size))
        }
        .labeledContentStyle(SettingsLabeledContentStyle())
        .disclosureGroupStyle(SettingsDetailsStyle())
    }
}

struct SettingsHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(subtitle).font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
        }
        .inSettingsColumn()
        .padding(.top, 16).padding(.bottom, 12)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsScroll<Content: View>: View {
    /// Between the header and what comes first on a page.
    static var top: CGFloat { 2 }
    static var spacing: CGFloat { 16 }

    /// Something is pinned above: the cards keep their distance from it, and
    /// fade out there instead of being cut off in the middle of the page.
    var isBelowPinned = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Self.spacing, content: content)
                .inSettingsColumn()
                .padding(.top, isBelowPinned ? Self.spacing : Self.top).padding(.bottom, 24)
        }
        .overlay(alignment: .top) {
            if isBelowPinned {
                LinearGradient(colors: [SettingsStyle.canvas, SettingsStyle.canvas.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.spacing).inSettingsColumn().allowsHitTesting(false)
            }
        }
    }
}

struct SettingsCard<Content: View>: View {
    static var margin: CGFloat { 18 }

    let title: String
    var subtitle: String? = nil
    /// Rows with their own height and hairlines take none.
    var spacing: CGFloat = 14
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing == 0 ? 10 : spacing) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(SettingsStyle.secondary) }
            }
            VStack(alignment: .leading, spacing: spacing, content: content)
        }
        .padding(.horizontal, Self.margin).padding(.top, 15).padding(.bottom, spacing == 0 ? 5 : 16)
        .settingsCardShape()
    }
}

extension View {
    func settingsCardShape() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(SettingsStyle.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(SettingsStyle.line, lineWidth: 1))
    }
}

/// A card that opens. The whole head is the button.
struct SettingsDisclosure<Content: View>: View {
    let title: String
    let subtitle: String
    var spacing: CGFloat = 14
    /// For a page that opens it itself.
    var expansion: Binding<Bool>? = nil
    @State private var expanded = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        let isExpanded = expansion ?? $expanded
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { isExpanded.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 14, weight: .semibold))
                        Text(subtitle).font(.callout).foregroundStyle(SettingsStyle.secondary)
                    }
                    Spacer(minLength: 0)
                    DisclosureChevron(isExpanded: isExpanded.wrappedValue)
                }
                .padding(.horizontal, SettingsCard<EmptyView>.margin)
                .padding(.top, 14).padding(.bottom, isExpanded.wrappedValue ? 10 : 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded.wrappedValue ? "已展开" : "已收起")
            if isExpanded.wrappedValue {
                VStack(alignment: .leading, spacing: spacing, content: content)
                    .padding(.horizontal, SettingsCard<EmptyView>.margin)
                    .padding(.top, spacing == 0 ? 0 : 4).padding(.bottom, spacing == 0 ? 5 : 16)
            }
        }
        .settingsCardShape()
    }
}

private struct DisclosureChevron: View {
    var isExpanded: Bool
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
            .foregroundStyle(SettingsStyle.secondary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
            .accessibilityHidden(true)
    }
}

/// More about something inside a card: a line that opens, with what it holds
/// below it at the leading edge.
struct SettingsDetailsStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { configuration.isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    DisclosureChevron(isExpanded: configuration.isExpanded).frame(width: 12)
                    configuration.label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(configuration.isExpanded ? "已展开" : "已收起")
            if configuration.isExpanded {
                VStack(alignment: .leading, spacing: 8) { configuration.content }
                    .padding(.leading, 18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The default style centres its two halves outside a form.
struct SettingsLabeledContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content.foregroundStyle(SettingsStyle.secondary).multilineTextAlignment(.trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SettingsHairline: View {
    var body: some View { Rectangle().fill(SettingsStyle.line).frame(height: 1) }
}

struct SettingsBadge: View {
    let title: String
    var body: some View {
        Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(SettingsStyle.secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(SettingsStyle.boxFill, in: Capsule())
    }
}

struct SettingsHint: View {
    let text: String
    var icon = "info.circle"
    var body: some View {
        Label(text, systemImage: icon).font(.callout).foregroundStyle(SettingsStyle.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Something the user should know or do: only the symbol is coloured, so the
/// text stays easy to read.
struct SettingsNotice: View {
    let text: String
    var color = Color.orange
    var body: some View {
        Label {
            Text(verbatim: text).foregroundStyle(.primary)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The dot of an unsaved edit, in the sidebar and after a row's label.
struct UnsavedDot: View {
    var body: some View {
        Circle().fill(SettingsStyle.accent).frame(width: 5, height: 5)
            .accessibilityElement().accessibilityLabel("有未保存的修改")
    }
}

/// Unlike LabeledContent's form-specific layout, keeps labels at the leading
/// edge in a card and leaves the whole row available to assistive technology.
struct SettingsFieldRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title)
            Spacer(minLength: 12)
            content()
        }.frame(maxWidth: .infinity).accessibilityElement(children: .contain)
    }
}
