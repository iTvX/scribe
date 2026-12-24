import ScribeConfig
import SwiftUI

/// 外观: the candidate window's themes, layout, text and sizes, saved to
/// scribe.custom.yaml. Each control shows the effective value with the
/// pending edits applied, and is disabled where the current schema decides.
struct LooksView: View {
    var model: LooksModel
    @State private var showingConversion = false
    @State private var showsDetails = false
    /// The lower cards come a moment after the first frame: nobody sees them
    /// yet, and making their controls takes a third of the time to open.
    @State private var showsLowerCards = false
    @State private var isPointerOverSettings = false
    @State private var layout = PinnedLayout()
    @State private var focus = LooksFocus()
    /// Which mode the gallery and a narrow preview show; nil is the Mac's own
    /// until one is chosen.
    @State private var chosenMode: Bool?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isDark = Binding(get: { chosenMode ?? (colorScheme == .dark) }, set: { chosenMode = $0 })
        SettingsPageView(title: "外观", subtitle: "选一个喜欢的主题，或把细节调成自己的样子。") {
            if let settings = model.settings {
                VStack(spacing: 0) {
                    LooksPinned(model: model, isDark: isDark, layout: layout, isHeld: isPointerOverSettings)
                    ScrollViewReader { scroll in
                        SettingsScroll(isBelowPinned: true) {
                            if !settings.diagnostics.isEmpty { DiagnosticsCard(diagnostics: settings.diagnostics) }
                            ThemeSection(model: model, isDark: isDark).background(PinnedScroll(model: model, layout: layout))
                            WindowSection(model: model)
                            if showsLowerCards {
                                TextSection(model: model)
                                SizeSection(model: model, isExpanded: $showsDetails)
                                if let offer = model.conversionOffer {
                                    ConversionBanner(model: model, offer: offer) { showingConversion = true }
                                }
                            }
                        }
                        .onHover { isPointerOverSettings = $0 }
                        .onChange(of: focus.turn) {
                            guard let path = focus.path else { return }
                            withAnimation(reduceMotion ? nil : .default) {
                                scroll.scrollTo(path, anchor: focus.isOpening ? nil : .center)
                            }
                        }
                    }
                }
            } else if let error = model.loadError {
                LoadErrorView(message: error, file: model.readOnlyFile, reload: model.reload)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } bar: {
            if model.settings != nil {
                SaveBar(
                    status: model.status, readOnlyReason: model.readOnlyReason, readOnlyFile: model.readOnlyFile,
                    hasEdits: model.hasEdits, reload: model.reload, revert: model.revert, save: save)
            }
        }
        .environment(focus)
        .task {
            await Task.yield()
            showsLowerCards = true
        }
        .onAppear(perform: model.reloadIfNeeded)
        .sheet(isPresented: $showingConversion) {
            if let offer = model.conversionOffer {
                ConversionSheet(
                    offer: offer, cancel: { showingConversion = false },
                    convert: {
                        showingConversion = false
                        model.convert()
                    })
            }
        }
    }

    /// A save that a field keeps from happening leads to that field.
    private func save() {
        model.save()
        guard let field = model.invalidFields.first else { return }
        if model.invalidFields.contains(where: SizeSection.fields.contains) { showsDetails = true }
        focus.request(field.path)
    }
}

private struct DiagnosticsCard: View {
    var diagnostics: [ConfigDiagnostic]

    var body: some View {
        SettingsCard(title: "有设置需要检查", spacing: 8) {
            ForEach(diagnostics, id: \.path) { diagnostic in
                SettingsNotice(text: LooksModel.message(for: diagnostic)).font(.callout).textSelection(.enabled)
            }
        }
    }
}
