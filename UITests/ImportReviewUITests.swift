import XCTest

final class ImportReviewUITests: XCTestCase {
    @MainActor
    func testBatchPausesForDifferentEditionAndCommitsTwoSeparateBooks() {
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader","-folio-test-import-review","-folio-test-session",UUID().uuidString]
        app.launch()
        let fixture = app.buttons["test.import"]
        XCTAssertTrue(fixture.waitForExistence(timeout:8)); fixture.tap()
        let bulk = app.buttons["导入本书及其余书籍"]
        XCTAssertTrue(bulk.waitForExistence(timeout:10)); bulk.tap()
        let keep = app.buttons["import.commit"]
        XCTAssertTrue(keep.waitForExistence(timeout:10))
        XCTAssertEqual(keep.label, "作为另一本导入"); keep.tap()
        XCTAssertTrue(app.staticTexts["已导入 2 本"].waitForExistence(timeout:8))
        app.buttons["import.done"].tap()
        XCTAssertTrue(fixture.waitForExistence(timeout:5)); fixture.tap()
        XCTAssertTrue(app.buttons["更新原书目录"].waitForExistence(timeout:10))
        // Dismissing the sheet is not an explicit skip. The pending item must
        // remain intact so the user can adjust encoding or chapter rules.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24)).tap()
        let reopen = app.buttons["import.duplicate.reopen"]
        XCTAssertTrue(reopen.waitForExistence(timeout: 8))
        XCTAssertEqual(reopen.label, "处理重复原文件")
        reopen.tap()
        XCTAssertTrue(app.buttons["保留两本"].waitForExistence(timeout: 8))
        app.buttons["保留两本"].tap()
        let status = app.staticTexts["import.duplicate.position"]
        let second = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", "第 2 项，共 2 项 · 剩余 0 项"),
            object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 10), .completed)
        XCTAssertTrue(app.buttons["更新原书目录"].waitForExistence(timeout:10))
        let skip = app.buttons["folio.options.cancel"]
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        XCTAssertEqual(skip.label, "跳过")
        skip.tap()
        XCTAssertTrue(app.staticTexts["已导入 1 本"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["已跳过 1 项"].exists)
    }
}
