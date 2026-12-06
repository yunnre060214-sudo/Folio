import XCTest

final class ShelfContinuityUITests: XCTestCase {
    @MainActor
    func testReturningToFilteredShelfPreservesVisibleBookGroupAndSearch() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = launch(["-folio-test-multi-shelf"])
        app.buttons["搜索书架"].tap()
        let field = app.textFields["shelf.search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("FolioTest\n")
        try checkShelfReturn(app)
        XCTAssertEqual(field.value as? String, "FolioTest")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        #else
        throw XCTSkip("Uses isolated simulator fixtures.")
        #endif
    }

    @MainActor
    func testReturningToCoverShelfPreservesVisibleBookGroup() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = launch(["-folio-test-multi-shelf", "-folio-test-shelf-covers"])
        XCTAssertTrue(app.buttons["切换到列表模式"].exists)
        try checkShelfReturn(app)
        #else
        throw XCTSkip("Uses isolated simulator fixtures.")
        #endif
    }

    @MainActor
    func testLongDirectoryOpensAtCurrentChapterAndCanLocateItAgain() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = launch(["-folio-test-long-directory"])
        app.buttons["排版测试用书"].tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["目录"].tap()

        let current = app.buttons["directory.chapter.45"]
        XCTAssertTrue(waitForHittable(current))
        XCTAssertTrue(current.isSelected)

        for _ in 0..<3 { app.swipeUp() }
        XCTAssertFalse(current.isHittable)
        app.buttons["directory.locateCurrent"].tap()
        XCTAssertTrue(waitForHittable(current))
        XCTAssertTrue(current.isSelected)
        #else
        throw XCTSkip("Uses isolated simulator fixtures.")
        #endif
    }

    @MainActor
    func testDirectoryFilterClearRestoresBrowsingViewportNotReadingChapter() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = launch(["-folio-test-long-directory"])
        app.buttons["排版测试用书"].tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["目录"].tap()
        XCTAssertTrue(waitForHittable(app.buttons["directory.chapter.45"]))
        for _ in 0..<3 { app.swipeUp(velocity: .slow) }
        XCTAssertFalse(app.buttons["directory.chapter.45"].isHittable)
        let visible = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "directory.chapter."))
            .allElementsBoundByIndex.filter { $0.isHittable }
        XCTAssertGreaterThan(visible.count, 2)
        let middleID = visible[visible.count / 2].identifier
        let field = app.searchFields.firstMatch
        field.tap(); field.typeText("12\n")
        XCTAssertTrue(waitForHittable(app.buttons["directory.chapter.12"]))
        app.buttons["清空并返回目录"].tap()
        XCTAssertTrue(waitForHittable(app.buttons[middleID]), app.debugDescription)
        XCTAssertFalse(app.buttons["directory.chapter.45"].isHittable)
        #else
        throw XCTSkip("Uses isolated simulator fixtures.")
        #endif
    }

    @MainActor
    private func launch(_ flags: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + flags
        app.launch()
        XCTAssertTrue(app.staticTexts["shelf.brand"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func checkShelfReturn(_ app: XCUIApplication) throws {
        let first = app.buttons["shelf.book.fixture-0"]
        XCTAssertTrue(waitForHittable(first))
        for _ in 0..<2 { app.swipeUp(velocity: .slow) }
        XCTAssertFalse(first.isHittable)
        let viewport = app.scrollViews.firstMatch.frame
        let onscreen = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "shelf.book.fixture-"))
            .allElementsBoundByIndex.filter {
                $0.isHittable && viewport.insetBy(dx: -0.5, dy: -0.5).contains($0.frame)
            }.sorted {
                // The fixture's initial recent sort is fixture-0, fixture-1, …; do not
                // leave tie-breaking between cells of the same visual row to XCTest.
                index(of: $0) < index(of: $1)
            }
        XCTAssertGreaterThanOrEqual(onscreen.count, 2)
        let neighborID = onscreen[0].identifier
        let openedID = onscreen[1].identifier
        app.buttons[openedID].tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let back = app.buttons["书架"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()

        let locate = app.buttons["shelf.locateLastRead"]
        XCTAssertTrue(locate.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittable(app.buttons[neighborID]))
        locate.tap()
        XCTAssertTrue(waitForHittable(app.buttons[openedID]))
    }

    @MainActor
    private func index(of book: XCUIElement) -> Int {
        Int(book.identifier.split(separator: "-").last ?? "") ?? Int.max
    }

    @MainActor
    private func waitForHittable(_ element: XCUIElement) -> Bool {
        let predicate = NSPredicate { _, _ in element.exists && element.isHittable }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 8) == .completed
    }
}
