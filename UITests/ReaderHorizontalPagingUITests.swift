import UIKit
import XCTest

final class ReaderHorizontalPagingUITests: XCTestCase {
    @MainActor
    func testHorizontalPageLandsThenReversesWithoutChangingBookmark() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-folio.pageTurnStyle", "slide"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        let progress = app.staticTexts["reader.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        let initial = progress.label
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.40))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.40))
        right.press(forDuration: 0.04, thenDragTo: left)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", initial), object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 5), .completed)
        left.press(forDuration: 0.04, thenDragTo: right)
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", initial), object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 5), .completed)
        XCTAssertFalse(app.buttons["reader.pageBookmark"].exists)
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
