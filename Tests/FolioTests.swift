import XCTest
@testable import Folio

final class FolioTests: XCTestCase {
    func testLegacyReadingThemesPreserveTypography() throws {
        var old = ReadingSettings()
        old.size = 27
        old.lineSpacing = 19
        let stored = try JSONEncoder().encode(old)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: stored) as? [String: Any])
        for previousTheme in ["暖纸", "护眼"] {
            json["paper"] = previousTheme
            let settings = try JSONDecoder().decode(ReadingSettings.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertEqual(settings.paper, .white)
            XCTAssertEqual(settings.size, 27)
            XCTAssertEqual(settings.lineSpacing, 19)
        }
        let oldBook = Book(id: "old", title: "旧书", author: "", format: .txt, length: 100)
        let data = try JSONEncoder().encode(oldBook)
        XCTAssertNil(try JSONDecoder().decode(Book.self, from: data).typography)
    }

    @MainActor
    func testTypographyPreviewUsesCurrentTextAndReflowsForNewSize() throws {
        let line = "她在桥边等着天亮，眼前的江水倒映出两岸零星的灯火。\n"
        let document = try TextImport.read("第1章 天明\n" + String(repeating: line, count: 80), markdown: false)
        let chapter = document.chapters[0]
        let source = document.text as NSString
        let range = document.bodyRange(at: 0, in: source)
        let anchor = chapter.bodyStart + (line as NSString).length * 5
        var geometry = PageGeometry(width: 402, height: 490, topInset: 62, bottomInset: 0,
                                    settings: ReadingSettings(), footerSpace: 15)
        let before = Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry, previewAt: anchor)
        XCTAssertEqual(before.pages.count, 1)
        XCTAssertEqual(before.sourceStart, anchor)
        XCTAssertFalse(before.chapter.opensPage)
        XCTAssertTrue(before.attributedPage(0, marks: []).string.hasPrefix("她在桥边"))
        geometry.settings.size = 30
        let after = Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry, previewAt: anchor)
        XCTAssertEqual(after.sourceStart, anchor)
        XCTAssertLessThan(after.pages[0].length, before.pages[0].length)
        XCTAssertEqual(ReadingSettings.Paper.dark.background, UIColor.black)
    }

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
    func testNativePageViewWrapsLongChineseParagraphsWithinPage() throws {
        let paragraph = "　　她已经把那份行业研究报告交上去了。窗外的雨落在路面上，他把手里的书翻到了下一页。"
        let document = try TextImport.read("第1章 相遇\n" + Array(repeating: paragraph, count: 12).joined(separator: "\n"),
                                           markdown: false)
        let source = document.text as NSString
        let chapter = document.chapters[0]
        let range = document.bodyRange(at: 0, in: source)
        let host = ReadingPageView()
        let textView = host.textView
        XCTAssertTrue(textView.isSelectable)

        for width: CGFloat in [402, 375] {
            var settings = ReadingSettings()
            settings.size = width == 402 ? 20 : 27
            let geometry = PageGeometry(width: width, height: 770, topInset: 62, bottomInset: 34, settings: settings)
            let pagination = Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry)
            XCTAssertGreaterThan(pagination.pages.count, 1)
            XCTAssertEqual(pagination.pages.map { pagination.text.attributedSubstring(from: $0).string }.joined(),
                           source.substring(with: range))
            for page in pagination.pages.indices {
                let bodyTop = geometry.bodyTop(for: chapter, opening: page == 0)
                let size = CGSize(width: geometry.bodyWidth, height: geometry.bodyBottom - bodyTop)
                // The view also has to lay out correctly when updated before its host is sized.
                host.frame = .zero
                host.setPageSize(size)
                textView.attributedText = pagination.attributedPage(page, marks: [])
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutIfNeeded()
                textView.layoutIfNeeded()
                XCTAssertEqual(textView.frame.size, size)
                XCTAssertEqual(textView.textContainer.size.width, size.width)

                let layout = textView.layoutManager
                let glyphs = layout.glyphRange(for: textView.textContainer)
                XCTAssertEqual(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).length,
                               pagination.pages[page].length)
                var lineTops: [CGFloat] = []
                layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
                    XCTAssertGreaterThanOrEqual(used.minX, -1)
                    XCTAssertLessThanOrEqual(used.maxX, size.width + 1)
                    XCTAssertLessThanOrEqual(used.maxY, size.height + 1)
                    lineTops.append(used.minY)
                }
                if page == 0 { XCTAssertGreaterThan(lineTops.count, 3) }
                for (previous, current) in zip(lineTops, lineTops.dropFirst()) {
                    XCTAssertLessThanOrEqual(current - previous, geometry.font.lineHeight + settings.lineSpacing + settings.paragraphSpacing + 6)
                }
            }
        }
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
