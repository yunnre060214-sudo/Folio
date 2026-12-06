import XCTest
import UIKit
@testable import Folio

final class FontTests: XCTestCase {
    @MainActor
    func testLegacyBuiltInFontSelectionsMigrateToTheActualSystemFont() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        var settings = ReadingSettings()
        settings.fontName = "宋体"
        settings.size = 24
        settings.lineSpacing = 17
        settings.bodyWeight = .bold
        try JSONEncoder().encode(settings).write(to: root.appendingPathComponent("reading.json"))
        let legacyNames = ["宋体", "黑体", "等宽", "missing.custom.font"]
        let books = legacyNames.enumerated().map { index, name in
            var book = Book(id: "legacy-\(index)", title: name, author: "", format: .txt, length: 120)
            var local = settings
            local.fontName = name
            local.margin = 40
            book.typography = local
            book.position = 19
            book.marks = [ReadingMark(kind: .bookmark, offset: 12, quote: "旧书签")]
            return book
        }
        try JSONEncoder().encode(books).write(to: root.appendingPathComponent("library.json"))

        let library = Library(root: root)
        XCTAssertTrue(library.fonts.isEmpty)
        XCTAssertEqual(library.settings.fontName, ReadingSettings.systemFontName)
        XCTAssertEqual(library.settings.font(size: 24).fontName, UIFont.systemFont(ofSize: 24, weight: .bold).fontName)
        XCTAssertEqual(library.settings.size, 24)
        XCTAssertEqual(library.settings.lineSpacing, 17)
        let reopened = Library(root: root)
        for old in books {
            let current = try XCTUnwrap(reopened.book(old.id))
            XCTAssertEqual(current.typography?.fontName, ReadingSettings.systemFontName)
            XCTAssertEqual(current.typography?.margin, 40)
            XCTAssertEqual(current.position, old.position)
            XCTAssertEqual(current.marks, old.marks)
        }
    }

    @MainActor
    func testDeletingAnImportedFontUpdatesAllSelectionsAndAllowsReimport() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FolioQATest", withExtension: "ttf"))
        let face = try library.importFont(fixture)
        XCTAssertEqual(face.name, "FolioQATest-Regular")
        XCTAssertEqual(try library.importFont(fixture), face)
        XCTAssertEqual(library.fonts, [face])
        XCTAssertTrue(FileManager.default.fileExists(atPath: face.file.path))

        var settings = ReadingSettings()
        settings.fontName = face.name
        settings.size = 22
        library.set(settings)
        let renderedFont = library.settings.font(size: 22)
        XCTAssertEqual(renderedFont.fontName, face.name)
        let bookSource = try BookImportSource(filename: "风.txt", data: Data("风吹过书页。".utf8))
        let book = try await library.storeImport(BookLoader.prepare(bookSource), source: bookSource, decision: .add)
        var custom = settings
        custom.margin = 49
        library.change(book.id) {
            $0.typography = custom
            $0.position = 2
            $0.marks = [ReadingMark(kind: .highlight, offset: 2, length: 2, quote: "过书")]
        }

        let reopened = Library(root: root)
        XCTAssertEqual(reopened.fonts, [face])
        XCTAssertEqual(reopened.readingSettings(for: book.id).fontName, face.name)
        try withExtendedLifetime(renderedFont) { try reopened.removeFont(face) }
        let afterDeletion = Library(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: face.file.path))
        XCTAssertTrue(afterDeletion.fonts.isEmpty)
        XCTAssertEqual(afterDeletion.settings.fontName, ReadingSettings.systemFontName)
        XCTAssertEqual(afterDeletion.settings.size, 22)
        XCTAssertEqual(afterDeletion.readingSettings(for: book.id).fontName, ReadingSettings.systemFontName)
        XCTAssertEqual(afterDeletion.readingSettings(for: book.id).margin, 49)
        XCTAssertEqual(afterDeletion.book(book.id)?.position, 2)
        XCTAssertEqual(afterDeletion.book(book.id)?.marks.first?.quote, "过书")

        let reimported = try afterDeletion.importFont(fixture)
        XCTAssertEqual(reimported.name, face.name)
        XCTAssertEqual(afterDeletion.fonts, [reimported])
        try afterDeletion.removeFont(reimported)
    }

    @MainActor
    func testTrackingExtremesKeepMixedTextVisibleWithAnImportedFont() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FolioQATest", withExtension: "ttf"))
        let face = try library.importFont(fixture)
        defer { try? library.removeFont(face) }
        let line = "窄字距 AV「中文」、CAFÉ、𠮷、👩🏽‍🚀、e\u{301}。"
        let source = Array(repeating: line, count: 12).joined(separator: "\n") as NSString
        let range = NSRange(location: 0, length: source.length)
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        let host = ReadingPageView()
        var widths: [CGFloat] = []
        for tracking in [ReadingSettings.trackingRange.lowerBound, 0, ReadingSettings.trackingRange.upperBound] {
            var settings = ReadingSettings()
            settings.fontName = face.name
            settings.size = 22
            settings.tracking = tracking
            settings.justifyText = false
            let geometry = PageGeometry(width: 402, height: 750, topInset: 62, bottomInset: 34, settings: settings)
            let layout = try Pagination(chapter: chapter, bodyRange: range, source: source, geometry: geometry)
            let height = layout.bottom - layout.normalTop
            host.setPageSize(CGSize(width: geometry.bodyWidth, height: height))
            let pages = layout.pages.indices.map { layout.attributedPage($0, marks: []) }
            XCTAssertEqual(pages.map(\.string).joined(), source as String)
            for page in pages { XCTAssertEqual(host.visibleLength(of: page, height: height), page.length) }
            let sample = NSAttributedString(string: "AV CAFÉ", attributes: geometry.attributes)
            widths.append(sample.size().width)
        }
        XCTAssertLessThan(widths[0], widths[1])
        XCTAssertLessThan(widths[1], widths[2])
    }

    @MainActor
    func testAliasesPersistWithoutChangingIdentityScopeOrFontBytes() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FolioQATest", withExtension: "ttf"))
        let lib = Library(root: root)
        let original = try lib.importFont(fixture)
        var settings = ReadingSettings(); settings.fontName = original.name
        lib.set(settings)
        try lib.setDisplayName("  我的宋体  ", for: original)
        XCTAssertEqual(lib.displayName(for: original), "我的宋体")
        XCTAssertEqual(try Data(contentsOf: fixture), try Data(contentsOf: original.file))
        XCTAssertEqual(lib.settings.font(size: 21).fontName, original.name)
        XCTAssertThrowsError(try lib.setDisplayName("甲\n乙", for: original))
        XCTAssertThrowsError(try lib.setDisplayName(String(repeating: "甲", count: 49), for: original))
        XCTAssertThrowsError(try lib.setDisplayName(ReadingSettings.systemFontLabel, for: original))
        let reopened = Library(root: root)
        XCTAssertEqual(reopened.displayName(for: original), "我的宋体")
        XCTAssertEqual(reopened.settings.fontName, original.name)
        try reopened.setDisplayName("", for: original)
        XCTAssertEqual(reopened.displayName(for: original), original.label)
        try reopened.setDisplayName("另一个名字", for: original)
        try reopened.removeFont(original)
        let reimport = try reopened.importFont(fixture)
        XCTAssertEqual(reimport.name, original.name)
        XCTAssertEqual(reopened.displayName(for: reimport), original.label)
        XCTAssertNotEqual(reimport.aliasKey, original.aliasKey)
        try reopened.removeFont(reimport)
    }

    @MainActor
    func testFailedAliasWriteKeepsDisplayedAndSelectedFaceUnchanged() throws {
        let root = try makeRoot(); defer { try? FileManager.default.removeItem(at: root) }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FolioQATest", withExtension: "ttf"))
        let lib = Library(root: root); let face = try lib.importFont(fixture)
        defer { try? lib.removeFont(face) }
        var settings = ReadingSettings(); settings.fontName = face.name; lib.set(settings)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("font-display-names.json"),
                                                withIntermediateDirectories: true)
        XCTAssertThrowsError(try lib.setDisplayName("不应留下", for: face))
        XCTAssertEqual(lib.displayName(for: face), face.label)
        XCTAssertEqual(lib.settings.fontName, face.name)
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
