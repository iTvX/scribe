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
        /// The names in the user's language; nil until they are first needed.
        var usual: Set<String>?
        /// Those in all languages, and those of the fonts macOS keeps out of
        /// its lists. AppKit finds 宋体-简 on an English Mac and Times on any,
        /// but reading every font for that takes time and memory, so only a
        /// name that is not among the usual ones makes it necessary.
        var all: Set<String>?
        var changes = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let findUsual: @Sendable () -> Set<String>
    private let findAll: @Sendable (_ usual: Set<String>) -> Set<String>

    /// Tests pass names of their own, in lower case.
    init(
        usual: @escaping @Sendable () -> Set<String> = { InstalledFontNames.usualNames() },
        all: @escaping @Sendable (_ usual: Set<String>) -> Set<String> = { InstalledFontNames.allNames(besides: $0) }
    ) {
        (findUsual, findAll) = (usual, all)
        let changed = Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String)
        NotificationCenter.default.addObserver(forName: changed, object: nil, queue: nil) { [weak self] _ in self?.fontsChanged() }
    }

    /// Finds the usual names ahead of the first question.
    func prepare() {
        state.withLock { if $0.usual == nil { $0.usual = findUsual() } }
    }

    /// Upper and lower case are the same, as they are to AppKit. Names with a
    /// dot in front, such as .AppleSystemUIFont, are the system's own and in
    /// no list, and it has them all.
    ///
    /// `whole` is the entry that a family's name was taken from. Many are the
    /// name of a font, as PingFangSC-Regular is, and then the family, here
    /// PingFangSC, does not have to be looked for among all names.
    func contains(_ name: String, partOf whole: String? = nil) -> Bool {
        if name.hasPrefix(".") { return true }
        let name = name.lowercased()
        return state.withLock { state in
            let usual = state.usual ?? findUsual()
            state.usual = usual
            if usual.contains(name) { return true }
            if let whole, usual.contains(whole.lowercased()) { return false }
            let all = state.all ?? findAll(usual)
            state.all = all
            return all.contains(name)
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
            let (needed, neededAll) = state.withLock { ($0.usual != nil && $0.changes == change, $0.all != nil) }
            guard needed else { return }
            let usual = findUsual()
            let all = neededAll ? findAll(usual) : nil
            state.withLock { ($0.usual, $0.all) = (usual, all) }
        }
    }

    private static var fonts: [CTFontDescriptor] {
        let all = CTFontCollectionCreateFromAvailableFonts(nil)
        return CTFontCollectionCreateMatchingFontDescriptors(all) as? [CTFontDescriptor] ?? []
    }

    /// The fonts that come with macOS and are not in `fonts`, among them
    /// Times, Courier and some of Hiragino.
    private static func unlistedFonts(besides usual: Set<String>) -> [CTFontDescriptor] {
        FileManager.default.urls(for: .libraryDirectory, in: .systemDomainMask)
            .compactMap { FileManager.default.enumerator(at: $0.appending(path: "Fonts"), includingPropertiesForKeys: nil) }
            .flatMap { $0.compactMap { $0 as? URL } }
            .flatMap { file in
                // Most are in the lists; the pool lets go of those at once.
                autoreleasepool {
                    let fonts = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor] ?? []
                    return fonts.filter { font in
                        guard let name = CTFontDescriptorCopyAttribute(font, kCTFontNameAttribute) as? String else { return false }
                        return !name.hasPrefix(".") && !usual.contains(name.lowercased())
                    }
                }
            }
    }

    /// Takes some 30 ms.
    static func usualNames() -> Set<String> {
        var names = Set<String>()
        for font in fonts {
            for attribute in [kCTFontFamilyNameAttribute, kCTFontNameAttribute, kCTFontDisplayNameAttribute] {
                if let name = CTFontDescriptorCopyAttribute(font, attribute) as? String { names.insert(name.lowercased()) }
            }
        }
        return names
    }

    /// Takes some 80 ms.
    static func allNames(besides usual: Set<String>) -> Set<String> {
        struct Language: Hashable { var platform, language: Int }
        var names = Set<String>()
        for font in fonts + unlistedFonts(besides: usual) {
            let records = FontNameTable(CTFontCreateWithFontDescriptor(font, 13, nil)).records
            for records in Dictionary(grouping: records, by: { Language(platform: $0.platform, language: $0.language) }).values {
                func name(_ kind: Int) -> String? { records.first { $0.kind == kind }?.name }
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
