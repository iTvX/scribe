import CoreGraphics

/// Which candidate a point in the panel means.
///
/// The candidates share the panel between them: rows and lines meet halfway,
/// and so do neighbours on a line, so whatever looks like a candidate is one.
/// Only the rest of a line that ends early belongs to nobody. Squirrel answers
/// on the text alone, which is about half of the panel.
///
/// Points are in text container coordinates, like the segments.
struct CandidateCells {
    /// A line of text or, in the stacked layout, a whole row.
    private struct Line {
        var parts: [(candidate: Int, segment: CGRect)]
        /// Where the next line takes over.
        var bottom = CGFloat.infinity
        /// How far the last candidate reaches.
        var right = CGFloat.infinity
    }

    private var lines: [Line] = []

    /// The cells in a panel with room for lines of `width`.
    init(_ text: PanelTextGeometry, linear: Bool, width: CGFloat) {
        for (index, candidate) in text.candidates.enumerated() {
            for segment in candidate.segments {
                // Segments on one line can start at different heights: where
                // a wrapped candidate goes on, TextKit makes it taller.
                if let previous = lines.last?.parts.last, linear ? segment.midY < previous.segment.maxY : previous.candidate == index {
                    lines[lines.count - 1].parts.append((index, segment))
                } else {
                    lines.append(Line(parts: [(index, segment)]))
                }
            }
        }
        for index in lines.indices {
            let parts = lines[index].parts
            let next = index + 1 < lines.count ? lines[index + 1].parts : []
            if let top = next.map(\.segment.minY).min(), let bottom = parts.map(\.segment.maxY).max() {
                lines[index].bottom = (bottom + top) / 2
            }
            // A candidate that goes on in the next line has all of this one.
            if linear, parts.last?.candidate != next.first?.candidate, let end = parts.map(\.segment.maxX).max(), end + text.separatorWidth < width {
                lines[index].right = end + text.separatorWidth
            }
        }
    }

    /// The candidate nearest to `point` on its line.
    func candidate(at point: CGPoint) -> Int? {
        guard let line = lines.first(where: { point.y < $0.bottom }), point.x < line.right else { return nil }
        func distance(to segment: CGRect) -> CGFloat {
            max(segment.minX - point.x, point.x - segment.maxX)
        }
        return line.parts.min { distance(to: $0.segment) < distance(to: $1.segment) }?.candidate
    }
}
