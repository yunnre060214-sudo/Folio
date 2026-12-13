import XCTest

final class ReaderPatchUITests: XCTestCase {
    @MainActor
    func testExactTotalFromFirstSettledPageAfterReflowCrossChapterAndReopen() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-page-totals", "-folio-test-session", UUID().uuidString,
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["排版测试用书"].tap()
        let page = app.staticTexts["reader.chapterPage"]
        XCTAssertTrue(page.waitForExistence(timeout: 16))
        func count() throws -> [Int] {
            let value = try XCTUnwrap(page.value as? String)
            return value.components(separatedBy: " / ").compactMap(Int.init)
        }
        let original = try count()
        XCTAssertEqual(original.count, 2)
        XCTAssertEqual(original[0], 1)
        XCTAssertGreaterThan(original[1], 7, "Must exceed the old partial pagination prefix")
        let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.43))
        center.tap()
        let typography = app.buttons["排版"]
        waitForStableTypographyControl(typography, in: app)
        typography.tap()
        let plus = app.buttons["typography.size.plus"]
        let size = app.descendants(matching: .any)["typography.size.value"].firstMatch
        let done = app.buttons["typography.done"]
        func visibleSize() -> Double? {
            guard let value = size.value as? String,
                  let amount = value.split(whereSeparator: \.isWhitespace).first else { return nil }
            return Double(amount)
        }
        for _ in 0..<3 {
            waitForStableTypographyControl(plus, in: app)
            let before = try XCTUnwrap(visibleSize())
            plus.tap()
            let stepped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                visibleSize() == before + 0.5
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [stepped], timeout: 6), .completed,
                           "A tap on + did not increase the displayed font size by 0.5pt. AX hierarchy:\n\(app.debugDescription)")
        }
        waitForStableTypographyControl(done, in: app)
        done.tap()
        center.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 14))
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let c = try? count(), c.count == 2 else { return false }
            return c[0] == 1 && c[1] > original[1]
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 12), .completed)
        let newTotal = try count()[1]
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.43))
        right.tap()
        let second = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "2 / \(newTotal)"), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [second], timeout: 6), .completed)
        center.tap(); app.buttons["目录"].tap()
        let other = app.buttons["directory.chapter.1"]
        XCTAssertTrue(other.waitForExistence(timeout: 5)); other.tap()
        let single = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1 / 1"), object: page)
        XCTAssertEqual(XCTWaiter.wait(for: [single], timeout: 8), .completed)
        app.terminate(); app.launch()
        XCTAssertTrue(page.waitForExistence(timeout: 16))
        XCTAssertEqual(try count(), [1, 1])
        #else
        throw XCTSkip("Uses isolated simulator fixtures.")
        #endif
    }

    @MainActor
    func testSelectRenameAndRestoreImportedFaceThroughLiveTypography() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        let font = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FolioQATest", withExtension: "ttf"))
        app.launchEnvironment["FOLIO_QA_FACE"] = try Data(contentsOf: font).base64EncodedString()
        app.launchArguments = ["-folio-test-reader", "-folio-test-font-alias", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        app.buttons["排版测试用书"].tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.43)).tap()
        app.buttons["排版"].tap()
        let row = app.buttons["字体"]
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        let manage = app.buttons["管理已导入字体"]
        if !manage.isHittable { app.scrollViews.firstMatch.swipeUp() }
        manage.tap()
        let details = app.buttons["fonts.installed.FolioQATest-Regular"]
        XCTAssertTrue(details.waitForExistence(timeout: 5)); details.tap()
        let field = app.textFields["fonts.alias"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Night Serif")
        app.buttons["保存"].tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(details.label.contains("Night Serif"), "The managed face must show the saved alias.")
        app.buttons["fonts.manage.done"].tap()
        let choice = app.buttons["Night Serif"]
        XCTAssertTrue(choice.waitForExistence(timeout: 5)); choice.tap()
        XCTAssertEqual(row.value as? String, "Night Serif")
        row.tap(); manage.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        details.tap(); app.buttons["恢复原名"].tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertFalse(details.label.contains("Night Serif"))
        app.buttons["fonts.manage.done"].tap()
        app.buttons["返回排版"].tap()
        let display = try XCTUnwrap(row.value as? String)
        XCTAssertNotEqual(display, "Night Serif")
        XCTAssertTrue(display.replacingOccurrences(of: " ", with: "").contains("FolioQA"))
        #else
        throw XCTSkip("Uses isolated simulator fixtures.")
        #endif
    }
}
