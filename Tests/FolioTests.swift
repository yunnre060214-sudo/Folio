import XCTest
@testable import Folio

final class FolioTests: XCTestCase {
    func testMixedChineseChapterHeadingsAndSearch() throws {
        let book = try TextImport.read("""
        序章
        窗外下着雨。
        第 ００１章：听见雨声
        她把书放回原处。
        【第十三章】 下一页
        她又打开了一扇门。
        第十四章的情节她早已忘了。
        番外：雨停以后
        门外有一棵树。
        """, markdown: false)
        XCTAssertEqual(book.chapters.map(\.number), ["序章", "第 ００１章", "第十三章", "番外"])
        XCTAssertEqual(book.chapters[1].title, "听见雨声")
        let hits = book.search(for: "放回")
        XCTAssertEqual(hits.count, 1)
        XCTAssertTrue(hits[0].excerpt.contains("把书放回"))
        XCTAssertEqual(book.index(containing: hits[0].offset), 1)
    }

    func testPlainLongTextSplitsAtSafeUnicodeOffsets() throws {
        let text = String(repeating: "📚读书", count: 16_000)
        let book = try TextImport.read(text, markdown: false)
        XCTAssertGreaterThan(book.chapters.count, 1)
        let source = book.text as NSString
        let restored = book.chapters.indices.map { source.substring(with: book.bodyRange(at: $0, in: source)) }.joined()
        XCTAssertEqual(text, restored)
        XCTAssertTrue(book.chapters.allSatisfy { !$0.opensPage })
    }

    func testMarkdownHeadingsAndInlineSyntax() throws {
        let book = try TextImport.read("# 序章\n\n**一张纸**。\n\n## 第1章 灯\n> 他说：[继续](https://example.com)。",
                                       markdown: true)
        XCTAssertEqual(book.chapters.map(\.number), ["序章", "第1章"])
        XCTAssertTrue(book.text.contains("一张纸。"))
        XCTAssertTrue(book.text.contains("他说：继续。"))
        XCTAssertFalse(book.text.contains("https://"))
    }

    func testEPUBDirectoryAndChineseText() throws {
        let bundle = Bundle(for: Self.self)
        let url = try XCTUnwrap(bundle.url(forResource: "LocalNovel", withExtension: "epub"))
        let publication = try EPUB.read(Data(contentsOf: url))
        XCTAssertEqual(publication.title, "雨夜")
        XCTAssertEqual(publication.author, "林")
        let book = publication.document
        XCTAssertEqual(book.chapters.map(\.number), ["第1章", "第2章"])
        let source = book.text as NSString
        XCTAssertEqual(source.substring(with: book.bodyRange(at: 0, in: source)), "窗外下着雨。")
        XCTAssertEqual(source.substring(with: book.bodyRange(at: 1, in: source)), "门开了。")
    }

    @MainActor
    func testNativePageViewLaysOutSelectableText() {
        let view = PageText.makeTextView()
        view.frame = CGRect(x: 0, y: 0, width: 330, height: 350)
        view.text = "第一个段落。"
        view.layoutIfNeeded()
        view.layoutManager.ensureLayout(for: view.textContainer)
        XCTAssertTrue(view.isSelectable)
        XCTAssertGreaterThan(view.layoutManager.usedRect(for: view.textContainer).width, 0)
    }

    @MainActor
    func testOpeningPageUsesScreenMidlineAndAllTextRemainsReachable() throws {
        let book = try TextImport.read("第42章 相遇\n" + String(repeating: "书架旁放着一本书。\n", count: 200), markdown: false)
        let chapter = book.chapters[0]
        let source = book.text as NSString
        let range = book.bodyRange(at: 0, in: source)
        let geometry = PageGeometry(width: 402, height: 768, topInset: 62, bottomInset: 44, settings: ReadingSettings())
        XCTAssertEqual(geometry.bodyTop(for: chapter, opening: true) + geometry.topInset, geometry.fullHeight / 2, accuracy: 6)
        let pagination = Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry)
        XCTAssertGreaterThan(pagination.pages.count, 1)
        XCTAssertEqual(pagination.pages.reduce(0) { $0 + $1.length }, range.length)
        XCTAssertEqual(pagination.page(containing: pagination.absoluteStart(of: 1)), 1)
        XCTAssertEqual(pagination.attributedPage(0, marks: []).string.prefix(2), "书架")
    }
}
