import XCTest

final class ReaderDirectoryUITests: XCTestCase {
    @MainActor
    func testOnlyTheChapterReadOnScreenIsMarkedRead() async throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-reading-coverage",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        let progress = app.staticTexts["reader.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36))
        let directory = app.buttons["目录"]
        center.tap()
        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        directory.tap()
        XCTAssertTrue(app.textFields["搜索章节"].waitForExistence(timeout: 5))
        let first = app.buttons["试读章节"]
        let skipped = app.buttons["可跳过的章节"]
        let destination = app.buttons["单页章节"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        XCTAssertEqual(first.value as? String, "未读")
        XCTAssertEqual(skipped.value as? String, "未读")
        XCTAssertEqual(destination.value as? String, "未读")
        destination.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(4))
        center.tap()
        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        app.buttons["书架"].tap()
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        book.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        center.tap()
        XCTAssertTrue(directory.waitForExistence(timeout: 5))
        directory.tap()
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        XCTAssertEqual(destination.value as? String, "已读")
        XCTAssertEqual(first.value as? String, "未读")
        XCTAssertEqual(skipped.value as? String, "未读")
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
