import CoreText
import Foundation
import os

/// Every name that an installed font answers to.
///
/// AppKit is asked only for these. For a font that macOS offers to download,
/// such as STHeiti, it puts up a dialog and waits for the answer, which would
/// stop the candidate window at a key, or the settings page while a name is
/// typed.
final class InstalledFontNames: Sendable {
    static let shared = InstalledFontNames()

    private struct State {
        /// Nil until they are first needed.
        var names: Set<String>?
        var changes = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    private init() {
        let changed = Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String)
        NotificationCenter.default.addObserver(forName: changed, object: nil, queue: nil) { [weak self] _ in self?.fontsChanged() }
    }

    /// Upper and lower case are the same, as they are to AppKit.
    func contains(_ name: String) -> Bool {
        state.withLock { state in
            let names = state.names ?? Self.find()
            state.names = names
            return names.contains(name.lowercased())
        }
    }

    /// The old names do until the new ones are there. Fonts are often
    /// installed several at a time, so it waits for the last one.
    private func fontsChanged() {
        let change = state.withLock { state in
            state.changes += 1
            return state.changes
        }
        Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(for: .seconds(1))
            guard state.withLock({ $0.names != nil && $0.changes == change }) else { return }
            let names = Self.find()
            state.withLock { $0.names = names }
        }
    }

    /// Takes some 60 ms. The names in the user's language are not enough:
    /// AppKit finds 宋体-简 on an English Mac too.
    static func find() -> Set<String> {
        var names = Set<String>()
        let fonts = CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionCreateFromAvailableFonts(nil)) as? [CTFontDescriptor]
        for font in fonts ?? [] {
            for attribute in [kCTFontFamilyNameAttribute, kCTFontNameAttribute, kCTFontDisplayNameAttribute] {
                if let name = CTFontDescriptorCopyAttribute(font, attribute) as? String { names.insert(name.lowercased()) }
            }
            struct Language: Hashable { var platform, language: Int }
            let records = FontNameTable(CTFontCreateWithFontDescriptor(font, 13, nil)).records
            for of in Dictionary(grouping: records, by: { Language(platform: $0.platform, language: $0.language) }).values {
                func name(_ kind: Int) -> String? { of.first { $0.kind == kind }?.name }
                names.formUnion([1, 4, 6, 16, 18].compactMap(name).map { $0.lowercased() })
                // Not every font has its full names, and AppKit puts them together.
                for (family, style) in [(name(1), name(2)), (name(16), name(17))] {
                    if let family, let style { names.insert("\(family) \(style)".lowercased()) }
                }
            }
        }
        return names
    }
}
