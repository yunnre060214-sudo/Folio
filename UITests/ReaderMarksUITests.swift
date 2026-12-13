import XCTest

final class ReaderMarksUITests: XCTestCase {
    @MainActor
    func testSamePageBookmarksAndDirtyNoteCanBeManagedIndividually() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-marks", "-folio-test-session", UUID().uuidString,
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["排版测试用书"].tap()
        let marked = app.buttons["reader.pageBookmark"]
        XCTAssertTrue(marked.waitForExistence(timeout: 12)); marked.tap()
        XCTAssertTrue(app.staticTexts["本页书签"].waitForExistence(timeout: 5))
        let one = "00000000-0000-0000-0000-000000000001"
        let two = "00000000-0000-0000-0000-000000000002"
        let note = "00000000-0000-0000-0000-000000000003"
        XCTAssertTrue(app.buttons["marks.jump." + one].label.contains("书签 1"))
        XCTAssertTrue(app.buttons["marks.jump." + two].label.contains("书签 2"))
        app.buttons["marks.detail." + one].tap()
        let viewDetails = app.buttons["查看详情"]
        XCTAssertTrue(viewDetails.waitForExistence(timeout: 4)); viewDetails.tap()
        // The action tray dismisses before the detail sheet is in the
        // accessibility tree. Keep the exact content assertion, and wait
        // for the new sheet rather than checking the old frame.
        let emptyExcerpt = app.staticTexts["此记录没有摘录。"]
        XCTAssertTrue(emptyExcerpt.waitForExistence(timeout: 10), app.debugDescription)
        let remove = app.buttons["删除书签"]
        XCTAssertTrue(remove.waitForExistence(timeout: 6), app.debugDescription)
        remove.tap()
        let confirm = app.buttons["删除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 6), app.debugDescription)
        confirm.tap()
        let second = app.buttons["marks.jump." + two]
        XCTAssertTrue(second.waitForExistence(timeout: 5)); XCTAssertFalse(app.buttons["marks.jump." + one].exists)
        app.buttons["查看全部记录"].tap()
        let noteDetails = app.buttons["marks.detail." + note]
        XCTAssertTrue(noteDetails.waitForExistence(timeout: 8), app.debugDescription)
        noteDetails.tap()
        XCTAssertTrue(viewDetails.waitForExistence(timeout: 6)); viewDetails.tap()
        let edit = app.buttons["marks.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 10), app.debugDescription)
        edit.tap()
        let field = app.textViews["note.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 6)); field.tap(); field.typeText(" draft")
        app.buttons["note.cancel"].tap()
        XCTAssertTrue(app.buttons["继续编辑"].waitForExistence(timeout: 4))
        app.buttons["继续编辑"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 6), app.debugDescription)
        XCTAssertTrue((field.value as? String)?.contains("draft") == true)
        app.buttons["note.save"].tap()
        XCTAssertTrue(marked.waitForExistence(timeout: 6))
        app.terminate(); app.launch()
        XCTAssertTrue(marked.waitForExistence(timeout: 14))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44)).tap()
        app.buttons["书签、划线与笔记"].tap()
        XCTAssertTrue(app.buttons["marks.jump." + note].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["marks.jump." + note].label.contains("draft"))
        XCTAssertFalse(app.buttons["marks.jump." + one].exists)
        XCTAssertTrue(app.buttons["marks.jump." + two].exists)
        #else
        throw XCTSkip("Uses the simulator-only isolated library.")
        #endif
    }

    @MainActor
    func testNativeLongPressCrossPageHighlightIsSavedAndReachable() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch(); app.buttons["排版测试用书"].tap()
        let page = app.staticTexts["reader.chapterPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 12))
        let text = app.descendants(matching: .any).matching(identifier: "reading-text").firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        func holdText(_ dx: CGFloat = 86, _ dy: CGFloat = 12) {
            text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dx, dy: dy)).press(forDuration: 0.95)
        }
        holdText()
        let cross = app.buttons["cross.start.extend"]
        if !cross.waitForExistence(timeout: 2) { holdText(64, 19) }
        XCTAssertTrue(cross.waitForExistence(timeout: 4), app.debugDescription)
        // Which suggested actions iOS supplies depends on language and runtime.
        // Never invoke one during CI; exercise the secondary tray and dismissal
        // when UIKit actually offers it, then reuse the same live text selection.
        let system = app.buttons["reader.selection.system.open"]
        if system.waitForExistence(timeout: 2) {
            XCTAssertTrue(system.isHittable, app.debugDescription)
            system.tap()
            let back = app.buttons["reader.selection.system.back"]
            XCTAssertTrue(back.waitForExistence(timeout: 4))
            XCTAssertFalse(cross.exists)
            back.tap()
            XCTAssertTrue(cross.waitForExistence(timeout: 4))
            print("Verified native suggested-actions tray opens and closes on a live text selection.")
        } else {
            print("No concrete UIKit suggestion on this device for this selection.")
        }
        cross.tap()
        let next = app.buttons["选择下一页"]
        XCTAssertTrue(next.waitForExistence(timeout: 4)); next.tap()
        let selectionPage = app.staticTexts["cross.chapterPage"]
        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", "2 / "), object: selectionPage)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 8), .completed, app.debugDescription)
        holdText()
        let highlight = app.buttons["cross.highlight"]
        if !highlight.waitForExistence(timeout: 2) { holdText(64, 19) }
        XCTAssertTrue(highlight.waitForExistence(timeout: 5), app.debugDescription); highlight.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44)).tap()
        app.buttons["书签、划线与笔记"].tap()
        let found = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "marks.jump.", "划线")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 5)); XCTAssertTrue(found.label.contains("窗外"))
        found.tap()
        XCTAssertTrue(app.buttons["返回正在读"].waitForExistence(timeout: 5))
        #else
        throw XCTSkip("Uses the simulator-only isolated library.")
        #endif
    }
}
