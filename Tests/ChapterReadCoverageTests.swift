import Foundation
import XCTest
@testable import Folio

final class ChapterReadCoverageTests: XCTestCase {
    private func span(_ start: Int, _ end: Int) -> ChapterReadCoverage.Span {
        .init(start: start, end: end)
    }

    func testSkippingAnInteriorPageDoesNotCompleteAChapter() throws {
        var coverage = ChapterReadCoverage()
        coverage.insert(span(0, 40))
        coverage.insert(span(75, 100))
        XCTAssertFalse(coverage.contains(span(0, 100)))
        XCTAssertTrue(coverage.contains(span(75, 100)))
        coverage.insert(span(40, 75))
        XCTAssertEqual(coverage.spans, [span(0, 100)])
        XCTAssertTrue(coverage.contains(span(0, 100)))
        XCTAssertFalse(coverage.contains(span(100, 140)))
        XCTAssertFalse(coverage.insert(span(25, 80)), "Repeated views do not write another checkpoint")
    }

    func testCanonicalCoverageSurvivesRetitlingSplittingAndMerging() throws {
        let text = String(repeating: "书", count: 180)
        let first = Chapter(start: 0, bodyStart: 0, number: "", title: "改前", opensPage: false)
        let second = Chapter(start: 100, bodyStart: 110, number: "二", title: "后章", opensPage: true)
        var document = BookDocument(text: text, chapters: [first, second])
        var coverage = ChapterReadCoverage()
        coverage.insert(span(0, 100))
        document.chapters[0].title = "改后"
        let original = try XCTUnwrap(document.chapterSpan(at: 0, sourceLength: text.utf16.count))
        XCTAssertTrue(coverage.contains(original))

        document.chapters.insert(Chapter(start: 50, bodyStart: 50, number: "", title: "切分", opensPage: true), at: 1)
        for index in 0...1 {
            XCTAssertTrue(coverage.contains(try XCTUnwrap(document.chapterSpan(at: index, sourceLength: text.utf16.count))))
        }

        document.chapters = [document.chapters[0]]
        XCTAssertFalse(coverage.contains(try XCTUnwrap(document.chapterSpan(at: 0, sourceLength: text.utf16.count))))
    }

    @MainActor
    func testProgressIsNotHistoryAndObservedRangesPersistSeparatelyByBook() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = Book(id: "previous", title: "已有进度", author: "", format: .txt, length: 200, position: 130)
        let second = Book(id: "other", title: "另一本", author: "", format: .txt, length: 200)
        try JSONEncoder().encode([first, second]).write(to: root.appendingPathComponent("library.json"))

        let library = Library(root: root)
        XCTAssertNil(library.book(first.id)?.chapterReadCoverage)
        library.recordReading(first.id, position: 195)
        library.recordChapterExposure(span(100, 160), for: first.id)
        library.recordChapterExposure(span(160, 200), for: first.id)
        library.recordChapterExposure(span(0, 201), for: first.id)
        XCTAssertNil(library.book(second.id)?.chapterReadCoverage)
        await withCheckedContinuation { continuation in
            library.flushReadingActivity { continuation.resume() }
        }

        let restored = Library(root: root)
        XCTAssertEqual(restored.book(first.id)?.position, 195)
        XCTAssertEqual(restored.book(first.id)?.chapterReadCoverage?.spans, [span(100, 200)])
        XCTAssertNil(restored.book(second.id)?.chapterReadCoverage)
        restored.remove(first)
        XCTAssertNil(Library(root: root).book(first.id))
    }
}
