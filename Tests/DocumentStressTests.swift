import ImageIO
import UIKit
import XCTest
@testable import Folio

final class DocumentStressTests: XCTestCase {
    @MainActor
    func testLongMixedScriptTXTResumesFromSameGraphemeAcrossExtremeTypeAndColdOpen() async throws {
        let prose = "长夜过后 café e\u{301} 日文の本 한글 العربية 17 👩🏽‍🚀。\n\n这里是另一行。\n"
        let marker = "👩🏽‍🚀「唯一断点」"
        let text = "第1章 长夜\n" + String(repeating: prose, count: 6_000) + marker + "\n" +
            String(repeating: prose, count: 1_500)
        let imported = try BookImportSource(filename: "长夜.txt", data: Data(text.utf8))
        let preview = try BookLoader.prepare(imported, options: ImportOptions(encoding: .utf8))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        let book = try await library.storeImport(preview, source: imported, decision: .add)
        let exact = (preview.item.document.text as NSString).range(of: marker)
        XCTAssertNotEqual(exact.location, NSNotFound)
        XCTAssertGreaterThan(book.length, 250_000)
        XCTAssertGreaterThan(preview.item.document.chapters.count, 10)
        XCTAssertTrue(library.change(book.id) { $0.position = exact.location })

        let coldLibrary = Library(root: root)
        let anchor = try XCTUnwrap(coldLibrary.book(book.id)).position
        let loaded = try await coldLibrary.readingContent(book.id)
        let reopened = try await coldLibrary.readingContent(book.id)
        XCTAssertTrue(loaded.pagination === reopened.pagination)
        let content = loaded.content
        let index = content.document.index(containing: anchor)
        let chapter = content.document.chapters[index]
        let input = PaginationInput(chapter: chapter,
                                    bodyRange: content.document.bodyRange(at: index, in: content.source),
                                    source: content.source)
        XCTAssertEqual(ReadingProgress(source: content.source).aligned(anchor + 1), anchor)
        XCTAssertEqual(content.source.substring(with: exact), marker)

        var requests: [PageGeometry] = []
        for size in [ReadingSettings.sizeRange.lowerBound, ReadingSettings.sizeRange.upperBound] {
            var settings = ReadingSettings()
            settings.size = size
            settings.compactBlankLines = true
            requests.append(PageGeometry(width: 320, height: 670, topInset: 50, bottomInset: 34, settings: settings))
        }
        // The smallest and largest supported type both include the original source
        // position. Reusing the small geometry must recover the original cache entry.
        for geometry in requests {
            let result = await loaded.pagination.prepare(at: index, geometry: geometry,
                                                         priority: .userInitiated, goal: .offset(anchor)) { input }
            let layout = try XCTUnwrap(result)
            XCTAssertTrue(layout.covers(.offset(anchor)))
            let page = layout.page(containing: anchor)
            XCTAssertTrue(NSLocationInRange(anchor, layout.sourceRange(of: page)))
            XCTAssertFalse(layout.attributedPage(page, marks: []).string.isEmpty)
            XCTAssertEqual(loaded.pagination.layout(at: index, geometry: geometry)?.id, layout.id)
        }
        XCTAssertNotEqual(loaded.pagination.layout(at: index, geometry: requests[0])?.id,
                          loaded.pagination.layout(at: index, geometry: requests[1])?.id)
    }

    @MainActor
    func testLargeSingleSpineEPUBKeepsEveryTOCAnchorAndDownscalesActualCover() throws {
        let count = 384
        let coverSize = CGSize(width: 1280, height: 1920)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let cover = UIGraphicsImageRenderer(size: coverSize, format: format).pngData { drawing in
            UIColor(red: 0.15, green: 0.35, blue: 0.60, alpha: 1).setFill()
            drawing.fill(CGRect(origin: .zero, size: coverSize))
            UIColor.white.setFill()
            drawing.fill(CGRect(x: 150, y: 200, width: 680, height: 70))
        }
        let opf = """
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>图文测试书</dc:title></metadata>
        <manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="book" href="book.xhtml" media-type="application/xhtml+xml"/>
        <item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/></manifest>
        <spine><itemref idref="book"/></spine></package>
        """
        let links = (0..<count).map { "<li><a href=\"book.xhtml#p\($0)\">地标 \($0)</a></li>" }.joined()
        let nav = """
        <html xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>\(links)</ol></nav></body></html>
        """
        let sections = (0..<count).map { index in
            "<h2 id=\"p\(index)\">地标 \(index)</h2><p>首句 \(index) 👩🏽‍🚀。</p>" +
                "<figure><img src=\"cover.png\" alt=\"替代文字 \(index)\"/><figcaption>图注 \(index)</figcaption></figure>" +
                String(repeating: "<p>长段落 café 한글 0123456789。这里仍然是正文。</p>", count: 25)
        }.joined()
        let container = """
        <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
        <rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
        """
        let bytes = makeStoredZIP([
            ("mimetype", Data("application/epub+zip".utf8)),
            ("META-INF/container.xml", Data(container.utf8)),
            ("book.opf", Data(opf.utf8)),
            ("nav.xhtml", Data(nav.utf8)),
            ("book.xhtml", Data("<html><body>\(sections)</body></html>".utf8)),
            ("cover.png", cover)
        ])
        let source = try BookImportSource(filename: "图文测试书.epub", data: bytes)
        let prepared = try BookLoader.prepare(source)
        let document = prepared.item.document
        let text = document.text as NSString
        XCTAssertGreaterThan(text.length, 260_000)
        try document.validate(in: text)
        XCTAssertEqual(document.chapters.map(\.title), (0..<count).map { "地标 \($0)" })
        for index in [0, count / 2, count - 1] {
            let body = text.substring(with: document.bodyRange(at: index, in: text))
            XCTAssertTrue(body.hasPrefix("首句 \(index) 👩🏽‍🚀。\n替代文字 \(index)\n图注 \(index)"), body.prefix(120).description)
        }
        for i in [0, count / 2, count - 1] {
            let c = document.chapters[i]
            let span = try XCTUnwrap(c.captionRanges?.first)
            XCTAssertEqual(text.substring(with: span), "图注 \(i)")
            var settings = ReadingSettings()
            settings.compactBlankLines = true
            let g = PageGeometry(width: 320, height: 570, topInset: 20, bottomInset: 0, settings: settings)
            let layout = try Pagination(chapter: c, bodyRange: document.bodyRange(at: i, in: text), source: text, geometry: g)
            let caption = (layout.text.string as NSString).range(of: "图注 \(i)")
            let alternate = (layout.text.string as NSString).range(of: "替代文字 \(i)")
            let captionFont = try XCTUnwrap(layout.text.attribute(.font, at: caption.location, effectiveRange: nil) as? UIFont)
            let altFont = try XCTUnwrap(layout.text.attribute(.font, at: alternate.location, effectiveRange: nil) as? UIFont)
            XCTAssertLessThan(captionFont.pointSize, altFont.pointSize)
            let page = layout.page(containing: span.location)
            XCTAssertTrue(NSLocationInRange(span.location, layout.sourceRange(of: page)))
        }
        let thumbnail = try XCTUnwrap(prepared.cover)
        XCTAssertEqual(thumbnail.prefix(2), Data([0xff, 0xd8]))
        let imageSource = try XCTUnwrap(CGImageSourceCreateWithData(thumbnail as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        XCTAssertEqual(image.height, 480)
        XCTAssertEqual(image.width, 320)
    }

    func testCoverBudgetRejectsExcessiveDimensionsWithoutOverflow() {
        XCTAssertTrue(EPUB.canDecodeCover(width: 3_840, height: 2_160))
        XCTAssertTrue(EPUB.canDecodeCover(width: 8_192, height: 4_096))
        XCTAssertFalse(EPUB.canDecodeCover(width: 8_192, height: 4_097))
        XCTAssertFalse(EPUB.canDecodeCover(width: Int.max, height: Int.max))
        XCTAssertFalse(EPUB.canDecodeCover(width: 1, height: 0))
    }

    func testEPUBCancelledBeforeExpansionPreservesCancellationError() async {
        let work = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try EPUB.read(Data())
        }
        do {
            try await work.value
            XCTFail("A cancelled task must not attempt to read the archive")
        } catch {
            XCTAssertTrue(error is CancellationError, "Received \(error)")
        }
    }

    // A deterministic STORE-mode fixture. Its archive has no external books, media or dependencies.
    private func makeStoredZIP(_ files: [(String, Data)]) -> Data {
        var output = Data()
        var directory = Data()
        let crcTable = (0..<256).map { value in
            (0..<8).reduce(UInt32(value)) { crc, _ in
                (crc >> 1) ^ ((crc & 1) == 0 ? 0 : 0xedb8_8320)
            }
        }
        func fields(_ values: [(Int, Int)], to data: inout Data) {
            for (value, bytes) in values {
                for index in 0..<bytes {
                    data.append(UInt8(truncatingIfNeeded: value >> (index * 8)))
                }
            }
        }
        for (name, body) in files {
            let offset = output.count
            let checksum = body.reduce(UInt32.max) { crc, byte in
                (crc >> 8) ^ crcTable[Int((crc ^ UInt32(byte)) & 0xff)]
            } ^ UInt32.max
            let name = Data(name.utf8)
            let header: [(Int, Int)] = [(20, 2), (0x800, 2), (0, 2), (0, 2), (0, 2), (Int(checksum), 4),
                                        (body.count, 4), (body.count, 4), (name.count, 2), (0, 2)]
            fields([(0x04034b50, 4)] + header, to: &output)
            output.append(name)
            output.append(body)
            fields([(0x02014b50, 4), (20, 2)] + header + [(0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)], to: &directory)
            directory.append(name)
        }
        let start = output.count
        output.append(directory)
        fields([(0x06054b50, 4), (0, 4), (files.count, 2), (files.count, 2),
                (directory.count, 4), (start, 4), (0, 2)], to: &output)
        return output
    }
}
