import Foundation
import XCTest
@testable import Folio

/// Every line of these fixtures is synthetic. Ground truth is given by the
/// literal anchors, not by another invocation of the production recognizer.
final class ImportUpgradeTests: XCTestCase {
    func testDecoratedVolumeReferencesAndPunctuatedTitlesHaveExactSourceOffsets() throws {
        let lines = ["小引", "════ 第一卷　倒影 ════", "第１章 纸船", "👩🏽‍🚀拾起一张纸。", "第二章 谁说“不能回去”？",
                     "1. 工具箱：纸笔", "2. 工程单：三张", "第七节，则是旧条文。", "第三章 船靠岸", "一扇小窗。",
                     "※ 第二卷 灯火 ※", "第1章 重逢", "一盏灯亮了。", "后记", "纸上是 e\u{301} 。"]
        let raw = lines.joined(separator: "\r\n")
        let preview = try TextImport.prepare(raw, markdown: false), doc = preview.document
        let source = doc.text as NSString, actual = doc.chapters.filter(\.opensPage)
        XCTAssertEqual(doc.text, lines.joined(separator: "\n"))
        XCTAssertEqual(actual.map(\.start), [1,2,4,8,10,11,13].map { source.range(of: lines[$0]).location })
        XCTAssertEqual(actual.filter { TextImport.isVolume($0.number) }.map(\.title), ["倒影","灯火"])
        XCTAssertEqual(actual[2].title, "谁说“不能回去”？")
        XCTAssertEqual(actual[0].bodyStart, actual[1].start)
        XCTAssertTrue(source.substring(from: actual[1].bodyStart).hasPrefix("👩🏽‍🚀"))
        XCTAssertEqual(preview.scan.report.numberingCount, 0)
        try doc.validate(in: source)
        let rescanned = try TextImport.scanChapters(in: raw)
        XCTAssertEqual(rescanned.chapters.filter(\.opensPage).map(\.start),
                       [1,2,4,8,10,11,13].map { (raw as NSString).range(of: lines[$0]).location })
    }

    func testPrintedContentsRequiresLaterEvidenceAndNeverDeletesBody() throws {
        let catalogue = "目錄\n第1章 北\n第2章 南\n第3章 西\n"
        let body = "第1章 北\n北窗很小。\n第2章 南\n南窗很高。\n第3章 西\n门关了。"
        for prefix in [catalogue, String(catalogue.dropFirst(3))] {
            let full = prefix + body, p = try TextImport.prepare(full, markdown: false)
            XCTAssertEqual(p.scan.report.contentsEntries, 3)
            XCTAssertEqual(p.document.chapters.filter(\.opensPage).map(\.number), ["第1章","第2章","第3章"])
            XCTAssertEqual(p.document.chapters.filter(\.opensPage).first?.start, prefix.utf16.count)
            XCTAssertEqual(p.document.text, full)
        }
        let other = "目录\n第1章 灯 …… 10\n第2章 桥 ...... 18\n第1章 灯\n纸上有字。\n第2章 桥\n窗外有雨。"
        let p = try TextImport.prepare(other, markdown: false)
        XCTAssertEqual(p.scan.report.contentsEntries, 2)
        XCTAssertEqual(p.scan.report.recognized, 2)
        let repeated = try TextImport.scanChapters(in: "第1章 雨\n第一场雨。\n第1章 雨\n又一场雨。")
        XCTAssertEqual(repeated.report.recognized, 2)
        XCTAssertEqual(repeated.report.duplicateCount, 1)
        XCTAssertEqual(repeated.report.contentsEntries, 0)
    }

    func testWeakListsNeedIndependentBodyAndMatchingNumberingSystem() throws {
        let lists = "购置清单\n1. 小刀\n2. 白纸\n3. 杯子\n买好了。"
        XCTAssertEqual(try TextImport.scanChapters(in: lists).report.recognized, 0)
        let prose = "第一章 山\n1. 河岸\n阳光照着河。\n2. 树枝\n风吹过屋顶。\n第二章 云\n云很白。"
        XCTAssertEqual(try TextImport.scanChapters(in: prose).report.recognized, 2)
        for labels in [["1. 河","2. 桥","3. 门"], ["一、河","二、桥","三、门"], ["１．河","２．桥","３．门"]] {
            let text = labels.map { $0 + "\n这是独立正文。\n" }.joined()
            XCTAssertEqual(try TextImport.scanChapters(in: text).report.recognized, 3, labels.description)
        }
    }

    func testCombinedVolumePlusChapterAndRomanPartsKeepRealPositions() throws {
        let text = "PART II\n第一卷 云图 | 第1章 春光\n桥边有灯。\nChapter II: Echo\nA boat came back.\nChapter IV: Shore\nThe boat stopped."
        let s = try TextImport.scanChapters(in: text), h = s.chapters.filter(\.opensPage)
        XCTAssertEqual(h.map(\.number), ["PART II","第一卷","第1章","Chapter II","Chapter IV"])
        XCTAssertEqual(h[1].bodyStart, h[2].start)
        XCTAssertEqual(h[2].start, (text as NSString).range(of: "第1章").location)
        XCTAssertEqual(s.report.numberingCount, 1)
        XCTAssertTrue(TextImport.isVolume(h[0].number))
        XCTAssertNil(TXTDirectory.roman("IIX"))
    }

    func testLongUnbrokenTextEmptyChapterAndCorruptionWarnings() throws {
        let text = String(repeating:"一艘小船。",count:2_000)
        XCTAssertTrue(try TextImport.scanChapters(in:text).report.noHeadingsInLongText)
        XCTAssertFalse(try TextImport.scanChapters(in:text,rule:.none).report.needsReview)
        let long = try TextImport.scanChapters(in:"第1章 海\n"+String(repeating:text,count:7)+"\n第2章 空")
        XCTAssertEqual(long.report.emptyHeadings, 1)
        XCTAssertEqual(long.report.longBlocks, 1)
        XCTAssertFalse(long.chapters.last!.opensPage)
        let source = try BookImportSource(filename:"字.txt", data: Data("甲锟斤拷，乙锟斤拷。".utf8))
        let preview = try BookLoader.prepare(source)
        XCTAssertNotNil(preview.encodingWarning)
        XCTAssertTrue(preview.needsReview)
        XCTAssertEqual(preview.item.document.text, "甲锟斤拷，乙锟斤拷。")
    }

    func testRecoveryMessagesDistinguishBytesAccessSpaceAndArchiveLimits() {
        XCTAssertFalse(ImportIssue(ImportError.archive, name:"坏.epub").canRetry)
        XCTAssertTrue(ImportIssue(ImportError.archive, name:"坏.epub").message.contains("EPUB"))
        XCTAssertTrue(ImportIssue(ImportError.archive, name:"坏.zip").message.contains("ZIP"))
        XCTAssertTrue(ImportIssue(ImportError.tooLarge).message.contains("80 MiB"))
        XCTAssertFalse(ImportIssue(ImportError.unsupportedCompression).canRetry)
        let full = NSError(domain:NSCocoaErrorDomain,code:NSFileWriteOutOfSpaceError)
        let outer = NSError(domain:"outer",code:0,userInfo:[NSUnderlyingErrorKey:full])
        XCTAssertTrue(ImportIssue(outer).message.contains("空间不足"))
        XCTAssertTrue(ImportIssue(outer).canRetry)
        let access = NSError(domain:NSCocoaErrorDomain,code:NSFileReadNoPermissionError)
        XCTAssertFalse(ImportIssue(access).canRetry)
    }

    @MainActor func testSameTitleDifferentBytesCannotReplaceEvenWhenDecodedTextIsIdentical() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let lib = Library(root:root), original = "第1章 书页\n保留👩🏽‍🚀与字形。"
        let a = try BookImportSource(filename:"海岸.txt", data: Data(original.utf8))
        let b = try BookImportSource(filename:"海岸.txt", data: Data([255,254]) + XCTUnwrap(original.data(using:.utf16LittleEndian)))
        let p = try BookLoader.prepare(a), q = try BookLoader.prepare(b)
        let first = try await lib.storeImport(p,source:a,decision:.add)
        XCTAssertNil(lib.duplicate(of:b))
        XCTAssertEqual(lib.sameTitle(as:q.item.book.title,excluding:b)?.id, first.id)
        do { _ = try await lib.storeImport(q,source:b,decision:.replace(first.id)); XCTFail("different source bytes") }
        catch { XCTAssertEqual(error as? ImportError, .replacementSourceMismatch) }
        let second = try await lib.storeImport(q,source:b,decision:.add)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(try Data(contentsOf:XCTUnwrap(lib.originalURL(for:first))), a.data)
        XCTAssertEqual(try Data(contentsOf:XCTUnwrap(lib.originalURL(for:second))), b.data)
        XCTAssertEqual(Library(root:root).books.count, 2)
    }
}
