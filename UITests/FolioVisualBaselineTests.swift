import UIKit
import XCTest

/// Real app captures from isolated, simulator-only fixtures. Skipped in ordinary test runs.
/// Attachment names are shared with Scripts/VisualQA/states.json, not with production code.
final class FolioVisualBaselineTests: XCTestCase {
    @MainActor
    func testShelfLayoutsAndSearch() throws {
        let app = try launch(["-folio-test-multi-shelf"])
        let first = app.buttons["shelf.book.fixture-0"]
        waitVisible(first)
        capture("shelf-list")

        tap(app.buttons["切换到封面模式"])
        waitVisible(app.buttons["切换到列表模式"])
        waitVisible(first)
        capture("shelf-covers")

        tap(app.buttons["搜索书架"])
        let field = app.textFields["shelf.search"]
        tap(field)
        field.typeText("zzqa\n")
        waitVisible(app.staticTexts["没有匹配的书籍"])
        waitFor(app.keyboards.firstMatch, matching: NSPredicate(format: "exists == false"))
        capture("shelf-search-empty")
    }

    @MainActor
    func testShelfActionsAndEmptyShelf() throws {
        let app = try launch()
        let book = app.buttons["排版测试用书"]
        waitVisible(book)
        book.press(forDuration: 0.65)
        let edit = app.buttons["编辑书籍"]
        waitVisible(edit)
        capture("shelf-book-actions")

        edit.tap()
        waitVisible(app.navigationBars["编辑书籍"], requireHittable: false)
        waitVisible(app.textFields.firstMatch)
        capture("shelf-edit-book")
        tap(app.buttons["取消"])

        waitVisible(book)
        book.press(forDuration: 0.65)
        tap(app.buttons["删除书籍"])
        waitVisible(app.staticTexts["删除书籍及其阅读记录？"])
        capture("shelf-delete-confirmation")
        // This deletes only the DEBUG fixture created for this test's UUID.
        tap(app.buttons["删除书籍"])
        waitVisible(app.staticTexts["书架为空"])
        capture("shelf-empty")
    }

    @MainActor
    func testShelfSettings() throws {
        let app = try launch()
        tap(app.buttons["阅读设置"])
        waitVisible(app.navigationBars["阅读设置"], requireHittable: false)
        waitVisible(app.buttons["reading-paper-appearance"])
        capture("shelf-settings")

        // The general typography row can start below the fold on compact devices.
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "通用排版")).firstMatch
        let optionText = app.staticTexts["通用排版"]
        let scroll = app.scrollViews.firstMatch
        waitVisible(scroll)
        for _ in 0..<4 where !option.isHittable && !optionText.isHittable { scroll.swipeUp() }
        tap(option.isHittable ? option : optionText)
        waitVisible(app.segmentedControls["typography.sections"])
        capture("shelf-default-typography")
    }

    @MainActor
    func testReaderToolsAndTypography() throws {
        let app = try launch(["-folio-test-page-totals"])
        openFixtureBook(app)
        waitVisible(app.staticTexts["reader.chapterPage"])
        capture("reader-page")

        showReaderTools(app)
        capture("reader-tools")
        tap(app.buttons["排版"])
        waitVisible(app.buttons["typography.size.plus"])
        capture("typography-text")

        let sections = app.segmentedControls["typography.sections"]
        tap(sections.buttons["段落"])
        waitVisible(app.sliders["行距"])
        capture("typography-paragraph")
        tap(sections.buttons["页边距"])
        waitVisible(app.sliders["左边距"])
        capture("typography-margins")

        tap(app.buttons["typography.scope"])
        waitVisible(app.buttons["仅为本书调整"])
        capture("typography-scope")
        tap(app.buttons["folio.options.cancel"])
        tap(app.buttons["typography.done"])
        tap(app.buttons["阅读偏好"])
        waitVisible(app.navigationBars["阅读偏好"], requireHittable: false)
        capture("reader-preferences")
    }

    @MainActor
    func testReaderDirectorySearchAndProgress() throws {
        let app = try launch(["-folio-test-long-directory"])
        openFixtureBook(app)
        showReaderTools(app)
        tap(app.buttons["目录"])
        let current = app.buttons["directory.chapter.45"]
        waitVisible(current)
        XCTAssertTrue(current.isSelected)
        capture("reader-directory")
        tap(app.buttons["关闭"])

        tap(app.buttons["搜索"])
        waitVisible(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "输入关键词")).firstMatch)
        capture("reader-search-initial")
        let query = app.searchFields.firstMatch
        tap(query)
        query.typeText("46\n")
        let result = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search.hit.")).firstMatch
        waitVisible(result)
        waitFor(app.keyboards.firstMatch, matching: NSPredicate(format: "exists == false"))
        capture("reader-search-results")
        tap(app.buttons["关闭"])

        tap(app.buttons["进度"])
        waitVisible(app.sliders["全书进度"])
        capture("reader-progress")
    }

    @MainActor
    func testMarksAndNote() throws {
        let app = try launch(["-folio-test-marks"])
        openFixtureBook(app)
        let bookmark = app.buttons["reader.pageBookmark"]
        tap(bookmark)
        waitVisible(app.staticTexts["本页书签"])
        capture("marks-current-page")
        tap(app.buttons["查看全部记录"])
        let note = app.buttons["marks.detail.00000000-0000-0000-0000-000000000003"]
        waitVisible(note)
        capture("marks-all")
        note.tap()
        let edit = app.buttons["marks.edit"]
        waitVisible(edit)
        capture("marks-note-detail")
        edit.tap()
        waitVisible(app.textViews["note.text"])
        waitVisible(app.buttons["收起键盘"])
        tap(app.buttons["收起键盘"])
        waitFor(app.keyboards.firstMatch, matching: NSPredicate(format: "exists == false"))
        capture("marks-note-edit")
    }

    @MainActor
    func testTXTImport() throws {
        let app = try launch(["-folio-test-import-review"])
        let sample = app.buttons["test.import"]
        tap(sample)
        let bulk = app.buttons["导入本书及其余书籍"]
        waitVisible(bulk)
        capture("import-txt-preview")
        bulk.tap()
        let commit = app.buttons["import.commit"]
        waitVisible(commit)
        XCTAssertEqual(commit.label, "作为另一本导入")
        capture("import-same-title")
        commit.tap()
        waitVisible(app.staticTexts["已导入 2 本"])
        capture("import-summary")
        tap(app.buttons["import.done"])
        tap(sample)
        waitVisible(app.buttons["更新原书目录"])
        capture("import-identical-file")
    }

    @MainActor
    func testMarkdownReading() throws {
        let app = try launch(["-folio-test-rich-import", "-folio-test-import-review"])
        tap(app.buttons["test.import"])
        let commit = app.buttons["import.commit"]
        waitVisible(commit)
        capture("import-markdown-preview")
        commit.tap()
        tap(app.buttons["import.read"])

        let pages = app.buttons["rich.pages"]
        waitVisible(pages, timeout: 20)
        waitFor(pages, matching: NSPredicate(format: "label BEGINSWITH %@", "本章第 1 页"), timeout: 20)
        waitVisible(app.webViews.firstMatch, requireHittable: false)
        capture("markdown-rendered")
        tap(app.buttons["rich.menu"])
        waitVisible(app.buttons["显示原文"])
        capture("markdown-menu")
        tap(app.buttons["显示原文"])
        waitVisible(app.staticTexts["reader.chapterPage"])
        capture("markdown-source")
    }

    @MainActor
    private func launch(_ flags: [String] = []) throws -> XCUIApplication {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["FOLIO_VISUAL_QA"] == "1" else {
            throw XCTSkip("Use Scripts/VisualQA/capture.py to opt in to real screenshots.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-session", UUID().uuidString,
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + flags
        app.launch()
        waitVisible(app.staticTexts["shelf.brand"])
        return app
        #else
        throw XCTSkip("Real visual fixtures are supported only on a simulator.")
        #endif
    }

    @MainActor
    private func openFixtureBook(_ app: XCUIApplication) {
        tap(app.buttons["排版测试用书"])
        waitVisible(app.staticTexts["reader.progress"], timeout: 18)
    }

    @MainActor
    private func showReaderTools(_ app: XCUIApplication) {
        if !app.buttons["排版"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        }
        waitVisible(app.buttons["排版"])
    }

    @MainActor
    private func capture(_ slug: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(data: screenshot.pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = "folio-vqa-" + slug
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        waitVisible(element, file: file, line: line)
        element.tap()
    }

    @MainActor
    private func waitVisible(_ element: XCUIElement, timeout: TimeInterval = 10, requireHittable: Bool = true,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Not found: \(element)", file: file, line: line)
        if requireHittable {
            waitFor(element, matching: NSPredicate(format: "hittable == true"), timeout: timeout, file: file, line: line)
        }
    }

    @MainActor
    private func waitFor(_ element: XCUIElement, matching predicate: NSPredicate, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "Did not meet \(predicate): \(element)", file: file, line: line)
    }
}
