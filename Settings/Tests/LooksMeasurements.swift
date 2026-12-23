import AppKit
import ScribeConfig
import SwiftUI
import Testing

/// How long one edit on the 外观 page keeps the main thread busy. Prints
/// numbers and never fails on them; run with TEST_RUNNER_SCRIBE_MEASURE=1.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SCRIBE_MEASURE"] != nil))
struct LooksMeasurements {
    /// CPU time of this thread, so other work on the Mac counts less.
    static func milliseconds(_ body: () -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
    }

    static func report(_ name: String, _ times: [Double]) {
        let sorted = times.sorted()
        print("MEASURE " + name + String(format: ": median %.2f ms, best %.2f, worst %.2f, n=%d", sorted[sorted.count / 2], sorted[0], sorted.last!, sorted.count))
    }

    /// Everything the page's views read after an edit, at least as often as they read it.
    static func readPage(_ model: LooksModel) {
        _ = model.preview
        for path in LooksField.all.map(\.path) + [LooksModel.themePath, LooksModel.darkThemePath] {
            for _ in 0..<6 { _ = model.row(path) }
        }
        for _ in 0..<6 { _ = model.themes }
        for _ in 0..<2 { _ = model.copyNotice; _ = model.canDeleteCopy(model.lightThemeID) }
        _ = model.conversionOffer
        _ = model.hasEdits
    }

    static let edits: [(String, @MainActor (LooksModel, Int) -> Void)] = [
        ("opacity", { $0.set("appearance/alpha", AppearanceEdits.number(Double(30 + $1) / 100)) }),
        ("font size", { $0.setField("appearance/font/size", text: "\(20 + $1)") }),
        ("font name", { $0.setField("appearance/font/face", text: String(repeating: "P", count: $1 + 1)) }),
        ("theme", { $0.selectTheme(["scribe_blue", "aqua", "scribe_vermilion", "native"][$1 % 4]) }),
        // The preview grows and shrinks, and everything below moves.
        ("height of the preview", { $0.setField("appearance/font/size", text: $1 % 2 == 0 ? "13" : "40") }),
    ]

    @Test(arguments: LooksSample.allCases) func modelAndReads(_ sample: LooksSample) throws {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        let fixture = try LooksFixture(sample)
        for (name, edit) in Self.edits {
            let model = fixture.model()
            let times = (0..<30).map { step in Self.milliseconds { edit(model, step); Self.readPage(model) } }
            // The first edit may make copies of the themes.
            Self.report("model \(sample.rawValue) \(name), first", [times[0]])
            Self.report("model \(sample.rawValue) \(name)", Array(times.dropFirst()))
        }
    }

    /// Away from the main thread, so this is only how long the pictures take.
    @Test(arguments: LooksSample.allCases) func thumbnails(_ sample: LooksSample) throws {
        let fixture = try LooksFixture(sample)
        let gallery = AppearanceEditor(settings: try #require(fixture.model().settings)).gallery
        let ids = fixture.model().themes.map(\.id)
        let times = (0..<10).map { _ in Self.milliseconds { for id in ids { _ = gallery.appearance(of: id) } } }
        Self.report("thumbnails \(sample.rawValue), \(ids.count) themes", times)
    }

    /// From a click on 外观 until its first frame, and until every tile that
    /// shows has its picture.
    @Test(arguments: LooksSample.allCases) func opening(_ sample: LooksSample) async throws {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        _ = NSApplication.shared
        let fixture = try LooksFixture(sample)
        var frames: [Double] = [], longest: [Double] = [], all: [Double] = []
        for _ in 0..<8 {
            let model = fixture.model()
            let window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 832, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let start = ContinuousClock.now
            func passed(since time: ContinuousClock.Instant) -> Double { (ContinuousClock.now - time) / .milliseconds(1) }
            let view = NSHostingView(rootView: LooksView(model: model))
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            CATransaction.flush()
            frames.append(passed(since: start))
            var last = ContinuousClock.now, gap = 0.0
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            // The last tile of the first rows is drawn last.
            let tiles = ThemeTiles.all(model.themes, shipped: model.settings?.shippedThemeIDs ?? [], isDark: isDark)
            while tiles.prefix(8).contains(where: { model.themePictures.picture(of: $0.id, isDark: isDark).image == nil }), passed(since: start) < 3000 {
                try await Task.sleep(for: .milliseconds(1))
                view.layoutSubtreeIfNeeded()
                gap = max(gap, passed(since: last))
                last = .now
            }
            all.append(passed(since: start))
            longest.append(gap)
            window.contentView = nil
            window.close()
        }
        Self.report("opening \(sample.rawValue), first frame", frames)
        Self.report("opening \(sample.rawValue), every tile", all)
        Self.report("opening \(sample.rawValue), longest wait of the main thread after that", longest)
    }

    @Test(arguments: LooksSample.allCases) func page(_ sample: LooksSample) throws {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
        _ = NSApplication.shared
        let fixture = try LooksFixture(sample)
        for (name, edit) in Self.edits {
            let model = fixture.model()
            let window = NSWindow(contentRect: .init(x: -20000, y: -20000, width: 832, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = NSHostingView(rootView: LooksView(model: model))
            window.contentView = view
            for _ in 0..<5 { view.layoutSubtreeIfNeeded(); RunLoop.main.run(until: .now + 0.03) }
            let times = (0..<20).map { step in
                Self.milliseconds {
                    edit(model, step)
                    RunLoop.main.run(mode: .default, before: .now)
                    view.layoutSubtreeIfNeeded()
                    CATransaction.flush()
                }
            }
            Self.report("page \(sample.rawValue) \(name)", Array(times.dropFirst()))
            window.contentView = nil
            window.close()
        }
    }
}
