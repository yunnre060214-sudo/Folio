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
