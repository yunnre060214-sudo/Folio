import Foundation

/// Canonical UTF-16 offsets, independent of pagination, appearance, and chapter titles.
/// A chapter is read only when its entire interval has been covered by settled pages.
struct ChapterReadCoverage: Codable, Equatable, Sendable {
    struct Span: Codable, Equatable, Sendable {
        let start: Int
        let end: Int
    }

    private(set) var spans: [Span] = []

    func contains(_ span: Span) -> Bool {
        guard span.start >= 0, span.end > span.start else { return false }
        let index = firstEnding(atLeast: span.end)
        return index < spans.count && spans[index].start <= span.start
    }

    func overlaps(_ span: Span) -> Bool {
        guard span.start >= 0, span.end > span.start else { return false }
        let index = firstEnding(atLeast: span.start + 1)
        return index < spans.count && spans[index].start < span.end
    }

    @discardableResult
    mutating func insert(_ span: Span) -> Bool {
        guard span.start >= 0, span.end > span.start, !contains(span) else { return false }
        let first = firstEnding(atLeast: span.start)
        var last = first
        var start = span.start
        var end = span.end
        while last < spans.count, spans[last].start <= end {
            start = min(start, spans[last].start)
            end = max(end, spans[last].end)
            last += 1
        }
        spans.replaceSubrange(first..<last, with: [Span(start: start, end: end)])
        return true
    }

    private func firstEnding(atLeast offset: Int) -> Int {
        var low = 0
        var high = spans.count
        while low < high {
            let middle = low + (high - low) / 2
            if spans[middle].end < offset { low = middle + 1 }
            else { high = middle }
        }
        return low
    }

    init() {}

    init(from decoder: Decoder) throws {
        let stored = try decoder.singleValueContainer().decode([Span].self)
        // Canonicalize unsorted, invalid, or overlapping intervals loaded from older data.
        for span in stored.sorted(by: { $0.start < $1.start }) { insert(span) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(spans)
    }
}

extension BookDocument {
    func chapterSpan(at index: Int, sourceLength: Int) -> ChapterReadCoverage.Span? {
        guard chapters.indices.contains(index) else { return nil }
        return ChapterReadCoverage.Span(start: chapters[index].start,
                                        end: index + 1 < chapters.count ? chapters[index + 1].start : sourceLength)
    }
}
