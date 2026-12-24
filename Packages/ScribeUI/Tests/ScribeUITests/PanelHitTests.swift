import AppKit
import ScribeConfig
import ScribeCore
@testable import ScribeUI
import Testing

/// How the candidates share the panel, with text placed by hand.
@Suite struct CandidateCellsTests {
    private func cells(_ candidates: [[CGRect]], linear: Bool, width: CGFloat) -> CandidateCells {
        CandidateCells(
            PanelTextGeometry(candidates: candidates.map { PanelTextGeometry.Candidate(segments: $0) }, separatorWidth: 10),
            linear: linear,
            width: width
        )
    }

    private func text(_ x: ClosedRange<CGFloat>, _ y: ClosedRange<CGFloat>) -> CGRect {
        CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
    }

    /// The second row wraps.
    @Test func rowsMeetHalfwayAndReachTheEdges() {
        let cells = cells([
            [text(0...40, 0...20)],
            [text(0...100, 25...45), text(15...60, 45...65)],
            [text(0...30, 70...90)],
        ], linear: false, width: 100)
        func candidates(x: CGFloat) -> [Int?] {
            [-50, 10, 22, 23, 44, 46, 67, 68, 80, 500].map { cells.candidate(at: CGPoint(x: x, y: $0)) }
        }
        for x: CGFloat in [-20, 10, 99, 300] {
            #expect(candidates(x: x) == [0, 0, 0, 1, 1, 1, 1, 2, 2, 2])
        }
    }

    @Test func neighboursOnALineMeetHalfway() {
        let cells = cells([[text(0...30, 0...20)], [text(40...80, 0...20)], [text(90...120, 0...20)]], linear: true, width: 120)
        let candidates = [-20, 15, 34, 36, 60, 84, 86, 119, 300].map { cells.candidate(at: CGPoint(x: $0, y: 500)) }
        #expect(candidates == [0, 0, 0, 1, 1, 1, 2, 2, 2])
    }

    /// The first line ends early because the third candidate did not fit.
    @Test func theRestOfAShortLineIsNobodys() {
        let cells = cells([[text(0...30, 0...20)], [text(40...80, 0...20)], [text(0...150, 25...45)]], linear: true, width: 150)
        #expect([79, 89, 91, 150].map { cells.candidate(at: CGPoint(x: $0, y: 10)) } == [1, 1, nil, nil])
        #expect([0, 149, 200].map { cells.candidate(at: CGPoint(x: $0, y: 23)) } == [2, 2, 2])
    }

    /// The second candidate starts at the end of the first line and goes on
    /// in the next, whose first segment TextKit makes taller.
    @Test func aWrappedCandidateOwnsAllItsLines() {
        let cells = cells([
            [text(0...30, 0...20)],
            [text(40...90, 0...20), text(0...60, 20...45)],
            [text(70...95, 25...45)],
        ], linear: true, width: 120)
        #expect([10, 34, 36, 89, 119].map { cells.candidate(at: CGPoint(x: $0, y: 10)) } == [0, 0, 1, 1, 1])
        #expect([-5, 59, 64, 66, 104, 106].map { cells.candidate(at: CGPoint(x: $0, y: 30)) } == [1, 1, 1, 2, 2, nil])
    }

    /// An empty candidate is a point on its line, and still has a cell.
    @Test func emptyCandidatesHaveCells() {
        let line = cells([[text(0...30, 0...20)], [text(40...40, 0...20)], [text(50...80, 0...20)]], linear: true, width: 80)
        #expect([34, 36, 44, 46].map { line.candidate(at: CGPoint(x: $0, y: 10)) } == [0, 1, 1, 2])
        let rows = cells([[text(0...30, 0...20)], [text(0...0, 25...45)]], linear: false, width: 30)
        #expect([22, 23, 90].map { rows.candidate(at: CGPoint(x: 25, y: $0)) } == [0, 1, 1])
    }

    @Test(arguments: [false, true]) func withoutCandidatesNothingIsThere(linear: Bool) {
        #expect(cells([], linear: linear, width: 100).candidate(at: CGPoint(x: 10, y: 10)) == nil)
    }
}

/// What the points of a panel mean, sampled with real text.
@MainActor
@Suite struct PanelHitTests {
    struct Panel: Sendable, CustomTestStringConvertible {
        var style: [String: String]
        var texts: [String]
        var preedit: String?
        var testDescription: String
    }

    /// Every layout with every kind of content. The wrapped texts are longer
    /// than a line in horizontal and in vertical text.
    nonisolated static let panels: [Panel] = {
        let long = String(repeating: "中华人民共和国", count: 9)
        let contents: [(String, [String])] = [
            ("short", ["中", "中书", "a"]),
            ("wrapped", ["中书", long, "国", long, "中"]),
            ("empty", ["", "中", "", "国", ""]),
        ]
        var panels: [Panel] = []
        for layout in ["stacked", "linear"] {
            for orientation in ["horizontal", "vertical"] {
                for (name, texts) in contents {
                    let style = ["candidate_list_layout": layout, "text_orientation": orientation]
                    let description = "\(layout) \(orientation) \(name)"
                    panels.append(Panel(style: style, texts: texts, testDescription: description))
                    panels.append(Panel(
                        style: style.merging(["show_paging": "true"]) { $1 },
                        texts: texts,
                        preedit: "zhong shu",
                        testDescription: "\(description), preedit and arrows"
                    ))
                }
            }
        }
        return panels
    }()

    /// `panel` with row `highlighted` highlighted, laid out as the window
    /// lays it out.
    private func view(_ panel: Panel, highlighted: Int) throws -> PanelView {
        let theme = PanelTheme(SnapshotCases.shared.theme(scheme: "aqua", style: panel.style), palette: Fixtures.lightPalette)
        let snapshot = CandidateSnapshot(entries: Fixtures.entries(panel.texts), highlightedIndex: highlighted, pageNumber: 1, isLastPage: false)
        let text = try #require(PanelText(Fixtures.content(snapshot, preedit: panel.preedit), theme: theme))
        let view = PanelView()
        let sizing = view.update(text, theme: theme, screen: PanelRenderer.referenceScreen)
        view.frame = CGRect(origin: .zero, size: PanelView.viewSize(for: sizing.size, vertical: theme.vertical))
        return view
    }

    /// Points all over `view` and a little around it, row by row. The rows
    /// are close enough for the narrowest strip, half a line spacing.
    private func samples(of view: PanelView) -> [[CGPoint]] {
        stride(from: view.bounds.minY - 4.5, to: view.bounds.maxY + 5, by: 2).map { y in
            stride(from: view.bounds.minX - 4.5, to: view.bounds.maxX + 5, by: 7).map { x in CGPoint(x: x, y: y) }
        }
    }

    @Test(arguments: panels)
    func everyPointThatLooksLikeACandidateIsOne(_ panel: Panel) throws {
        var wrong: [String] = []
        for highlighted in panel.texts.indices {
            let view = try view(panel, highlighted: highlighted)
            let theme = try #require(view.theme)
            let shapes = try #require(view.shapes)
            let highlight = try #require(shapes.highlightedCandidate)
            for row in samples(of: view) {
                var first: PanelHit?
                var line: [Int?] = []
                for point in row {
                    let hit = view.hit(at: point)
                    let inPanel = CGPoint(x: point.x - theme.pagingOffset, y: point.y)
                    guard shapes.background.contains(inPanel) else {
                        if hit.candidate != nil || hit.preeditIndex != nil { wrong.append("outside the panel, \(point): \(hit)") }
                        continue
                    }
                    if highlight.contains(inPanel) {
                        if hit != PanelHit(candidate: highlighted) { wrong.append("in the highlight of \(highlighted), \(point): \(hit)") }
                    } else if inPanel.y < shapes.preeditRect.maxY {
                        if hit.candidate != nil { wrong.append("beside the preedit, \(point): \(hit)") }
                        continue
                    } else {
                        line.append(hit.candidate)
                    }
                    first = first ?? hit
                }
                // No holes, but for the rest of a line that ends early.
                let end = line.firstIndex(of: nil) ?? line.endIndex
                if first?.candidate == nil && first != nil { wrong.append("nothing at the start of the line, \(row[0].y)") }
                if !line[end...].allSatisfy({ $0 == nil }) { wrong.append("a hole, \(row[0].y)") }
                if !theme.linear && end < line.endIndex { wrong.append("a row that ends early, \(row[0].y)") }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.count) points, such as \(wrong.prefix(5))")
    }

    /// Whatever is highlighted, a candidate's own text is that candidate.
    @Test(arguments: panels.filter { $0.texts.count == 3 })
    func theTextOfACandidateIsTheCandidate(_ panel: Panel) throws {
        for highlighted in panel.texts.indices {
            let view = try view(panel, highlighted: highlighted)
            for index in panel.texts.indices {
                let rect = try #require(view.textRect(ofCandidate: index)).insetBy(dx: 0.5, dy: 0.5)
                for point in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.maxY)] {
                    #expect(view.hit(at: point) == PanelHit(candidate: index), "\(index) with \(highlighted) highlighted, \(point)")
                }
            }
        }
    }

    /// The mouse highlights what it is on; a click there must select the same.
    @Test(arguments: panels)
    func highlightingWhatThePointIsOnKeepsItThere(_ panel: Panel) throws {
        let views = try panel.texts.indices.map { try view(panel, highlighted: $0) }
        var wrong: [CGPoint] = []
        for point in samples(of: views[0]).joined() {
            let candidates = Set(views.compactMap { $0.hit(at: point).candidate })
            if !candidates.allSatisfy({ views[$0].hit(at: point).candidate == $0 }) { wrong.append(point) }
        }
        #expect(wrong.isEmpty, "\(wrong.count) points, such as \(wrong.prefix(5))")
    }

    /// A line that ends early does not reach across the panel: about one gap
    /// after its last candidate nothing is there.
    @Test func theSpaceAfterAShortLineSelectsNothing() throws {
        let preedit = "zhong hua ren min gong he guo zhong hua ren min"
        let view = try view(Panel(style: ["candidate_list_layout": "linear"], texts: ["中", "国"], preedit: preedit, testDescription: ""), highlighted: 0)
        let last = try #require(view.textRect(ofCandidate: 1))
        let gap = try #require(view.text).separatorWidth
        #expect(view.bounds.maxX > last.maxX + 3 * gap)
        #expect(view.hit(at: CGPoint(x: last.maxX + gap - 1, y: last.midY)).candidate == 1)
        #expect(view.hit(at: CGPoint(x: last.maxX + gap + 1, y: last.midY)) == PanelHit())
        #expect(view.hit(at: CGPoint(x: view.bounds.maxX - 10, y: last.midY)) == PanelHit())
    }

    /// The shapes are kept between updates; a new text or size needs new ones.
    @Test func hitsFollowTheTextAndTheSize() throws {
        let view = try view(Panel(style: [:], texts: ["中", "国", "人"], testDescription: ""), highlighted: 0)
        let bottom = CGPoint(x: view.bounds.midX, y: view.bounds.maxY - 3)
        #expect(view.hit(at: bottom).candidate == 2)

        let theme = try #require(view.theme)
        let single = try #require(PanelText(Fixtures.content(CandidateSnapshot(entries: Fixtures.entries(["中"]))), theme: theme))
        _ = view.update(single, theme: theme, screen: PanelRenderer.referenceScreen)
        #expect(view.hit(at: bottom).candidate == 0)

        view.setFrameSize(CGSize(width: view.frame.width, height: 20))
        #expect(view.hit(at: bottom) == PanelHit())
    }
}
