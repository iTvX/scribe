import AppKit
import ScribeConfig
import Testing

@testable import ScribeUI

struct InstalledFontNamesTests {
    /// macOS offers STHeiti for download: a lookup would put up a dialog and
    /// wait for it. So this test does not look it up either.
    @Test func namesOfFontsThatAreNotInstalledAreNotLookedUp() {
        let installed: Set = ["pingfang sc", "helvetica"]
        var asked: [String] = []
        func find(_ descriptor: NSFontDescriptor) -> NSFont? {
            asked += [NSFontDescriptor.AttributeName.family, .name].compactMap { descriptor.fontAttributes[$0] as? String }
            return NSFont.systemFont(ofSize: 13)
        }
        let faces = FontFace.list(squirrel: "STHeiti,STHeiti-Light, PingFang SC,Helvetica-Bold,STSong")
        let fonts = PanelTheme.fonts(faces, isInstalled: { installed.contains($0.lowercased()) }, find: find)
        #expect(asked == ["PingFang SC", "Helvetica"])
        #expect(fonts.count == 2)
    }

    /// AppKit finds a font by each of these names, whatever language the Mac
    /// is in, so leaving one out would take the font away from its users.
    @Test func everyNameThatAppKitKnowsIsThere() throws {
        let names = InstalledFontNames.shared
        for name in ["PingFang SC", "pingfang sc", "PingFangSC-Semibold", "PingFang SC Semibold", "苹方-简", "苹方-简 中粗体", "Helvetica Neue Bold"] {
            #expect(names.contains(name), "\(name)")
            #expect(CandidatePreview.fontName(for: FontFace(name: name))?.hasPrefix(name.hasPrefix("H") ? "HelveticaNeue" : "PingFangSC") == true, "\(name)")
        }
        #expect(!names.contains("没有这个字体") && !names.contains(""))
        let fonts = try #require(CTFontCollectionCreateMatchingFontDescriptors(CTFontCollectionCreateFromAvailableFonts(nil)) as? [CTFontDescriptor])
        for font in fonts {
            for attribute in [kCTFontFamilyNameAttribute, kCTFontNameAttribute, kCTFontDisplayNameAttribute] {
                let name = try #require(CTFontDescriptorCopyAttribute(font, attribute) as? String)
                #expect(names.contains(name), "\(name)")
            }
        }
    }

    @Test func readsTheNamesInEveryLanguage() throws {
        let table = FontNameTable(try #require(NSFont(name: "PingFangSC-Regular", size: 13)))
        #expect(table.records.contains { $0.platform == 3 && $0.language == 0x804 && $0.name == "苹方-简" })
        #expect(table.records.contains { $0.kind == 6 && $0.name == "PingFangSC-Regular" })
    }
}
