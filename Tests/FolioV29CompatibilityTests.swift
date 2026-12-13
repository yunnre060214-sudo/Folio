import CoreText
import Foundation
import UIKit
import XCTest
@testable import Folio

/// These synthetic disk snapshots use the keys and representations at tag v2.9.0
/// (4a82fb3). Keep the input bytes fixed across future versions; using Book or
/// ReadingSettings' current encoder to seed them would mask compatibility failures.
final class FolioV29CompatibilityTests: XCTestCase {
    @MainActor
    func testV29DiskLibraryOpensWithAllFormatsAndPreferencesIntact() async throws {
        let fixture = try Snapshot()
        defer { fixture.cleanUp() }
        let library = Library(root: fixture.root)
        XCTAssertNil(library.error)
        XCTAssertEqual(library.books.map(\.id), [fixture.markdown, fixture.text, fixture.epub])

        let md = try XCTUnwrap(library.book(fixture.markdown))
        XCTAssertEqual(md.title, "签页与回信")
        XCTAssertEqual(md.author, "测试作者")
        XCTAssertEqual(md.format, .md)
        XCTAssertEqual(md.sourceDigest, fixture.markdown)
        XCTAssertEqual(md.opened, Date(timeIntervalSinceReferenceDate: 812_345_678.25))
        XCTAssertEqual(md.position, 60)
        XCTAssertEqual(md.returnPosition, 26)
        XCTAssertEqual(md.readerOpened, true)
        XCTAssertEqual(md.pinned, true)
        XCTAssertEqual(md.formattedReading, false, "Explicit source view must not be treated as the Markdown default")

        let txt = try XCTUnwrap(library.book(fixture.text))
        XCTAssertEqual(txt.format, .txt)
        XCTAssertEqual(txt.position, 10)
        XCTAssertNil(txt.readerOpened, "An imported date does not prove a legacy book was opened")
        XCTAssertNil(txt.typography)
        XCTAssertEqual(txt.formattedReading, true, "The rich view is an independent override for this TXT")
        let epub = try XCTUnwrap(library.book(fixture.epub))
        XCTAssertEqual(epub.format, .epub)
        XCTAssertEqual(epub.title, "旅途手记")
        XCTAssertEqual(epub.author, "林舟")
        XCTAssertNil(epub.formattedReading)
        XCTAssertEqual(ShelfSort.recent.books(library.books, matching: "").map(\.id), [md.id, epub.id, txt.id])

        let mdContent = try await library.readingContent(md.id).content
        XCTAssertEqual(mdContent.source.length, md.length)
        XCTAssertEqual(Data(mdContent.document.text.utf8), try fixture.documentText(for: md.id))
        XCTAssertEqual(mdContent.document.markupSource, true)
        XCTAssertTrue(mdContent.markupDetected)
        XCTAssertEqual(mdContent.document.chapters.map(\.title), ["签页", "回信"])
        XCTAssertEqual(mdContent.document.chapters.map(\.start), [0, 35])
        XCTAssertEqual(mdContent.document.chapters.map(\.bodyStart), [10, 45])
        XCTAssertEqual(mdContent.document.index(containing: md.position), 1)
        XCTAssertEqual(mdContent.document.index(containing: try XCTUnwrap(md.returnPosition)), 0)
        XCTAssertEqual(mdContent.document.search(for: "$x^2+1$").map(\.offset), [49])
        XCTAssertEqual(md.chapterReadCoverage?.contains(.init(start: 0, end: 35)), true)
        XCTAssertEqual(md.chapterReadCoverage?.contains(.init(start: 35, end: 71)), false)

        let marks = md.marks
        XCTAssertEqual(marks.map(\.kind), [.bookmark, .highlight, .note])
        XCTAssertEqual(marks.map(\.id.uuidString), (1...3).map { "A0290000-0000-4000-8000-00000000000" + String($0) })
        XCTAssertEqual(marks.map(\.offset), [0, 12, 60])
        XCTAssertEqual(marks.map(\.length), [0, 2, 8])
        XCTAssertEqual(marks.map(\.quote), ["留存", "留存", "Cafe\u{301}与𠮷"])
        XCTAssertEqual(marks.last?.note, "不能丢失的旧笔记")
        let oldMarkIndex = MarkIndex(marks: marks, document: mdContent.document, source: mdContent.source)
        XCTAssertEqual(oldMarkIndex.validIDs, Set(marks.map(\.id)))
        XCTAssertEqual(oldMarkIndex.rows.map(\.chapter), ["第一章  签页", "第一章  签页", "第二章  回信"])
        XCTAssertEqual(oldMarkIndex.rows.first?.ordinal, 1)

        let txtContent = try await library.readingContent(txt.id).content
        XCTAssertEqual(txtContent.source.length, txt.length)
        XCTAssertEqual(Data(txtContent.document.text.utf8), try fixture.documentText(for: txt.id))
        XCTAssertNil(txtContent.document.markupSource, "A document from before 2.9.0 may not have a markup bit")
        XCTAssertTrue(txtContent.markupDetected)
        XCTAssertEqual(txtContent.document.chapters.map(\.start), [0, 19])
        XCTAssertEqual(txtContent.document.chapters.map(\.bodyStart), [7, 26])
        let epubContent = try await library.readingContent(epub.id).content
        XCTAssertEqual(epubContent.source.length, epub.length)
        XCTAssertEqual(Data(epubContent.document.text.utf8), try fixture.documentText(for: epub.id))
        XCTAssertEqual(epubContent.document.chapters.map(\.start), [0, 32])
        let caption = try XCTUnwrap(epubContent.document.chapters.first?.captionRanges?.first)
        XCTAssertEqual(caption, NSRange(location: 25, length: 6))
        XCTAssertEqual(epubContent.source.substring(with: caption), "旧桥的图注。")
        let cover = try XCTUnwrap(UIImage(contentsOfFile: library.coverURL(for: epub.id).path))
        XCTAssertEqual(cover.size, CGSize(width: 30, height: 42))

        try assertFilesAndSources(library, fixture)
        try assertPreferences(library, fixture)
        try fixture.assertUnchanged(["library.json", "library-recovery.json", "reading.json",
                                     "Books/\(md.id).json", "Books/\(txt.id).json", "Books/\(epub.id).json"])
    }

    @MainActor
    func testSavingChangesToV29LibraryDoesNotLoseUnrelatedDataOnRestart() async throws {
        let fixture = try Snapshot()
        defer { fixture.cleanUp() }
        let library = Library(root: fixture.root)
        let old = try XCTUnwrap(library.book(fixture.markdown))
        let others = library.books.filter { $0.id != old.id }
        let oldNote = try XCTUnwrap(old.marks.first { $0.kind == .note })
        var note = NoteDraft(oldNote)
        note.text = "旧批注的一次正常编辑"
        XCTAssertTrue(note.commit { replacement in
            library.change(old.id) { book in
                book.marks = book.marks.map { $0.id == replacement.id ? replacement : $0 }
            }
        })
        XCTAssertTrue(library.change(old.id) {
            $0.title = "签页与回信（改名）"
            $0.formattedReading = true
        })

        // The reader's return action commits the resumed position and clears only the saved jump.
        XCTAssertTrue(library.setReadingExcursion(old.id, position: try XCTUnwrap(old.returnPosition), returnPosition: nil))
        var updatedSettings = library.settings
        updatedSettings.size = 25.5
        library.set(updatedSettings)
        var edited = try await library.document(old.id)
        edited.chapters[1].title = "回信（新章名）"
        try library.save(edited, for: old.id)

        let reopened = Library(root: fixture.root)
        XCTAssertNil(reopened.error)
        var expected = old
        expected.title = "签页与回信（改名）"
        expected.formattedReading = true
        expected.position = try XCTUnwrap(old.returnPosition)
        expected.returnPosition = nil
        let markIndex = try XCTUnwrap(expected.marks.firstIndex(where: { $0.id == oldNote.id }))
        expected.marks[markIndex].note = note.text
        XCTAssertEqual(reopened.book(old.id), expected)
        XCTAssertEqual(reopened.books.filter { $0.id != old.id }, others)
        XCTAssertEqual(reopened.settings, updatedSettings)
        let rawRecovery = try Data(contentsOf: fixture.root.appendingPathComponent("library-recovery.json"))
        XCTAssertEqual(try JSONDecoder().decode([Book].self, from: rawRecovery), reopened.books)

        let saved = try await reopened.readingContent(old.id).content
        XCTAssertEqual(Data(saved.document.text.utf8), Data(fixture.markdownSource.utf8))
        XCTAssertEqual(saved.document.chapters, edited.chapters)
        XCTAssertEqual(saved.document.markupSource, true)
        let newIndex = MarkIndex(marks: try XCTUnwrap(reopened.book(old.id)).marks,
                                 document: saved.document, source: saved.source)
        XCTAssertEqual(newIndex.validIDs, Set(old.marks.map(\.id)))
        XCTAssertEqual(newIndex.rows.first { $0.id == oldNote.id }?.chapter, "第二章  回信（新章名）")
        try assertFilesAndSources(reopened, fixture)
        try assertPreferences(reopened, fixture, globalSize: 25.5)
        try fixture.assertUnchanged(["Books/\(fixture.text).json", "Books/\(fixture.epub).json"])
    }

    @MainActor
    private func assertPreferences(_ library: Library, _ fixture: Snapshot, globalSize: Double = 23.5) throws {
        XCTAssertEqual(library.appearance.interface, .dark)
        XCTAssertEqual(library.appearance.reading, .mist)
        XCTAssertEqual(library.appearance.reading.paper(for: .dark), .mist)
        XCTAssertEqual(library.appearance.reading.paper(for: .light), .mist)

        XCTAssertEqual(library.fonts.count, 1)
        let font = try XCTUnwrap(library.fonts.first)
        XCTAssertEqual(font.file, fixture.fontURL)
        XCTAssertEqual(font.name, "FolioQATest-Regular")
        XCTAssertEqual(library.displayName(for: font), "旧版自定义显示名")
        XCTAssertEqual(library.settings.fontName, font.name)
        XCTAssertEqual(library.settings.font(size: 21).fontName, font.name)
        XCTAssertEqual(library.settings.size, globalSize)
        XCTAssertEqual(library.settings.lineSpacing, 12)
        XCTAssertEqual(library.settings.paragraphSpacing, 9)
        XCTAssertEqual(library.settings.leftMargin, 29)
        XCTAssertEqual(library.settings.rightMargin, 29)
        XCTAssertEqual(library.settings.letterSpacing, 0.5)
        XCTAssertEqual(library.settings.indent, .one)
        XCTAssertEqual(library.settings.bodyWeight, .regular)

        let local = library.readingSettings(for: fixture.markdown)
        XCTAssertEqual(local.fontName, font.name)
        XCTAssertEqual(local.size, 19.5)
        XCTAssertEqual(local.lineSpacing, 6.5)
        XCTAssertEqual(local.paragraphSpacing, 3.5)
        XCTAssertEqual(local.leftMargin, 18)
        XCTAssertEqual(local.rightMargin, 41)
        XCTAssertEqual(local.topPadding, 15)
        XCTAssertEqual(local.bottomPadding, 21)
        XCTAssertEqual(local.letterSpacing, -0.25)
        XCTAssertEqual(local.indent, .none)
        XCTAssertEqual(local.bodyWeight, .bold)
        XCTAssertEqual(local.compactBlankLines, true)
        XCTAssertEqual(local.justifyText, false)
        XCTAssertEqual(library.readingSettings(for: fixture.text), library.settings)
        XCTAssertEqual(library.readingSettings(for: fixture.epub), library.settings)
        try fixture.assertUnchanged(["appearance.json", "font-display-names.json", "Fonts/\(fixture.fontName)"])
    }

    @MainActor
    private func assertFilesAndSources(_ library: Library, _ fixture: Snapshot) throws {
        for (id, expectedFilename) in [(fixture.markdown, "签页与回信.md"), (fixture.text, "演算.txt"),
                                       (fixture.epub, "IllustratedNovel.epub")] {
            let book = try XCTUnwrap(library.book(id))
            let url = try XCTUnwrap(library.originalURL(for: book))
            XCTAssertEqual(url.lastPathComponent, expectedFilename)
            let source = try BookImportSource(filename: expectedFilename, data: Data(contentsOf: url))
            XCTAssertEqual(source.digest, id, "Original file must still be byte-exact")
            XCTAssertEqual(library.duplicate(of: source)?.id, id, "Old editions must still be recognized")
        }
        try fixture.assertUnchanged(["Covers/\(fixture.epub).jpg"])
    }

    private struct Snapshot {
        let markdown = "f4c1e0f50982282d0a74fac3f489d96388c8e34bbedc3276e44789f0503b0488"
        let text = "7b5db2021d703d2d9c9da57c69cfb8b22dc3e75fc20ad47ee81afcbd9a033b3a"
        let epub = "6d342437a1f754b1696cd217806b4ce2df5f75d97277263ef9d2ea273421275c"
        let fontName = "A0290000-0000-4000-8000-000000000004.ttf"
        let markdownSource = "# 第一章 签页\n\n**留存**：纸页👩🏽‍🚀旁有一枚书签。\n\n# 第二章 回信\n\n原式为 $x^2+1$；笔记「Cafe\u{301}与𠮷」。\n"
        let textSource = "第1章 演算\n公式 $x^2+1$。\n第2章 旁记\n**纸边**记号。"

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Folio-V29-" + UUID().uuidString, isDirectory: true)
        var fontURL: URL { root.appendingPathComponent("Fonts/\(fontName)") }
        let frozen: [String: Data]

        init() throws {
            let inventory = ##"""
            [
              {"id":"\##(markdown)","sourceDigest":"\##(markdown)","title":"签页与回信","author":"测试作者","format":"md",
               "length":71,"position":60,"opened":812345678.25,"pinned":true,"readerOpened":true,
               "returnPosition":26,"formattedReading":false,"chapterReadCoverage":[{"start":0,"end":35}],
               "typography":{"fontName":"FolioQATest-Regular","size":19.5,"lineSpacing":6.5,"paragraphSpacing":3.5,
                             "margin":28,"indent":"不缩进","leftMarginOverride":18,"rightMarginOverride":41,
                             "topPadding":15,"bottomPadding":21,"tracking":-0.25,"compactBlankLines":true,
                             "bodyWeight":"粗体","justifyText":false},
               "marks":[
                 {"id":"A0290000-0000-4000-8000-000000000001","kind":"bookmark","offset":0,"length":0,"quote":"留存","note":"",
                  "anchorPrefix":"# 第一章 签页\n\n**留存**：纸页👩🏽‍🚀"},
                 {"id":"A0290000-0000-4000-8000-000000000002","kind":"highlight","offset":12,"length":2,"quote":"留存","note":""},
                 {"id":"A0290000-0000-4000-8000-000000000003","kind":"note","offset":60,"length":8,"quote":"Cafe\u0301与𠮷","note":"不能丢失的旧笔记"}
               ]},
              {"id":"\##(text)","title":"演算","author":"","format":"txt","length":35,"position":10,
               "opened":812345600,"marks":[],"formattedReading":true},
              {"id":"\##(epub)","sourceDigest":"\##(epub)","title":"旅途手记","author":"林舟","format":"epub",
               "length":55,"position":0,"opened":812345700,"marks":[],"readerOpened":false}
            ]
            """##

            let mdDocument = ##"""
            {"text":"# 第一章 签页\n\n**留存**：纸页👩🏽‍🚀旁有一枚书签。\n\n# 第二章 回信\n\n原式为 $x^2+1$；笔记「Cafe\u0301与𠮷」。\n",
             "chapters":[{"start":0,"bodyStart":10,"number":"第一章","title":"签页","opensPage":true},
                         {"start":35,"bodyStart":45,"number":"第二章","title":"回信","opensPage":true}],
             "markupSource":true}
            """##
            let txtDocument = ##"""
            {"text":"第1章 演算\n公式 $x^2+1$。\n第2章 旁记\n**纸边**记号。",
             "chapters":[{"start":0,"bodyStart":7,"number":"第1章","title":"演算","opensPage":true},
                         {"start":19,"bodyStart":26,"number":"第2章","title":"旁记","opensPage":true}]}
            """##
            let epubDocument = ##"""
            {"text":"第一章 启程\n第一段完整的正文。\n河上有一座石桥\n旧桥的图注。\n第二章 河边\n最后一段在这里。👩🏽‍🚀\n",
             "chapters":[{"start":0,"bodyStart":7,"number":"第一章","title":"启程","opensPage":true,"captionRanges":[[25,6]]},
                         {"start":32,"bodyStart":39,"number":"第二章","title":"河边","opensPage":true}]}
            """##
            let settings = """
            {"fontName":"FolioQATest-Regular","size":23.5,"lineSpacing":12,"paragraphSpacing":9,
             "margin":29,"indent":"一字缩进","tracking":0.5,"bodyWeight":"常规"}
            """
            let appearance = #"{"interface":"dark","reading":"mist"}"#
            let fontAliases = #"{"\#(fontName)/FolioQATest-Regular":"旧版自定义显示名"}"#
            let bundle = Bundle(for: FolioV29CompatibilityTests.self)
            let font = try XCTUnwrap(bundle.url(forResource: "FolioQATest", withExtension: "ttf"))
            let original = try XCTUnwrap(bundle.url(forResource: "IllustratedNovel", withExtension: "epub"))
            // A frozen JPEG of the existing EPUB test cover, not a production asset.
            let cover = try XCTUnwrap(Data(base64Encoded:
                "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAUEBAUEAwUFBAUGBgUGCA4JCAcHCBEMDQoOFBEVFBMRExMWGB8bFhceFxMTGyUcHiAhIyMjFRomKSYiKR8iIyL/2wBDAQYGBggHCBAJCRAiFhMWIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiL/wAARCAAqAB4DASIAAhEBAxEB/8QAFgABAQEAAAAAAAAAAAAAAAAAAAUH/8QAGBAAAwEBAAAAAAAAAAAAAAAAABRhARH/xAAXAQEAAwAAAAAAAAAAAAAAAAAAAwQF/8QAFhEBAQEAAAAAAAAAAAAAAAAAABIR/9oADAMBAAIRAxEAPwDI1IFIX1IFIbssiUBSBSF9SBSCSV9SBSF9SBSE8rMICkCkL6kCkEkL6kCkKnMHMJsWJS1IFIVOYOYMJf/Z"
            ))
            frozen = [
                "library.json": Data(inventory.utf8), "library-recovery.json": Data(inventory.utf8),
                "Books/\(markdown).json": Data(mdDocument.utf8), "Books/\(text).json": Data(txtDocument.utf8),
                "Books/\(epub).json": Data(epubDocument.utf8),
                "Originals/\(markdown)/签页与回信.md": Data(markdownSource.utf8),
                "Originals/\(text)/演算.txt": Data(textSource.utf8),
                "Originals/\(epub)/IllustratedNovel.epub": try Data(contentsOf: original),
                "Covers/\(epub).jpg": cover,
                "reading.json": Data(settings.utf8), "appearance.json": Data(appearance.utf8),
                "font-display-names.json": Data(fontAliases.utf8), "Fonts/\(fontName)": try Data(contentsOf: font)
            ]
            do {
                for (path, data) in frozen {
                    let url = root.appendingPathComponent(path)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url)
                }
            } catch {
                try? FileManager.default.removeItem(at: root)
                throw error
            }
        }

        func assertUnchanged(_ paths: [String], file: StaticString = #filePath, line: UInt = #line) throws {
            for path in paths {
                XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)),
                               try XCTUnwrap(frozen[path]), path, file: file, line: line)
            }
        }

        func documentText(for bookID: String) throws -> Data {
            let bytes = try XCTUnwrap(frozen["Books/\(bookID).json"])
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            return Data(try XCTUnwrap(fields["text"] as? String).utf8)
        }

        func cleanUp() {
            CTFontManagerUnregisterFontsForURL(fontURL as CFURL, .process, nil)
            try? FileManager.default.removeItem(at: root)
        }
    }
}
