/// The user's own copies of themes, which the Settings app makes under
/// `themes` in scribe.custom.yaml. A theme's own value beats `appearance`, so
/// an edit of a key the theme sets can only show in a theme of the user's.
/// Each copy is one ordinary patch entry; the original, wherever it comes
/// from, is never changed.
enum ThemeCopy {
    /// Set to true in every copy, since 0.2.0.
    static let markKey = "settings_customized"
    /// The ID of the original, which copies made before 0.3.0 lack.
    static let sourceKey = "settings_copied_from"

    /// An unused ID and name for a copy of `original`: "wechat_custom" and
    /// 微信键盘（自定义）, then "wechat_custom_2" and 微信键盘（自定义 2）.
    /// `savedIDs` are those of scribe.yaml, also of themes about to be deleted.
    static func identity(for original: ThemeInfo, among themes: [ThemeInfo], savedIDs: Set<String> = []) -> (id: String, name: String) {
        var words = original.id.lowercased().split { !$0.isASCII || !($0.isLetter || $0.isNumber) }
        // Not purity_of_form_custom_custom for rime-ice's purity_of_form_custom.
        if words.count > 1, words.last == "custom" { words.removeLast() }
        let id = (words.isEmpty ? "theme" : words.joined(separator: "_")) + "_custom"
        let title = shortName(of: original, among: themes)
        func firstUnused(_ candidate: (Int) -> String, _ isUsed: (String) -> Bool) -> String {
            var number = 1
            while isUsed(candidate(number)) { number += 1 }
            return candidate(number)
        }
        return (
            firstUnused({ $0 == 1 ? id : "\(id)_\($0)" }) { id in savedIDs.contains(id) || themes.contains { $0.id == id } },
            firstUnused({ $0 == 1 ? "\(title)（自定义）" : "\(title)（自定义 \($0)）" }) { name in themes.contains { $0.name == name } }
        )
    }

    /// 純粹的形式 of 純粹的形式／Purity of Form, unless another theme goes by
    /// that too, as 微信／WeChat Light and 微信／WeChat Dark do.
    static func shortName(of theme: ThemeInfo, among themes: [ThemeInfo]) -> String {
        func short(_ theme: ThemeInfo) -> Substring {
            (theme.name ?? theme.id).prefix { $0 != "／" }
        }
        let name = short(theme)
        let isUnique = !name.isEmpty && !themes.contains { $0.id != theme.id && !$0.isCopy && short($0) == name }
        return isUnique ? String(name) : theme.name ?? theme.id
    }

    /// The original of a copy made before 0.3.0, by its name: "我的浅色 · X"
    /// or "我的深色 · X", where X is the original's name, or its ID without one.
    static func olderOriginal(of name: String?, among themes: [ThemeInfo]) -> (theme: ThemeInfo, fromDarkPalette: Bool)? {
        for (prefix, isDark) in [("我的浅色 · ", false), ("我的深色 · ", true)] {
            guard let name, name.hasPrefix(prefix) else { continue }
            let title = String(name.dropFirst(prefix.count))
            return themes.first { !$0.isCopy && ($0.name == title || $0.id == title || "\($0.id):dark" == title) }
                .map { ($0, isDark && $0.hasDark) }
        }
        return nil
    }

    /// A Squirrel preset as the Scribe theme that looks the same.
    static func theme(fromPreset preset: ConfigNode) -> ConfigNode? {
        ScribeConverter.convert(
            user: ConfigNode.map(["preset_color_schemes": ["preset": preset]]),
            baseline: ConfigNode.map([:]), scribe: ConfigNode.map([:])
        ).entries.first { $0.key == "themes/preset" }?.value
    }
}

extension Theme {
    /// NSFont.systemFontSize, which a font without a size gets.
    static let systemFontSize = 13.0

    /// What the theme shows for a key of `appearance`, as config text.
    func value(for key: ScribeKeyMap.StyleKey) -> ConfigNode? {
        func size(_ font: ThemeFont) -> ConfigNode { AppearanceEdits.number(font.pointSize ?? Self.systemFontSize) }
        func faces(_ font: ThemeFont) -> ConfigNode { .scalar(FontFace.squirrelString(font.faces)) }
        return switch key.scribe {
        case "layout": .scalar(layout.rawValue)
        case "orientation": .scalar(orientation.rawValue)
        case "inline_preedit": AppearanceEdits.flag(inlinePreedit)
        case "inline_candidate": AppearanceEdits.flag(inlineCandidate)
        case "translucency": AppearanceEdits.flag(translucency)
        case "mutual_exclusive": AppearanceEdits.flag(mutualExclusive)
        case "show_paging": AppearanceEdits.flag(showPaging)
        case "memorize_size": AppearanceEdits.flag(memorizeSize)
        case "status_message": .scalar(statusMessageType.rawValue)
        case "candidate_format": .scalar(candidateFormat.template)
        case "font/face": faces(candidateFont)
        case "font/size": size(candidateFont)
        case "label_font/face": faces(labelFont)
        case "label_font/size": size(labelFont)
        case "comment_font/face": faces(commentFont)
        case "comment_font/size": size(commentFont)
        case "preedit_font/face": faces(preeditFont)
        case "preedit_font/size": size(preeditFont)
        case "alpha": AppearanceEdits.number(alpha)
        case "corner_radius": AppearanceEdits.number(cornerRadius)
        case "highlight_corner_radius": AppearanceEdits.number(hilitedCornerRadius)
        case "padding/horizontal": AppearanceEdits.number(borderWidth)
        case "padding/vertical": AppearanceEdits.number(borderHeight)
        case "line_spacing": AppearanceEdits.number(lineSpacing)
        case "preedit_spacing": AppearanceEdits.number(spacing)
        case "baseline_offset": AppearanceEdits.number(baseOffset)
        case "shadow_size": AppearanceEdits.number(shadowSize)
        case "highlight_expansion": AppearanceEdits.number(surroundingExtraExpansion)
        default: nil
        }
    }

    /// Whether the theme shows what `value` says at the key: candidate formats
    /// and font lists have more than one spelling.
    func shows(_ value: ConfigNode, for key: ScribeKeyMap.StyleKey) -> Bool {
        var value = value
        if case .scalar(let text) = value {
            if key.scribe == "candidate_format" { value = .scalar(CandidateFormat(text).template) }
            if key.scribe.hasSuffix("/face") { value = .scalar(FontFace.squirrelString(FontFace.list(squirrel: text))) }
        }
        return value.sameValue(as: self.value(for: key))
    }
}
