import XCTest
@testable import Folio

final class ReadingDiscoveryTests: XCTestCase {
    func testImportDateJumpAndCompletedExposureHaveDistinctMeanings() throws {
        var book = Book(id: "a", title: "A", author: "", format: .txt, length: 100)
        XCTAssertEqual(ShelfReadingState(book), .unopened)
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as! [String: Any]
        let bytes = try JSONSerialization.data(withJSONObject: old.filter { $0.key != "readerOpened" })
        XCTAssertEqual(ShelfReadingState(try JSONDecoder().decode(Book.self, from: bytes)), .noRecord)
        book.readerOpened = true
        book.position = 99 // a jump to the end alone does not count
        XCTAssertEqual(ShelfReadingState(book), .opened)
        var spans = ChapterReadCoverage()
        spans.insert(.init(start: 20, end: 50)); book.chapterReadCoverage = spans
        XCTAssertEqual(ShelfReadingState(book), .reading)
        spans.insert(.init(start: 70, end: 100)); book.chapterReadCoverage = spans
        book.position = 1
        XCTAssertEqual(ShelfReadingState(book), .reachedEnd)
        spans.insert(.init(start: 0, end: 72)); book.chapterReadCoverage = spans
        XCTAssertEqual(ShelfReadingState(book), .fullyRead)
    }

    func testPartialVsAdjacentAndDirectoryRolesKeepCanonicalOffsets() {
        var coverage = ChapterReadCoverage()
        coverage.insert(.init(start: 20, end: 30))
        XCTAssertFalse(coverage.overlaps(.init(start: 12, end: 20)))
        XCTAssertFalse(coverage.overlaps(.init(start: 30, end: 53)))
        XCTAssertTrue(coverage.overlaps(.init(start: 25, end: 40)))
        XCTAssertFalse(coverage.contains(.init(start: 25, end: 40)))
        let chapters = [
            Chapter(start: 0, bodyStart: 5, number: "第一卷", title: "冬", opensPage: true),
            Chapter(start: 10, bodyStart: 15, number: "第一章", title: "冬", opensPage: true),
            Chapter(start: 45, bodyStart: 45, number: "", title: "冬（续）", opensPage: false),
            Chapter(start: 83, bodyStart: 88, number: "附录", title: "纪年", opensPage: true)
        ]
        XCTAssertEqual(chapters.map(DirectoryRole.init), [.volume, .chapter, .continuation, .appendix])
        let rows = DirectoryIndices(chapters: chapters, matches: [1, 3])
        XCTAssertEqual(rows.map(\.id), [10, 83])
        XCTAssertEqual(rows.map(\.index), [1, 3])
    }

    func testLargeDirectoryMapsFilteredRowsBackToSourceInConstantTime() {
        let chapters = (0..<18_000).map { n in
            Chapter(start: n * 50, bodyStart: n * 50, number: "第\(n)章",
                    title: n % 301 == 0 ? "重名" : "其他", opensPage: true)
        }
        let all = DirectoryIndices(chapters: chapters, matches: nil)
        let matches = Chapter.matchingIndices(in: chapters, query: "重名")
        let filtered = DirectoryIndices(chapters: chapters, matches: matches)
        XCTAssertEqual(all.count, 18_000)
        XCTAssertEqual(filtered[10].id, all[3_010].id)
        XCTAssertEqual(filtered[10].index, 3_010)
    }

    func testSnippetsRespectChapterBoundariesAndPreserveExactLongSourceMatch() throws {
        let query = String(repeating: "她👩🏽‍🚀", count: 40)
        let previous = "上一章的秘密\n", text = previous + query + "\t真相\n揭晓"
        let boundary = previous.utf16.count
        let doc = BookDocument(text: text, chapters: [
            Chapter(start: 0, bodyStart: 0, number: "", title: "前", opensPage: true),
            Chapter(start: boundary, bodyStart: boundary, number: "", title: "后", opensPage: true)])
        let hit = try XCTUnwrap(doc.search(for: query).first)
        XCTAssertEqual(hit.sourceRange, NSRange(location: boundary, length: query.utf16.count))
        XCTAssertLessThan(hit.match.length, hit.sourceRange.length)
        XCTAssertFalse(hit.excerpt.contains("秘密"))
        XCTAssertTrue(hit.excerpt.hasSuffix("…"))
        let short = try XCTUnwrap(doc.search(for: "真相").first)
        XCTAssertFalse(short.excerpt.contains("\t"))
        XCTAssertFalse(short.excerpt.contains("\n"))
        XCTAssertEqual((short.excerpt as NSString).substring(with: short.match), "真相")
        XCTAssertEqual((text as NSString).substring(with: short.sourceRange), "真相")
    }
}
