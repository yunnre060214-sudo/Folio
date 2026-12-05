import XCTest

final class ReaderSelectionUITests: XCTestCase {
    @MainActor
    func testReaderSelectionUsesItsOwnActionBar() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.155)).press(forDuration: 0.8)
        let across = app.buttons["跨页选择"]
        XCTAssertTrue(across.waitForExistence(timeout: 5))
        for label in ["复制", "划线", "写笔记", "在此分章"] { XCTAssertTrue(app.buttons[label].isHittable) }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Reader text selection with flat action bar"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        across.tap()
        XCTAssertTrue(app.staticTexts["翻页后长按另一端"].waitForExistence(timeout: 5))
        app.buttons["取消跨页选择"].tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
