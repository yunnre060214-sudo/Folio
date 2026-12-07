import XCTest

final class ImportReviewUITests: XCTestCase {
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
        app.buttons["保留两本"].tap()
        XCTAssertTrue(app.staticTexts["第 2 项，共 2 项 · 剩余 0 项"].waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["更新原书目录"].waitForExistence(timeout:10))
        app.buttons["跳过"].tap()
        XCTAssertTrue(app.staticTexts["已导入 1 本"].waitForExistence(timeout:8))
        XCTAssertTrue(app.staticTexts["已跳过 1 项"].exists)
    }
}
