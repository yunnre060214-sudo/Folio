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

    @MainActor
    func testImportReviewShowsTheLaterOccurrenceOfARepeatedChapterBeforeSaving() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-session", UUID().uuidString,
                               "-folio-review-board", "C1", "-AppleLanguages", "(zh-Hans)",
                               "-AppleLocale", "zh_CN"]
        app.launch()
        let preview = app.buttons["review.C1"]
        XCTAssertTrue(preview.waitForExistence(timeout: 25))
        XCTAssertTrue(preview.label.contains("2 处待核对"))
        preview.tap()
        XCTAssertTrue(app.staticTexts["识别问题"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["2 处待核对"].exists)
        let duplicate = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "chapter.issue.duplicate.")).firstMatch
        XCTAssertTrue(duplicate.waitForExistence(timeout: 8))
        XCTAssertTrue(duplicate.label.contains("渡口旧事"))
        duplicate.tap()
        let excerpt = app.descendants(matching: .any).matching(identifier: "chapter.issue.excerpt").firstMatch
        XCTAssertTrue(excerpt.waitForExistence(timeout: 8))
        let content = excerpt.label + (excerpt.value as? String ?? "")
        XCTAssertTrue(content.contains("他把旧信和刚写完的便笺"))
        XCTAssertFalse(content.contains("我们沿江走了很久"))
        XCTAssertFalse(app.buttons["暂存修改"].exists, "An import preview is read-only.")
        app.buttons["chapter.issue.excerpt.close"].tap()
        let back = app.buttons["返回目录预览"]
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        back.tap()
        XCTAssertTrue(app.staticTexts["import.directory.summary"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["import.directory.manuscript"].exists)
        let reopen = app.buttons["import.directory.issues"]
        XCTAssertTrue(reopen.exists)
        reopen.tap()
        let done = app.buttons["chapter.issue.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        done.tap()
        XCTAssertTrue(app.staticTexts["import.directory.summary"].waitForExistence(timeout: 8))
        #else
        throw XCTSkip("This test uses an isolated, synthetic local book on an iOS simulator.")
        #endif
    }

    @MainActor
    func testRescanRetainsStagedChapterCorrectionWhileReviewingPreview() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-session", UUID().uuidString,
                               "-folio-review-board", "E2", "-AppleLanguages", "(zh-Hans)",
                               "-AppleLocale", "zh_CN"]
        app.launch()
        let issues = app.buttons["查看编号与重复项"]
        XCTAssertTrue(issues.waitForExistence(timeout: 25))
        issues.tap()
        let repeated = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "chapter.issue.duplicate.")).firstMatch
        XCTAssertTrue(repeated.waitForExistence(timeout: 8))
        let originalID = repeated.identifier
        repeated.tap()
        let title = app.textFields["chapter.review.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        if !title.isHittable { app.swipeUp() }
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        title.typeText(" QA7\n")
        let staged = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label CONTAINS %@", originalID, "QA7")).firstMatch
        XCTAssertTrue(staged.waitForExistence(timeout: 10))
        app.buttons["返回目录预览"].tap()
        XCTAssertTrue(issues.waitForExistence(timeout: 8))
        issues.tap()
        XCTAssertTrue(staged.waitForExistence(timeout: 8), "Moving between preview and issues must not rescan the file.")
        app.buttons["chapter.issue.done"].tap()
        XCTAssertTrue(app.buttons["应用"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["应用"].isEnabled)
        // No write: the final confirmation remains a separate explicit action.
        #else
        throw XCTSkip("This test uses an isolated, synthetic local book on an iOS simulator.")
        #endif
    }
}
