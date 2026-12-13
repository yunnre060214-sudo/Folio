import XCTest

final class ReaderContinuityUITests: XCTestCase {
    @MainActor
    func testDirectoryAndFullTextJumpRetainFirstReturnAndExactHit() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-long-directory",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["排版测试用书"].tap()
        let progress = app.staticTexts["reader.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        let origin = progress.label
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
        center.tap(); app.buttons["目录"].tap()
        let near = app.buttons["directory.chapter.46"]
        XCTAssertTrue(near.waitForExistence(timeout: 7)); near.tap()
        let undo = app.buttons["返回正在读"]
        XCTAssertTrue(undo.waitForExistence(timeout: 7))
        center.tap(); app.buttons["搜索"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 4)); field.tap(); field.typeText("79\n")
        let hit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search.hit.")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 8)); hit.tap()
        XCTAssertTrue(undo.waitForExistence(timeout: 10), app.debugDescription)
        requireUnobscuredNativePage(in: app, buttonID: "返回正在读")
        XCTAssertFalse(field.exists, "The search sheet must have closed after tapping the full width of the hit.")
        XCTAssertTrue(app.staticTexts["目录章节 79"].exists)
        undo.tap()
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", origin), object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 7), .completed)
        XCTAssertFalse(undo.exists)
        #else
        throw XCTSkip("Uses isolated simulator fixtures.")
        #endif
    }

    @MainActor
    func testColdLayoutFailureOffersRetryAndReachesOriginalChapter() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-chapter-history", "-folio-test-layout-retry",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        let retry = app.buttons["reader.layout.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["reader.layout.back"].exists)
        XCTAssertFalse(app.staticTexts["reader.progress"].exists, "The fixture must fail before displaying its first page")
        retry.tap()
        let progress = app.staticTexts["reader.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["本机打开的当前章"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(retry.exists)
        #else
        throw XCTSkip("The isolated failure fixture runs only in a simulator.")
        #endif
    }

    @MainActor
    func testTemporaryChapterJumpKeepsFooterAndReturnsToOriginalLocationAfterRelaunch() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-chapter-history",
                               "-folio-test-session", UUID().uuidString,
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        let progress = app.staticTexts["reader.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        let origin = progress.label
        let left = progress.frame.minX
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.42))
        center.tap()
        app.buttons["目录"].tap()
        let last = app.buttons["尚未打开的后章"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        last.tap()
        let undo = app.buttons["返回正在读"]
        XCTAssertTrue(undo.waitForExistence(timeout: 8))
        let destination = progress.label
        XCTAssertNotEqual(origin, destination)

        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.64))
        center.press(forDuration: 0.04, thenDragTo: end)
        XCTAssertTrue(app.buttons["reader.pageBookmark"].waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, destination, "Showing a mark and return must not hide progress")
        XCTAssertEqual(progress.frame.minX, left, accuracy: 1, "The footer's left origin stays fixed")

        app.terminate()
        app.launch()
        // The session suite persists the active book as well as the isolated disk fixture.
        // Wait for the actual end of cold restore, not an intermediate shelf presentation.
        XCTAssertTrue(undo.waitForExistence(timeout: 18))
        XCTAssertEqual(progress.label, destination)
        XCTAssertTrue(app.buttons["reader.pageBookmark"].exists)
        undo.tap()
        let back = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", origin), object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 5), .completed)
        XCTAssertFalse(undo.exists)
        XCTAssertFalse(app.buttons["reader.pageBookmark"].exists)
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
