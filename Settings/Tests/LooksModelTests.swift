import Foundation
import ScribeConfig
import Testing

@MainActor @Suite("looks page", .serialized)
struct LooksModelTests {
    static let size = "appearance/font/size"

    /// A value the field does not have in either look.
    static func otherValue(_ field: LooksField, _ row: LooksRow) -> ConfigNode {
        let options: [String] = switch field.kind {
        case .flag: ["true", "false"]
        case .number(let range): range.upperBound == 1 ? ["0.6", "0.7", "0.8"] : ["21", "22", "23"]
        case .fonts: ["Helvetica", "Menlo-Regular", "Courier"]
        case .candidateFormat: ["[candidate]", "[label] [candidate]", "%c. %@"]
        case .choice: switch field.path {
            case "appearance/layout": ["linear", "stacked"]
            case "appearance/orientation": ["vertical", "horizontal"]
            default: ["long", "short", "mix"]
            }
        }
        // Where the looks differ and there are two values, one look has it already.
        return .scalar(options.first { $0 != row.value && $0 != row.darkValue } ?? options.first { $0 != row.value }!)
    }

    @Test(arguments: LooksSample.allCases, LooksField.all)
    func everyEditShowsAndIsStillThereAfterASave(_ sample: LooksSample, _ field: LooksField) throws {
        let fixture = try LooksFixture(sample)
        let squirrel = ["squirrel.yaml", "squirrel.custom.yaml"].map { ($0, try? fixture.text($0)) }
        let model = fixture.model()
        let before = try #require(model.preview)
        let opened = try #require(model.settings)
        let value = Self.otherValue(field, model.row(field.path))
        guard case .scalar(let text) = value else { return }
        let shown = field.kind == .candidateFormat ? CandidateFormat(text).template : text

        model.set(field.path, value)
        #expect(model.row(field.path).value == shown)
        #expect(model.row(field.path).darkValue == nil)
        #expect(model.row(field.path).isEdited)
        let preview = try #require(model.preview)
        #expect(preview.light != before.light)
        #expect(preview.light.colors == before.light.colors)
        #expect(preview.dark?.colors == before.dark?.colors)

        model.save()
        #expect(model.status?.isError == false)
        #expect(!model.hasEdits)
        #expect(model.preview == preview)
        let reloaded = fixture.model()
        #expect(reloaded.preview == preview)
        #expect(reloaded.row(field.path).value == shown)
        // The Squirrel files and the original themes are as they were.
        for (name, text) in squirrel { #expect((try? fixture.text(name)) == text) }
        for theme in opened.themes where theme.origin == .scribe {
            #expect(reloaded.settings?.scribe.themes[theme.id] == opened.scribe.themes[theme.id])
        }
        #expect(opened.themes.allSatisfy { reloaded.themes.contains($0) })
        // One more edit after the save is unsaved again.
        model.set("appearance/memorize_size", AppearanceEdits.flag(model.row("appearance/memorize_size").value != "true"))
        #expect(model.hasEdits)
        #expect(model.status == nil)
    }

    @Test func theNoticeNamesTheThemeAndUndoTakesTheCopyBack() throws {
        let fixture = try LooksFixture(.maxScribe)
        let model = fixture.model()
        let before = model.preview
        #expect(model.row(Self.size).notes == ["当前主题「微信键盘」自己设了这一项，修改时会自动建立自定义副本，原主题不变"])
        model.setField("appearance/line_spacing", text: "x")
        model.setField(Self.size, text: "2")
        model.setField(Self.size, text: "24")
        #expect(model.copyNotice == "已为「微信键盘」建立自定义副本，原主题不变")
        #expect(model.themes.first { $0.id == model.lightThemeID }?.name == "微信键盘（自定义）")
        #expect(model.darkThemeID == nil)
        #expect(model.row("appearance/line_spacing").text == "x")
        model.undoCopies()
        #expect(model.copyNotice == nil)
        #expect(model.preview == before)
        #expect(model.row(Self.size).text == "16")
        #expect(model.row("appearance/line_spacing").text == "x")
        model.reset("appearance/line_spacing")
        #expect(!model.hasEdits)
    }

    @Test func fieldsNeverShowANumberThatIsNotInEffect() throws {
        let fixture = try LooksFixture(.rimeIce)
        let model = fixture.model()
        let original = model.row(Self.size).text
        model.setField(Self.size, text: "30")
        #expect(model.row(Self.size).text == "30")
        model.selectTheme("aqua")
        model.selectDarkTheme(nil)
        #expect(model.row(Self.size).text != "30")
        #expect(model.row(Self.size).value == AppearanceEdits.number(model.preview?.light.candidateFont.pointSize ?? 0).scalarText)
        model.revert()
        // Typed back to what was loaded, by way of nothing.
        for text in ["", "3", "30", original] { model.setField(Self.size, text: text) }
        #expect(!model.hasEdits)
        #expect(model.copyNotice == nil)
        #expect(model.draft() == nil)
        // Another way to write the same number stays while it is typed.
        model.setField("appearance/corner_radius", text: "7.0")
        #expect(model.row("appearance/corner_radius").text == "7.0")
        #expect(model.row("appearance/corner_radius").value == "7")
        model.reset("appearance/corner_radius")
        #expect(model.row("appearance/corner_radius").text != "7.0")
    }

    @Test func whatCannotBeSavedIsNamed() throws {
        let fixture = try LooksFixture(.maxScribe)
        let model = fixture.model()
        let format = "appearance/candidate_format"
        let shown = model.row(format).value
        for text in ["", "[label]", "[candidat]", "%c"] {
            model.setField(format, text: text)
            #expect(model.row(format).problem == "「候选格式」里要有 [candidate] 或 %@，不然候选窗里看不到候选字", "\(text)")
            #expect(model.row(format).text == text)
            #expect(model.row(format).value == shown)
        }
        model.setField(Self.size, text: "300")
        #expect(model.invalidFields.map(\.title) == ["候选字号", "候选格式"])
        model.save()
        #expect(model.status?.isError == true)
        #expect(model.status?.message == "还没有保存：「候选字号」要填 1 到 200 之间的数字；「候选格式」里要有 [candidate] 或 %@，不然候选窗里看不到候选字")
        model.setField(Self.size, text: "30")
        #expect(model.status != nil)
        model.setField(format, text: "%c %@")
        #expect(model.status == nil)
        #expect(model.invalidFields.isEmpty)
        model.save()
        #expect(model.status?.isError == false)
        #expect(fixture.model().row(format).value == "[label] [candidate] [comment]")
        // Not by another way either.
        model.set(format, "")
        model.set(Self.size, "0")
        #expect(!model.hasEdits)
    }

    @Test func anErrorOfASaveStaysThroughFurtherEdits() throws {
        let fixture = try LooksFixture(.maxScribe)
        let model = fixture.model()
        model.set(Self.size, "30")
        try Data("patch:\n  appearance/alpha: 0.5\n".utf8).write(to: fixture.user.appending(path: "scribe.custom.yaml"))
        model.save()
        #expect(model.status?.isError == true)
        model.set(Self.size, "31")
        #expect(model.status?.isError == true)
        #expect(model.row(Self.size).value == "31")
        // The error says to reload with 撤销修改, also once nothing is left to undo.
        model.reset(Self.size)
        #expect(!model.hasEdits)
        #expect(model.status?.message.contains("撤销修改") == true)
        let bar = SaveBar(status: model.status, readOnlyReason: model.readOnlyReason, hasEdits: model.hasEdits, revert: model.revert, save: model.save)
        #expect(bar.canRevert)
        bar.revert()
        #expect(model.status == nil)
        #expect(model.row("appearance/alpha").value == "0.5")
    }

    @Test func copiesMadeByOlderVersionsKeepWorkingAndCanBeDeleted() throws {
        let file = LooksFixture.repository.appending(path: "Tests/Fixtures/config/settings-0.2.8/scribe.custom.yaml")
        let fixture = try LooksFixture(files: ["scribe.custom.yaml": String(contentsOf: file, encoding: .utf8)])
        let model = fixture.model()
        #expect(model.row(Self.size).value == "26")
        #expect(model.row(Self.size).canReset)
        model.set(Self.size, "28")
        #expect(model.copyNotice == nil)
        model.save()
        #expect(model.status?.message == "已保存（测试目录，没有通知中书）")
        #expect(fixture.model().row(Self.size).value == "28")
        model.reset(Self.size)
        #expect(model.row(Self.size).value == "16")
        for id in ["scribe_personal_dark", "scribe_personal_light"] {
            #expect(model.canDeleteCopy(id))
            model.deleteCopy(id)
        }
        #expect(!model.canDeleteCopy("wechat"))
        #expect(model.lightThemeID == "wechat")
        #expect(model.darkThemeID == nil)
        model.save()
        let reloaded = fixture.model()
        #expect(reloaded.themes.allSatisfy { !$0.isCopy })
        #expect(reloaded.preview?.dark?.colorSchemeID == "wechat:dark")
        #expect(reloaded.row(Self.size).value == "16")
        #expect(try !fixture.text("scribe.custom.yaml").contains("scribe_personal"))
    }

    /// A later edit of a saved copy was an entry of its own in 0.2.8.
    @Test func singleValuesThatOlderVersionsAddedToACopyBecomePartOfIt() throws {
        let file = LooksFixture.repository.appending(path: "Tests/Fixtures/config/settings-0.2.8/scribe.custom.yaml")
        let entries = ["light", "dark"].map { "  themes/scribe_personal_\($0)/style/font/size: 32\n" }.joined()
        let fixture = try LooksFixture(files: ["scribe.custom.yaml": String(contentsOf: file, encoding: .utf8) + entries])
        let model = fixture.model()
        #expect(model.row(Self.size).value == "32")
        model.set("appearance/corner_radius", "9")
        model.save()
        // Nothing the user wrote was merged, so the status has nothing to say about it.
        #expect(model.status?.message == "已保存（测试目录，没有通知中书）")
        #expect(try !fixture.text("scribe.custom.yaml").contains("style/font/size"))
        let reloaded = fixture.model()
        #expect(reloaded.preview == model.preview)
        #expect(reloaded.row(Self.size).value == "32")
        #expect(reloaded.row("appearance/corner_radius").value == "9")
        reloaded.reset(Self.size)
        #expect(reloaded.row(Self.size).value == "16")
        // Deleting one that still has such an entry takes the entry along.
        let other = try LooksFixture(files: ["scribe.custom.yaml": String(contentsOf: file, encoding: .utf8) + entries])
        let next = other.model()
        for id in ["scribe_personal_dark", "scribe_personal_light"] { next.deleteCopy(id) }
        next.save()
        #expect(next.status?.isError == false)
        #expect(try !other.text("scribe.custom.yaml").contains("scribe_personal"))
        #expect(other.model().row(Self.size).value == "16")
    }

    @Test func triedCopiesAreLeftOutAndTheStatusSaysSo() throws {
        let fixture = try LooksFixture(.maxSquirrel)
        let model = fixture.model()
        model.set(Self.size, "30")
        let name = try #require(model.themes.first { $0.id == model.lightThemeID }?.name)
        #expect(model.themes.filter(\.isCopy).count == 2)
        model.selectTheme("native")
        model.save()
        #expect(model.status == SaveStatus(message: "已保存（测试目录，没有通知中书）。没有选用的「\(name)」没有保留", isError: false))
        #expect(model.themes.filter(\.isCopy).map(\.id) == [model.darkThemeID])
        #expect(try !fixture.text("scribe.custom.yaml").contains(name))

        // With nothing else to save, the file stays as it is.
        let other = try LooksFixture(.maxScribe)
        let saved = try other.text("scribe.custom.yaml")
        let next = other.model()
        next.set(Self.size, "31")
        next.selectTheme("wechat")
        #expect(next.hasEdits)
        next.save()
        #expect(!next.hasEdits)
        #expect(next.status == SaveStatus(message: "没有选用的「微信键盘（自定义）」没有保留", isError: false))
        #expect(try other.text("scribe.custom.yaml") == saved)
    }

    @Test func darkModeFollowsTheLightThemeForGood() throws {
        for sample in [LooksSample.rimeIce, .maxSquirrel] {
            let fixture = try LooksFixture(sample)
            var model = fixture.model()
            // rime-ice's dark theme is its light one; Max's sample has two.
            #expect((model.darkThemeID == nil) == (sample == .rimeIce))
            model.selectTheme("native")
            model.selectDarkTheme(nil)
            #expect(model.darkThemeID == nil)
            #expect(model.preview?.dark?.isNative == true)
            model.save()
            model = fixture.model()
            #expect(model.darkThemeID == nil)
            #expect(model.preview?.dark?.isNative == true)
            let other = try #require(model.themes.first { $0.origin == .squirrel }).id
            model.selectTheme(other)
            #expect(model.darkThemeID == nil)
            #expect(model.preview?.dark?.colorSchemeID == other)
            model.save()
            model = fixture.model()
            #expect(model.darkThemeID == nil)
            #expect(model.preview?.dark?.colorSchemeID == other)
        }
    }

    /// Scribe's own themes have both palettes, Max's skins are one each: the
    /// light skin must not end up in dark mode too.
    @Test(arguments: LooksSample.allCases, ["scribe_vermilion", "scribe_pale", "scribe_blue"])
    func goingBackFromAThemeOfScribeChangesNothing(_ sample: LooksSample, _ theme: String) throws {
        let untouched = try LooksFixture(sample).model()
        let (light, dark) = (untouched.lightThemeID, untouched.darkThemeID)
        for isHandedOver in [false, true] {
            let fixture = try LooksFixture(sample)
            let first = fixture.model()
            first.selectTheme(theme)
            #expect(first.darkThemeID == nil)
            if !isHandedOver { first.save() }
            func goBack(_ change: (LooksModel) -> Void) throws {
                var model = fixture.model()
                if isHandedOver { try model.restore(#require(first.draft())) }
                change(model)
                #expect(model.darkThemeID == dark)
                #expect(model.preview == untouched.preview)
                guard model.hasEdits else { return }
                model.save()
                model = fixture.model()
                #expect(model.preview == untouched.preview)
                #expect(try !fixture.text("scribe.custom.yaml").contains("dark_theme"))
                // The next way starts from Scribe's theme again.
                model.selectTheme(theme)
                model.save()
            }
            try goBack { $0.selectTheme(light) }
            // Max's own scribe.custom.yaml chooses the theme itself.
            if sample != .maxScribe { try goBack { $0.reset(LooksModel.themePath) } }
        }
    }

    /// The first tile of dark mode is drawn from what a click on it gives.
    @Test func followingShowsWhatAClickOnItGives() async throws {
        for sample in LooksSample.allCases {
            for light in ["scribe_blue", "aqua", "native"] {
                let model = try LooksFixture(sample).model()
                model.selectTheme(light)
                model.selectDarkTheme("scribe_pale")
                let shown = await model.followingLook()
                model.selectDarkTheme(nil)
                #expect(shown == model.preview)
                #expect(await model.followingLook() == model.preview)
            }
        }
    }

    @Test func aSelectedThemeThatIsMissingStaysToBeChosen() async throws {
        let fixture = try LooksFixture(files: ["scribe.custom.yaml": "patch:\n  appearance/theme: gone\n  appearance/dark_theme: lost\n"])
        let model = fixture.model()
        #expect(model.missingThemes == [false: "gone", true: "lost"])
        model.selectTheme("aqua")
        model.selectDarkTheme(nil)
        #expect(model.missingThemes == [false: "gone", true: "lost"])
        await model.updateThumbnails()
        #expect(model.thumbnails["gone"] != nil && model.thumbnails["lost"] != nil)
        model.selectTheme("gone")
        #expect(model.lightThemeID == "gone")
        model.selectTheme("aqua")
        model.save()
        #expect(model.missingThemes.isEmpty)
    }

    /// What no row shows is said by the dot at 主题.
    @Test func editsOfThemesAreToldApart() throws {
        let fixture = try LooksFixture(.maxScribe)
        var model = fixture.model()
        model.set(Self.size, "30")
        let copy = model.lightThemeID
        model.save()
        model = fixture.model()
        #expect(!model.isThemeEdited)
        model.set(Self.size, "31")
        #expect(model.lightThemeID == copy && model.hasEdits && !model.isThemeEdited)
        model.revert()
        model.selectTheme("aqua")
        #expect(model.isThemeEdited)
        model.save()
        model = fixture.model()
        #expect(!model.isSelected(copy) && model.canDeleteCopy(copy))
        model.deleteCopy(copy)
        #expect(model.lightThemeID == "aqua" && model.hasEdits && model.isThemeEdited)
    }

    /// 转换 found the file changed: the page loads it again when it opens the
    /// next time, unless 撤销修改 has done so or there are edits by then.
    @Test(arguments: [false, true])
    func editsAfterARefusedConversionStay(isReverted: Bool) throws {
        let fixture = try LooksFixture(.maxSquirrel)
        let model = fixture.model()
        try Data("patch:\n  appearance/alpha: 0.9\n".utf8).write(to: fixture.user.appending(path: "scribe.custom.yaml"))
        model.convert()
        #expect(model.status?.isError == true)
        #expect(model.needsReload)
        if isReverted {
            model.revert()
            #expect(!model.needsReload)
        }
        model.set(Self.size, "30")
        model.reloadIfNeeded()
        #expect(model.hasEdits)
        #expect(model.row(Self.size).value == "30")
        // Without edits it still loads what the file has now.
        guard !isReverted else { return }
        model.set(Self.size, .scalar(fixture.model().row(Self.size).value))
        #expect(!model.hasEdits)
        model.reloadIfNeeded()
        #expect(!model.needsReload)
        #expect(model.row("appearance/alpha").value == "0.9")
    }

    @Test func rowsTheSchemaDecidesSayWhy() throws {
        let fixture = try LooksFixture(files: [
            "build/styled.schema.yaml": "schema:\n  schema_id: styled\nstyle:\n  font_point: 20\n  color_scheme: aqua\n",
        ])
        let model = fixture.model(schema: "styled", name: "样式方案")
        #expect(model.row(Self.size).lockReason == "当前方案「样式方案」自己设了这一项")
        #expect(model.row(LooksModel.themePath).lockReason == "当前方案「样式方案」自己设了这一项")
        #expect(model.lightThemeID == "aqua")
        #expect(model.row("appearance/corner_radius").lockReason == nil)
        model.setField(Self.size, text: "33")
        model.set(Self.size, "33")
        model.selectTheme("native")
        #expect(!model.hasEdits)
        #expect(model.row(Self.size).text == "20")
        // Typed before the schema was chosen: the field shows what is in effect.
        let before = fixture.model()
        #expect(before.row(Self.size).lockReason == nil)
        before.setField(Self.size, text: "33")
        try model.restore(#require(before.draft()))
        #expect(model.row(Self.size).text == "20")
        #expect(model.hasEdits)
    }

    private func olderDraft(_ name: String) throws -> LooksDraft {
        try JSONDecoder().decode(LooksDraft.self, from: Data(contentsOf: LooksFixture.repository
            .appending(path: "Tests/Fixtures/config/settings-0.2.8/\(name).json")))
    }

    /// Drafts as 0.2.8 wrote them when an update replaced the open window.
    @Test func draftsOfTheLastVersionTakeEffect() throws {
        // Edits of keys the theme sets, which 0.2.8 kept but could not show.
        let rimeIce = try LooksFixture(.rimeIce)
        var model = rimeIce.model()
        try model.restore(olderDraft("draft-owned"))
        #expect(model.row(Self.size).text == "26")
        #expect(model.preview?.light.candidateFont.pointSize == 26)
        #expect(model.preview?.dark?.candidateFont.pointSize == 26)
        #expect(model.preview?.light.inlinePreedit == false)
        #expect(model.copyNotice != nil)
        #expect(model.invalidFields.map(\.title) == ["行距"])
        #expect(model.row("appearance/line_spacing").text == "2x")
        model.setField("appearance/line_spacing", text: "2")
        model.save()
        #expect(model.status?.isError == false)
        #expect(rimeIce.model().row(Self.size).value == "26")

        // Single values of saved copies.
        let draft = try olderDraft("draft-copies")
        let copies = try LooksFixture(files: ["scribe.custom.yaml": #require(draft.original)])
        model = copies.model()
        try model.restore(draft)
        #expect(model.row(Self.size).value == "28")
        #expect(model.row(Self.size).darkValue == nil)
        #expect(model.copyNotice == nil)
        let next = copies.model()
        try next.restore(#require(model.draft()))
        #expect(next.draft() == model.draft())
        next.save()
        #expect(next.status?.isError == false)
        #expect(copies.model().row(Self.size).value == "28")
    }

    @Test func thumbnailsShowEveryThemeAndOutliveASelection() async throws {
        let model = try LooksFixture(.maxScribe).model()
        await model.updateThumbnails()
        #expect(Set(model.thumbnails.keys) == Set(model.themes.map(\.id)))
        #expect(model.thumbnails["wechat"] == model.preview)
        #expect(model.thumbnails["native"]?.light.isNative == true)
        let version = model.thumbnailVersion
        model.selectTheme("aqua")
        #expect(model.thumbnailVersion == version)
        model.set("appearance/line_spacing", "13")
        #expect(model.thumbnailVersion != version)
        await model.updateThumbnails()
        #expect(model.thumbnails[model.lightThemeID]?.light.lineSpacing == 13)
    }
}

private extension ConfigNode {
    var themes: [String: ConfigNode] {
        guard case .map(let root) = self, case .map(let themes)? = root["themes"] else { return [:] }
        return themes
    }

    var scalarText: String? { if case .scalar(let text) = self { text } else { nil } }
}
