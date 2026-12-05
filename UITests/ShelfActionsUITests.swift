import XCTest

final class ShelfActionsUITests: XCTestCase {
    @MainActor
    func testShelfLongPressKeepsBookClosedAndDeletionCanBeCancelled() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        XCTAssertTrue(app.staticTexts["shelf.brand"].waitForExistence(timeout: 10))
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 10))
        book.press(forDuration: 0.65)
        let pin = app.buttons["置顶"]
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["编辑书籍"].exists)
        XCTAssertFalse(app.staticTexts["reader.progress"].exists)
        pin.tap()
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        XCTAssertTrue((book.value as? String)?.contains("已置顶") == true)

        book.press(forDuration: 0.65)
        let delete = app.buttons["删除书籍"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["取消置顶"].exists)
        delete.tap()
        XCTAssertTrue(app.staticTexts["删除书籍及其阅读记录？"].waitForExistence(timeout: 5))
        app.buttons["folio.options.cancel"].tap()
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["reader.progress"].exists)

        app.buttons["书架排序"].tap()
        let sortByTitle = app.buttons["书名"]
        XCTAssertTrue(sortByTitle.waitForExistence(timeout: 5))
        sortByTitle.tap()
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        book.tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 10))
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
