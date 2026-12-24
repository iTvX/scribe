import Foundation
@testable import ScribeConfig
import Testing

struct AppearanceEditsTests {
    static let settings = AppearanceSettings(
        squirrel: ["style": ["font_point": "16.0", "color_scheme": "native", "candidate_list_layout": "stacked"]],
        scribe: ["appearance": ["layout": "linear", "corner_radius": "4"]],
        customKeys: ["appearance/layout", "appearance"]
    )

    @Test func writesNumbersMinimally() {
        #expect(AppearanceEdits.number(16) == "16")
        #expect(AppearanceEdits.number(12.0) == "12")
        #expect(AppearanceEdits.number(0.85) == "0.85")
        #expect(AppearanceEdits.number(1.5) == "1.5")
        #expect(AppearanceEdits.number(-2) == "-2")
        #expect(AppearanceEdits.number(-0.0) == "0")
        #expect(AppearanceEdits.flag(true) == "true")
        #expect(AppearanceEdits.flag(false) == "false")
    }

    @Test func resetRemovesOwnEntriesOnly() {
        var edits = AppearanceEdits()
        edits.reset("appearance/layout", loaded: Self.settings)
        #expect(edits.changes == [.remove("appearance/layout")])
        #expect(edits.pending == ["appearance/layout": nil])
        #expect(Self.settings.appearance(with: edits.pending).light.layout == .stacked)
        #expect(Self.settings.appearance().light.layout == .linear)
        edits.drop("appearance/layout")

        // Inside the `appearance` entry, or not in the file: nothing to remove.
        edits.stage("appearance/corner_radius", "8")
        edits.reset("appearance/corner_radius", loaded: Self.settings)
        edits.reset("appearance/font/size", loaded: Self.settings)
        #expect(edits.isEmpty)
    }

    @Test func pathsAreEditedInPlace() {
        let pending: [String: ConfigNode?] = ["appearance/font/size": "20", "appearance/corner_radius": nil, "appearance/padding/horizontal": "3"]
        #expect(Self.settings.scribe(with: pending) == ["appearance": [
            "layout": "linear",
            "font": ["size": "20"],
            "padding": ["horizontal": "3"],
        ]])
    }

    @Test func tellsWhereValuesComeFrom() {
        #expect(Self.settings.provenance(of: "appearance/layout") == .ownEntry)
        #expect(Self.settings.provenance(of: "appearance/corner_radius") == .insideEntry("appearance"))
        #expect(AppearanceSettings(squirrel: [:], scribe: [:]).provenance(of: "appearance/layout") == .squirrelOrDefault)
    }
}
