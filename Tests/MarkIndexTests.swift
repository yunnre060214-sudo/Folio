import Foundation
import XCTest
@testable import Folio

final class MarkIndexTests: XCTestCase {
    func testDirectoryEditsKeepUUIDSourceAndRecomputeChapterLabels() throws {
        let raw = "第1章 雨\n窗外的雨停了。\n第2章 桥\n👩🏽‍🚀跨过桥，窗外的雨停了。"
        let doc = try TextImport.read(raw, markdown: false)
        let src = doc.text as NSString
        let target = src.range(of: "窗外的雨停了", options: .backwards)
        let marks = [
            ReadingMark(kind: .bookmark, offset: target.location, quote: "", anchorPrefix: ReadingMark.prefix(in: src, at: target.location)),
            ReadingMark(kind: .highlight, offset: target.location, length: target.length, quote: src.substring(with: target)),
            ReadingMark(kind: .note, offset: target.location, length: target.length, quote: src.substring(with: target), note: "手记")
        ]
        var renamed = doc; renamed.chapters[1].title = "新章名"
        var merged = renamed; merged.chapters.removeLast()
        let rescanned = try TextImport.read(raw, markdown: false)
        for directory in [doc, renamed, merged, rescanned] {
            let index = MarkIndex(marks: marks, document: directory, source: src)
            XCTAssertEqual(index.validIDs, Set(marks.map(\.id)))
            let title = directory.chapters[directory.index(containing: target.location)].displayTitle
            XCTAssertTrue(index.rows.allSatisfy { $0.chapter == title && $0.mark.offset == target.location })
            XCTAssertEqual(index.rows.first(where: { $0.mark.kind == .note })?.mark, marks[2])
        }
    }

    func testLegacyEmptyQuoteAndSamePageBookmarksRemainIndependent() throws {
        let data = Data(#"{"id":"10000000-0000-0000-0000-000000000001","kind":"bookmark","offset":0,"length":0,"quote":"","note":""}"#.utf8)
        let legacy = try JSONDecoder().decode(ReadingMark.self, from: data)
        XCTAssertNil(legacy.anchorPrefix)
        let doc = try TextImport.read("窗外有灯。屋里有灯。", markdown: false)
        let second = ReadingMark(kind: .bookmark, offset: 5, quote: "")
        let index = MarkIndex(marks: [second, legacy], document: doc, source: doc.text as NSString)
        XCTAssertEqual(index.rows.map(\.ordinal), [1, 2])
        XCTAssertEqual(index.rows.map(\.id), [legacy.id, second.id])
        XCTAssertEqual(index.rows.map(\.mark).filter { $0.id != second.id }, [legacy])
    }

    func testDamagedAndNonLiteralRangesAreRetainedButAreNotJumpTargets() throws {
        let src = "Cafe\u{301} 👩🏽‍🚀 同句 同句" as NSString
        let valid = src.range(of: "👩🏽‍🚀")
        let failures = [
            ReadingMark(kind: .highlight, offset: -1, length: 1, quote: "C"),
            ReadingMark(kind: .note, offset: 1, length: Int.max, quote: "a"),
            ReadingMark(kind: .bookmark, offset: NSNotFound, quote: ""),
            ReadingMark(kind: .highlight, offset: valid.location + 1, length: 1, quote: "x"),
            ReadingMark(kind: .note, offset: 0, length: 4, quote: "Café"),
            ReadingMark(kind: .bookmark, offset: 0, quote: "", anchorPrefix: "换了"),
            ReadingMark(kind: .highlight, offset: 0, length: 2, quote: "同句")
        ]
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "旧书", opensPage: false)
        let index = MarkIndex(marks: failures, document: BookDocument(text: src as String, chapters: [chapter]), source: src)
        XCTAssertTrue(index.validIDs.isEmpty)
        XCTAssertEqual(Set(index.rows.map(\.id)), Set(failures.map(\.id)))
    }

    func testCrossPageNotesAndHighlightsPreserveBackwardAndForwardSources() throws {
        let src = "甲👩🏽‍🚀\r\n\r\n第二章\nCafe\u{301}乙" as NSString
        let a = src.range(of: "👩🏽‍🚀"), b = src.range(of: "e\u{301}")
        for selection in [CrossPageSelection(anchor: a, endpoint: b), CrossPageSelection(anchor: b, endpoint: a)] {
            let text = try XCTUnwrap(selection.text(in: src))
            for kind: ReadingMark.Kind in [.highlight, .note] {
                let mark = ReadingMark(kind: kind, offset: selection.range.location, length: selection.range.length, quote: text)
                XCTAssertTrue(mark.matches(src)); XCTAssertEqual(mark.quote, "👩🏽‍🚀\r\n\r\n第二章\nCafe\u{301}")
            }
        }
    }

    func testFailedNoteCommitRetainsDraftAndDoesNotChangeOriginalIdentity() {
        let mark = ReadingMark(kind: .note, offset: 3, length: 1, quote: "桥", note: "旧笔记")
        var draft = NoteDraft(mark)
        XCTAssertFalse(draft.dirty); draft.text = " 新笔记\n"
        XCTAssertTrue(draft.dirty)
        XCTAssertFalse(draft.commit { _ in false }); XCTAssertTrue(draft.failed)
        XCTAssertEqual(draft.text, " 新笔记\n"); XCTAssertEqual(draft.original.note, "旧笔记")
        XCTAssertTrue(draft.commit { stored in
            XCTAssertEqual(stored.id, mark.id); XCTAssertEqual(stored.offset, 3)
            XCTAssertEqual(stored.quote, "桥"); XCTAssertEqual(stored.note, "新笔记")
            return true
        })
        XCTAssertFalse(draft.failed)
    }
}
