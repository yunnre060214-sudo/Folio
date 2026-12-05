import UIKit
import XCTest

final class ReaderQuickBookmarkUITests: XCTestCase {
    @MainActor
    func testSecondPullRemovesSameBookmarkAndRemainsRemovedAfterReopening() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        let progress = app.staticTexts["reader.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        let bookmark = app.buttons["reader.pageBookmark"]
        XCTAssertFalse(bookmark.exists)

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.34))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.55))
        func pull() { start.press(forDuration: 0.04, thenDragTo: end) }
        pull()
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        pull()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: bookmark)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)

        start.tap()
        let back = app.buttons["书架"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        book.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        XCTAssertFalse(bookmark.exists)
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
