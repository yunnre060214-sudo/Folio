import XCTest

final class ReadingPaperPreferencesUITests: XCTestCase {
    @MainActor
    func testPaperSwatchRemainsSelectedWhenChangingInterfaceAppearance() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        app.buttons["阅读偏好"].tap()

        let cream = app.buttons["reading-paper-cream"]
        XCTAssertTrue(cream.waitForExistence(timeout: 5))
        let preferences = app.scrollViews.firstMatch
        for _ in 0..<3 where !cream.isHittable { preferences.swipeUp() }
        XCTAssertTrue(cream.isHittable)
        cream.tap()
        XCTAssertTrue(cream.isSelected)

        let appearance = app.buttons["界面外观"]
        for _ in 0..<3 where !appearance.isHittable { preferences.swipeUp() }
        XCTAssertTrue(appearance.isHittable)
        appearance.tap()
        let dark = app.buttons["深色"]
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        dark.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "深色"), object: appearance)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        XCTAssertTrue(cream.isSelected, "Changing app chrome must not overwrite the explicit paper selection")
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
