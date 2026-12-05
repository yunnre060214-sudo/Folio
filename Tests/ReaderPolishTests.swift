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

    func testCoverageMergesPagesButLeavesSkippedTextUnread() throws {
        var coverage = ReadingCoverage()
        XCTAssertTrue(coverage.insert(80..<120))
        XCTAssertTrue(coverage.insert(0..<30))
        XCTAssertFalse(coverage.contains(0..<120))
        XCTAssertFalse(coverage.contains(30..<80))
        XCTAssertTrue(coverage.insert(25..<85))
        XCTAssertTrue(coverage.contains(0..<120))
        XCTAssertFalse(coverage.insert(15..<45))
        XCTAssertFalse(coverage.contains(120..<120))
        XCTAssertEqual(try JSONDecoder().decode(ReadingCoverage.self, from: JSONEncoder().encode(coverage)), coverage)
    }

    @MainActor
    func testLegacyProgressDoesNotBackfillCoverageAndNewCoverageSurvivesCheckpoint() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let book = Book(id: "fixture", title: "旧书", author: "", format: .txt, length: 150, position: 80)
        try JSONEncoder().encode([book]).write(to: root.appendingPathComponent("library.json"))
        let library = Library(root: root)
        XCTAssertNil(library.book(book.id)?.readingCoverage)
        library.recordReadRange(80..<120, for: book.id)
        library.recordReading(book.id, position: 120)
        await withCheckedContinuation { (didFlush: CheckedContinuation<Void, Never>) in
            library.flushReadingActivity { didFlush.resume() }
        }
        let stored = try XCTUnwrap(Library(root: root).book(book.id))
        XCTAssertEqual(stored.position, 120)
        XCTAssertTrue(stored.readingCoverage?.contains(80..<120) == true)
        XCTAssertFalse(stored.readingCoverage?.contains(0..<120) == true)
    }
}
