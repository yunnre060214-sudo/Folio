import UIKit
import XCTest

final class ReaderChapterHistoryUITests: XCTestCase {
    @MainActor
    func testSettledChapterIsReadWithoutMarkingChaptersOnEitherSide() async throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-chapter-history",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        let progress = app.staticTexts["reader.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        try await Task.sleep(for: .seconds(2))

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.50)).tap()
        let contents = app.buttons["目录"]
        XCTAssertTrue(contents.waitForExistence(timeout: 5))
        contents.tap()

        let read = app.buttons["本机打开的当前章"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        XCTAssertEqual(read.value as? String, "已阅读")
        XCTAssertEqual(app.buttons["未曾打开的前章"].value as? String, "无已读记录")
        XCTAssertEqual(app.buttons["尚未打开的后章"].value as? String, "无已读记录")
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
