import UIKit
import XCTest
@testable import Folio

final class ReaderPolishTests: XCTestCase {
    func testChapterFacesAndSizesDoNotFollowProseTypography() {
        let original = PageGeometry(width: 390, height: 770, topInset: 55, bottomInset: 34,
                                    settings: ReadingSettings())
        var edited = original
        edited.settings.fontName = "Menlo-Regular"
        edited.settings.bodyWeight = .bold
        edited.settings.size = 32

        XCTAssertNotEqual(original.font.pointSize, edited.font.pointSize)
        XCTAssertEqual(original.numberFont.fontName, edited.numberFont.fontName)
        XCTAssertEqual(original.titleFont.fontName, edited.titleFont.fontName)
        XCTAssertEqual(edited.numberFont.pointSize, 26)
        XCTAssertEqual(edited.titleFont.pointSize, 32)
        XCTAssertNotEqual(edited.titleFont.fontName, edited.font.fontName)
        XCTAssertTrue(edited.titleFont.fontName.contains("Bold") ||
                      edited.titleFont.fontDescriptor.symbolicTraits.contains(.traitBold))
    }

    func testEditorialFontRolesAndLayoutIdentity() {
        XCTAssertEqual(EditorialFaces.Role.display.rawValue, "FZDBSK--GBK1-0")
        XCTAssertEqual(EditorialFaces.Role.runningTitle.rawValue, "FZXBSK--GBK1-0")
        let geometry = PageGeometry(width: 320, height: 660, topInset: 20, bottomInset: 0,
                                    settings: ReadingSettings())
        var installed = geometry
        installed.editorialFaces = EditorialFaces(hasDisplay: true, hasRunningTitle: true)
        XCTAssertNotEqual(geometry, installed, "A font change must invalidate opening geometry and hosted pages")
        XCTAssertEqual(geometry.runningTitleFont.pointSize, 14)
        var editedBody = geometry
        editedBody.settings.fontName = "Menlo-Regular"
        editedBody.settings.size = 38
        XCTAssertEqual(geometry.runningTitleFont.fontName, editedBody.runningTitleFont.fontName)
    }

    func testOpeningCompositionForShortBodyLongNameAndTitleOnlyLeaf() {
        let c = Chapter(start: 0, bodyStart: 3, number: "第五章", title: "潮声", opensPage: true)
        var g = PageGeometry(width: 390, height: 740, topInset: 59, bottomInset: 34, settings: ReadingSettings())
        let short = g.opening(for: c, short: true)
        XCTAssertLessThan(short.bodyY, g.opening(for: c).bodyY)
        XCTAssertGreaterThan(g.opening(for: c, short: true, titleOnly: true).headerY, short.headerY)
        g.width = 320; g.height = 350; g.settings.size = 34
        var long = c; long.title = String(repeating: "超长标题", count: 20)
        let compact = g.opening(for: long)
        XCTAssertGreaterThanOrEqual(compact.titleLines, 1)
        XCTAssertGreaterThan(compact.bodyY, compact.headerY + g.numberFont.lineHeight)
        XCTAssertLessThan(compact.bodyY + g.font.lineHeight, g.bodyBottom)
        long.number = "第一卷"; long.title = "第一 卷"
        XCTAssertEqual(long.displayTitle, "第一卷")
        long.number = ""; long.title = "后记"
        XCTAssertEqual(long.displayTitle, "后记")
        long.title = ""
        XCTAssertEqual(g.opening(for: long).bodyY, g.normalBodyTop)
    }

    func testPageSeamsRespectPairedPunctuationAndShortMixedTokens() {
        for (sample, split, expected) in [("灯火。一", 2, 1), ("他说「明天", 3, 2),
                                           ("测于12:30整", 5, 2), ("版本v2.5.0版", 4, 2)] {
            XCTAssertEqual(ReaderLineBreak.seam(in: sample as NSString, start: 0, proposed: split), expected)
        }
        let joined = "甲👩🏽‍🚀，乙" as NSString
        let comma = joined.range(of: "，").location
        XCTAssertEqual(ReaderLineBreak.seam(in: joined, start: 0, proposed: comma), 1)
        XCTAssertEqual(ReaderLineBreak.seam(in: "aVeryLongUndelimitedToken" as NSString, start: 0, proposed: 7), 7)
    }

    func testReservedFontDoesNotLeakIntoBodyOrMasqueradeAsInstalled() {
        let faces = EditorialFaces()
        for role in EditorialFaces.Role.allCases {
            XCTAssertTrue(faces.status(role).contains("替代"))
            var settings = ReadingSettings()
            settings.fontName = role.rawValue
            XCTAssertEqual(settings.font(size: 20), UIFont.systemFont(ofSize: 20))
        }
    }

    func testHighContrastMarksCanBeDistinguishedWithoutColor() throws {
        let text = "甲乙丙丁戊" as NSString
        let c = Chapter(start: 0, bodyStart: 0, number: "", title: "示例", opensPage: false)
        let g = PageGeometry(width: 320, height: 530, topInset: 20, bottomInset: 0, settings: ReadingSettings())
        let layout = try Pagination(chapter: c, bodyRange: NSRange(location: 0, length: text.length), source: text, geometry: g)
        let marks = [ReadingMark(kind: .highlight, offset: 0, length: 1, quote: "甲"),
                     ReadingMark(kind: .note, offset: 1, length: 1, quote: "乙")]
        let page = layout.attributedPage(0, marks: marks, paper: .dark, searchMatch: NSRange(location: 2, length: 1),
                                         increasedContrast: true)
        let patterns = try (0..<3).map { try XCTUnwrap(page.attribute(.underlineStyle, at: $0, effectiveRange: nil) as? Int) }
        XCTAssertEqual(Set(patterns).count, 3)
        XCTAssertEqual(page.string, text as String)
    }

    func testTypographyFootprintIncludesHomeIndicatorArea() {
        let available: CGFloat = 760
        let top: CGFloat = 50
        let bottom: CGFloat = 34
        let visible = ReaderTypographySheetSizing.contentHeight(
            availableHeight: available, topInset: top, bottomInset: bottom, accessibility: false
        ) + bottom
        XCTAssertEqual(visible, (available + top + bottom) * 0.40, accuracy: 0.001)
        let accessible = ReaderTypographySheetSizing.contentHeight(
            availableHeight: available, topInset: top, bottomInset: bottom, accessibility: true
        ) + bottom
        XCTAssertGreaterThan(accessible, visible)
        XCTAssertLessThan(accessible, available)
    }
}
