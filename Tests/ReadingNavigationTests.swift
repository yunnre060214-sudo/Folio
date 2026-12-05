import XCTest
@testable import Folio

final class ReadingNavigationTests: XCTestCase {
    func testCrossPageCopyKeepsCanonicalTextInBothDirections() throws {
        let text = "第1章 窗\r\n甲👩🏽‍🚀与乙。\r\n\r\n第2章 桥\r\n丙e\u{301}与丁。"
        let source = text as NSString
        let first = source.range(of: "👩🏽‍🚀")
        let last = source.range(of: "e\u{301}")
        var forward = CrossPageSelection(anchor: first)
        XCTAssertNil(forward.text(in: source))
        forward.endpoint = last
        let backward = CrossPageSelection(anchor: last, endpoint: first)
        let expected = "👩🏽‍🚀与乙。\r\n\r\n第2章 桥\r\n丙e\u{301}"
        XCTAssertEqual(try XCTUnwrap(forward.text(in: source)), expected)
        XCTAssertEqual(try XCTUnwrap(backward.text(in: source)), expected)
    }

    func testDirectorySearchKeepsOriginalIndicesAndMatchesMixedText() {
        let chapters = (1...2_000).map { number in
            Chapter(start: number * 100, bodyStart: number * 100 + 10, number: "第\(number)章",
                    title: number == 1_619 ? "夜雨 CAFÉ" : "日记", opensPage: true)
        }
        XCTAssertEqual(Chapter.matchingIndices(in: chapters, query: " 夜雨 １６１９ cafe "), [1_618])
        XCTAssertEqual(Chapter.matchingIndices(in: chapters, query: "１６１９"), [1_618])
        XCTAssertTrue(Chapter.matchingIndices(in: chapters, query: "夜雨 日记").isEmpty)
        XCTAssertEqual(Chapter.matchingIndices(in: chapters, query: "　").count, chapters.count)
    }

    func testFullTextPagesResumeWithoutLosingHitsAndKeepHighlightRanges() throws {
        let lines = (0..<250).map { "第 \($0) 段，她说 👩🏽‍🚀 CAFÉ。" }
        let text = "第1章 窗\n" + lines.prefix(115).joined(separator: "\n") +
            "\n第2章 桥\n" + lines.dropFirst(115).joined(separator: "\n")
        let document = try TextImport.read(text, markdown: false)
        let first = document.searchPage(for: "cafe")
        let second = document.searchPage(for: "cafe", from: try XCTUnwrap(first.nextOffset))
        let last = document.searchPage(for: "cafe", from: try XCTUnwrap(second.nextOffset))
        XCTAssertEqual([first.hits.count, second.hits.count, last.hits.count], [100, 100, 50])
        XCTAssertNil(last.nextOffset)
        XCTAssertNil(document.searchPage(for: "cafe", limit: 250).nextOffset)

        let all = first.hits + second.hits + last.hits
        XCTAssertEqual(all.map(\.offset), document.search(for: "cafe").map(\.offset))
        XCTAssertEqual(Set(all.map(\.offset)).count, 250)
        XCTAssertEqual(Set(all.map { document.index(containing: $0.offset) }), [0, 1])
        for hit in all {
            XCTAssertFalse(hit.excerpt.contains("\n"))
            XCTAssertEqual((hit.excerpt as NSString).substring(with: hit.match), "CAFÉ")
        }
    }

    func testProgressMapsToSafeSourceOffsetsAndShowsTheTargetChapter() throws {
        let document = try TextImport.read("第1章 雨\n灯亮了。\n第2章 桥\n👩🏽‍🚀走过桥。", markdown: false)
        let source = document.text as NSString
        let progress = ReadingProgress(source: source)
        let emoji = source.range(of: "👩🏽‍🚀")
        XCTAssertEqual(progress.aligned(emoji.location + 2), emoji.location)
        XCTAssertEqual(progress.offset(at: progress.fraction(for: emoji.location + 3)), emoji.location)
        XCTAssertEqual(document.index(containing: progress.offset(at: progress.fraction(for: emoji.location))), 1)
        XCTAssertEqual(progress.offset(at: -0.1), 0)
        XCTAssertEqual(progress.offset(at: .nan), 0)
        XCTAssertEqual(progress.offset(at: 1.1), source.length - 1)
        XCTAssertEqual(progress.fraction(for: Int.max), 1)
        XCTAssertEqual(ReadingProgress(source: "").offset(at: 0.5), 0)
    }
}
