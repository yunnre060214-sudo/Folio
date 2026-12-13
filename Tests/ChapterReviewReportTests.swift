import XCTest
@testable import Folio

final class ChapterReviewReportTests: XCTestCase {
    func testRepeatedLabelTargetsEachLaterCanonicalOccurrence() throws {
        let chapters = [
            chapter(0, "第十九章", "渡口旧事"),
            chapter(400, "第十九章", "渡口旧事"),
            chapter(900, "第十九章", "渡口旧事"),
        ]
        var report = ChapterReport()
        report.inspect(chapters)
        let scan = ChapterScan(chapters: chapters, report: report)

        XCTAssertEqual(report.reviewCount, 2)
        XCTAssertEqual(report.warnings, ["2 个标题或编号重复"])
        XCTAssertEqual(report.examples.count, 2)
        XCTAssertEqual(report.examples.first, report.examples.last)
        XCTAssertEqual(Set(report.reviewExamples.map(\.id)).count, 2)
        XCTAssertEqual(report.reviewExamples.map(\.chapterStart), [400, 900])
        XCTAssertEqual(report.reviewExamples.compactMap { scan.chapter(for: $0)?.bodyStart }, [410, 910])
    }

    func testScannedRepeatedChapterResolvesToTheSecondBodyInUTF16() throws {
        let source = """
        第十九章 渡口旧事

        🌊 第一处原文先写旧船、盐和码头。

        第十九章 渡口旧事

        第二处原文只写信封、纸页和墨水。

        第二十章 归乡

        末章正文延续了故事。
        """
        let scan = try TextImport.scanChapters(in: source, rule: .numbered)
        let duplicate = try XCTUnwrap(scan.report.reviewExamples.first { $0.issue == .duplicate })
        let original = source as NSString
        let laterBody = original.range(of: "第二处原文")
        let exactChapter = try XCTUnwrap(scan.chapter(for: duplicate))
        XCTAssertEqual(scan.report.duplicateCount, 1)
        XCTAssertEqual(exactChapter.bodyStart, laterBody.location)
        XCTAssertEqual(exactChapter.number, "第十九章")
        XCTAssertGreaterThan(exactChapter.start, original.range(of: "第一处原文").location)
    }

    func testOneChapterCanHaveTwoKindsWithDistinctStableIDsAndSixExampleLimit() {
        let chapters = (0..<9).map { index in
            chapter(index * 100, index == 1 ? "第四章" : "第一章", "同名")
        }
        var report = ChapterReport()
        report.inspect(chapters)
        let firstIDs = report.reviewExamples.map(\.id)
        XCTAssertEqual(report.duplicateCount, 8)
        XCTAssertEqual(report.numberingCount, 2)
        XCTAssertEqual(report.reviewCount, 10)
        XCTAssertEqual(firstIDs.count, 6)
        XCTAssertEqual(Set(firstIDs).count, firstIDs.count)
        XCTAssertEqual(report.reviewExamples.filter { $0.chapterStart == 100 }.map(\.issue), [.duplicate, .numbering])

        report.inspect(chapters)
        XCTAssertEqual(report.reviewExamples.map(\.id), firstIDs)
        XCTAssertEqual(report.reviewCount, 10)
    }

    func testVolumeResetsTitleNumberAndSequenceChecks() {
        let chapters = [
            chapter(0, "第一卷", "旧岸"),
            chapter(100, "第五章", "渡口"),
            chapter(200, "第二卷", "新岸"),
            chapter(300, "第一章", "渡口"),
            chapter(400, "第三章", "异乡"),
        ]
        var report = ChapterReport()
        report.inspect(chapters)
        XCTAssertEqual(report.recognized, 5)
        XCTAssertEqual(report.duplicateCount, 0)
        XCTAssertEqual(report.numberingCount, 1)
        XCTAssertEqual(report.reviewExamples.map(\.chapterStart), [400])
        XCTAssertEqual(report.reviewExamples.map(\.issue), [.numbering])
    }

    func testInformationalWarningsDoNotRequireCorrectionAndStagedRenameLeavesCoordinatesIntact() throws {
        var report = ChapterReport()
        report.contentsEntries = 3
        report.weakEntries = 2
        let source = chapter(500, "第三章", "旧标题")
        report.inspect([source])
        XCTAssertEqual(report.reviewWarnings.map(\.id), [.contents, .weakNumbering])
        XCTAssertEqual(report.reviewCount, 0)
        XCTAssertFalse(report.needsReview)

        XCTAssertNil(ChapterReviewTitle.rename(source, to: " \n "))
        let edited = try XCTUnwrap(ChapterReviewTitle.rename(source, to: "  第四章 新标题  "))
        XCTAssertEqual(edited.start, source.start)
        XCTAssertEqual(edited.bodyStart, source.bodyStart)
        XCTAssertEqual(edited.number, "第四章")
        XCTAssertEqual(edited.title, "新标题")
        XCTAssertTrue(edited.opensPage)
        XCTAssertEqual(source.displayTitle, "第三章  旧标题")
    }

    private func chapter(_ start: Int, _ number: String, _ title: String) -> Chapter {
        Chapter(start: start, bodyStart: start + 10, number: number, title: title, opensPage: false)
    }
}
