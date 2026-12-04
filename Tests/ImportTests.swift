import XCTest
@testable import Folio

final class ImportTests: XCTestCase {
    func testDetectsUTF8UTF16AndLegacyChineseWithManualOverride() throws {
        let simplified = "第1章 雨声\n窗外下着雨。他把书放回了书架。\n第2章 回家\n灯亮了。"
        let traditional = "第一章 雨聲\n窗外下著雨。他把書放回了書架。\n第二章 回家\n燈亮了。"
        let cases: [(TextEncoding, String)] = [
            (.utf8, simplified), (.utf16LE, simplified), (.utf16BE, traditional),
            (.gb18030, simplified), (.big5, traditional)
        ]
        for (encoding, text) in cases {
            let bytes = try XCTUnwrap(text.data(using: try XCTUnwrap(encoding.foundation)))
            let manual = try TextEncoding.decode(bytes, using: encoding)
            XCTAssertEqual(manual.text, text, encoding.rawValue)
            let detected = try TextEncoding.decode(bytes, using: .automatic)
            XCTAssertEqual(detected.encoding, encoding)
            XCTAssertEqual(detected.text, text)
        }
        let bom = Data([0xff, 0xfe]) + (try XCTUnwrap(traditional.data(using: .utf16LittleEndian)))
        XCTAssertEqual(try TextEncoding.decode(bom, using: .automatic).text, traditional)
        XCTAssertThrowsError(try TextEncoding.decode(Data([0, 0, 0, 4, 255]), using: .automatic))
        XCTAssertThrowsError(try TextEncoding.decode(Data([0xff, 0xfe, 0x7a]), using: .automatic))
        XCTAssertThrowsError(try TextEncoding.decode(Data([0xff]), using: .utf8))
    }

    func testChapterRulesAndWarningsHandleVolumesMixedNumbersAndBodyReferences() throws {
        let text = """
        館藏目錄
        第一卷 夜色
        第一章 夜雨
        他在窗前聽雨。
        第１章 重來
        第十四章的情节她早已忘了。
        第三章 門
        門沒有關。
        卷二 橋
        第1章 初見
        她從橋上走過。
        第2十1節 城
        遠處的鐘響了。
        番外２ 醒來
        這是另一個早晨。
        後記
        故事完了。
        """
        let scan = try TextImport.scanChapters(in: text)
        XCTAssertEqual(scan.chapters.map(\.number),
                       ["", "第一卷", "第一章", "第１章", "第三章", "卷二", "第1章", "第2十1節", "番外２", "後記"])
        XCTAssertEqual(scan.report.recognized, 9)
        XCTAssertEqual(scan.report.duplicateCount, 1)
        XCTAssertEqual(scan.report.numberingCount, 2)
        XCTAssertFalse(scan.report.examples.isEmpty)
        let strict = try TextImport.scanChapters(in: text, rule: .numbered)
        XCTAssertFalse(strict.chapters.contains { $0.number == "後記" })
        let single = try TextImport.scanChapters(in: text, rule: .none)
        XCTAssertEqual(single.chapters.map(\.displayTitle), ["正文"])
        XCTAssertEqual(single.report.recognized, 0)
    }

    func testCustomRuleRequiresFullLineAndRejectsInvalidOrSlowExpressions() throws {
        let text = """
        这里引用了幕 1 雾
        幕 1 雾
        林里只看得见白色。
        幕 2 桥
        她走了很久。
        """
        let result = try TextImport.scanChapters(in: text, rule: .custom, pattern: #"幕 [0-9]+ .+"#)
        XCTAssertEqual(result.chapters.map(\.displayTitle), ["引言", "幕 1 雾", "幕 2 桥"])
        XCTAssertThrowsError(try TextImport.scanChapters(in: text, rule: .custom, pattern: "[")) { error in
            XCTAssertEqual(error as? ImportError, .chapterPattern)
        }
        let longLine = String(repeating: "a", count: 145) + "!"
        let started = Date()
        XCTAssertThrowsError(try TextImport.scanChapters(in: longLine, rule: .custom, pattern: "(a+)+$")) { error in
            XCTAssertEqual(error as? ImportError, .chapterPatternTimeout)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testAdFilteringAndRescanningPreserveExpectedTextAndUTF16Coordinates() throws {
        let input = """
        第1章 雨
        本书由某小说网整理。
        本书由主人公亲手制作。
        她关上门。👩🏽‍🚀窗外依然下雨。
        更多精彩小说请访问：https://novels.example
        第2章 桥
        她看到了桥。
        """
        let before = try TextImport.prepare(input, markdown: false)
        let after = try TextImport.prepare(input, markdown: false, filterAds: true)
        XCTAssertEqual(before.document.text, input)
        XCTAssertEqual(after.removedAds, 2)
        XCTAssertTrue(after.document.text.contains("本书由主人公亲手制作。"))
        let source = after.document.text as NSString
        let mark = source.range(of: "👩🏽‍🚀窗外")
        let chapters = try TextImport.scanChapters(in: after.document.text, rule: .none)
        let rescanned = BookDocument(text: after.document.text, chapters: chapters.chapters)
        XCTAssertEqual((rescanned.text as NSString).substring(with: mark), "👩🏽‍🚀窗外")
        XCTAssertEqual(rescanned.text.utf16.count, source.length)
    }

    func testZIPBookBatchReadsSupportedEntriesIndependently() throws {
        let path = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ImportBatch", withExtension: "zip"))
        let batch = try BookLoader.batch([ImportFileAccess(path)])
        XCTAssertTrue(batch.failures.isEmpty)
        XCTAssertEqual(batch.inputs.map(\.label), [
            "ImportBatch.zip / 小说/01-雨声.TXT",
            "ImportBatch.zip / 小说/02-灯.md",
            "ImportBatch.zip / 小说/03-无效.txt"
        ])
        let novel = try BookLoader.prepare(batch.inputs[0].read())
        XCTAssertEqual(novel.item.book.title, "01-雨声")
        XCTAssertEqual(novel.item.document.chapters.first?.title, "雨声")
        XCTAssertTrue(novel.item.document.text.contains("窗外正在下雨"))
        XCTAssertEqual(try BookLoader.prepare(batch.inputs[1].read()).item.book.format, .md)
        XCTAssertThrowsError(try BookLoader.prepare(batch.inputs[2].read()))
        let bytes = try Data(contentsOf: path)
        XCTAssertThrowsError(try ZIP(bytes.dropLast())) { error in
            XCTAssertEqual(error as? ImportError, .archive)
        }
        var damaged = bytes
        let range = try XCTUnwrap(damaged.range(of: Data([0x50, 0x4b, 0x03, 0x04])))
        damaged[range.lowerBound + 8] ^= 0xff
        let corruptArchive = try ZIP(damaged)
        XCTAssertThrowsError(try corruptArchive.data("小说/01-雨声.TXT"))
        XCTAssertNoThrow(try corruptArchive.data("小说/02-灯.md"))

        var oversized = bytes
        let directory = try XCTUnwrap(oversized.range(of: Data([0x50, 0x4b, 0x01, 0x02])))
        let sizeField = directory.lowerBound + 24
        oversized.replaceSubrange(sizeField..<(sizeField + 4), with: [0, 0, 0, 0x10])
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: copy) }
        try oversized.write(to: copy)
        let mixed = try BookLoader.batch([ImportFileAccess(copy)])
        XCTAssertEqual(mixed.failures.count, 1)
        XCTAssertTrue(mixed.failures[0].name.hasSuffix("01-雨声.TXT"))
        XCTAssertTrue(mixed.inputs.contains { $0.label.hasSuffix("02-灯.md") })
    }

    @MainActor
    func testEPUBKeepsNestedContentsFigureTextAndAnOfflineCover() async throws {
        let path = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "IllustratedNovel", withExtension: "epub"))
        let data = try Data(contentsOf: path)
        let source = try BookImportSource(filename: path.lastPathComponent, data: data)
        let preview = try BookLoader.prepare(source)
        XCTAssertEqual(preview.item.book.title, "旅途手记")
        XCTAssertEqual(preview.item.book.author, "林舟")
        XCTAssertEqual(preview.item.document.chapters.map(\.title), ["启程", "河边"])
        XCTAssertTrue(preview.item.document.text.contains("第一段完整的正文。\n河上有一座石桥\n旧桥的图注。"))
        XCTAssertTrue(preview.item.document.text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("最后一段在这里。👩🏽‍🚀"))
        let cover = try XCTUnwrap(preview.cover)
        XCTAssertEqual(cover.prefix(2), Data([0xff, 0xd8]))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        let stored = try await library.storeImport(preview, source: source, decision: .add)
        XCTAssertEqual(try Data(contentsOf: library.coverURL(for: stored.id)), cover)
        let original = try XCTUnwrap(library.originalURL(for: stored))
        XCTAssertEqual(try Data(contentsOf: original), data)
    }

    @MainActor
    func testDuplicateImportOptionsKeepLegacyProgressAndOriginalBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try BookImportSource(filename: "雨.txt", data: Data("""
        第1章 初雨
        本书由某小说网整理。
        她关上了门。👩🏽‍🚀
        第2章 桥
        她看到了桥。
        """.utf8))
        let preview = try BookLoader.prepare(source)
        let firstLibrary = Library(root: root)
        let first = try await firstLibrary.storeImport(preview, source: source, decision: .add)
        let offset = (preview.item.document.text as NSString).range(of: "她关上了门").location
        let note = ReadingMark(kind: .note, offset: offset, length: 6, quote: "她关上了门。", note: "这里")
        firstLibrary.change(first.id) {
            $0.sourceDigest = nil
            $0.title = "我改过的书名"
            $0.position = offset
            $0.marks = [note]
        }
        let library = Library(root: root)
        XCTAssertEqual(library.duplicate(of: source)?.id, first.id)
        let original = try XCTUnwrap(library.originalURL(for: first))
        XCTAssertEqual(try Data(contentsOf: original), source.data)

        let altered = try BookLoader.prepare(source, options: ImportOptions(rule: .none))
        let replaced = try await library.storeImport(altered, source: source, decision: .replace(first.id))
        XCTAssertEqual(replaced.id, first.id)
        XCTAssertEqual(replaced.title, "我改过的书名")
        XCTAssertEqual(replaced.position, offset)
        XCTAssertEqual(replaced.marks, [note])
        let document = try await library.document(first.id)
        XCTAssertEqual(document.chapters.map(\.displayTitle), ["正文"])
        XCTAssertEqual((document.text as NSString).substring(with: NSRange(location: note.offset, length: note.length)), note.quote)

        let cleaned = try BookLoader.prepare(source, options: ImportOptions(filterAds: true))
        do {
            _ = try await library.storeImport(cleaned, source: source, decision: .replace(first.id))
            XCTFail("Changed canonical text must not replace existing reading coordinates")
        } catch {
            XCTAssertEqual(error as? ImportError, .replacementChangesText)
        }
        let copy = try await library.storeImport(cleaned, source: source, decision: .keepBoth)
        XCTAssertNotEqual(copy.id, first.id)
        let reopened = Library(root: root)
        XCTAssertEqual(reopened.books.count, 2)
        XCTAssertEqual(reopened.book(first.id)?.marks, [note])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(reopened.originalURL(for: copy))), source.data)
    }
}
