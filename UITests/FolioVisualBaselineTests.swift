import UIKit
import XCTest

/// Real app captures from isolated, simulator-only fixtures. Skipped in ordinary test runs.
/// Attachment names are shared with Scripts/VisualQA/states.json, not with production code.
final class FolioVisualBaselineTests: XCTestCase {
    @MainActor
    func testShelfLayoutsAndSearch() throws {
        let app = try launch(["-folio-test-multi-shelf", "-folio-test-shelf-list"])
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
        waitVisible(app.staticTexts["编辑书籍"], requireHittable: false)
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
        waitVisible(app.staticTexts["导入第一本书"])
        capture("shelf-empty")
    }

    @MainActor
    func testShelfSettings() throws {
        let app = try launch()
        tap(app.buttons["阅读设置"])
        waitVisible(app.staticTexts["阅读设置"], requireHittable: false)
        waitVisible(app.buttons["reading-paper-appearance"])
        capture("shelf-settings")

        // The general typography row can start below the fold on compact devices.
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "通用排版")).firstMatch
        let optionText = app.staticTexts["通用排版"]
        let scroll = app.scrollViews.firstMatch
        waitVisible(scroll)
        for _ in 0..<4 where !option.isHittable && !optionText.isHittable { scroll.swipeUp() }
        tap(option.isHittable ? option : optionText)
        waitVisible(app.buttons["typography.section.paragraph"])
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

        tap(app.buttons["typography.section.paragraph"])
        waitVisible(app.sliders["行距"])
        capture("typography-paragraph")
        tap(app.buttons["typography.section.page"])
        waitVisible(app.sliders["左边距"])
        capture("typography-margins")

        tap(app.buttons["typography.scope"])
        waitVisible(app.buttons["仅为本书调整"])
        capture("typography-scope")
        tap(app.buttons["完成"])
        tap(app.buttons["typography.done"])
        tap(app.buttons["阅读偏好"])
        waitVisible(app.staticTexts["阅读偏好"], requireHittable: false)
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
        tap(app.buttons["查看详情"])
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

/// One independent test case per design board. This app sampler is never run by default.
final class FolioVisualReviewTests: XCTestCase {
    @MainActor func testA1() throws { try captureBoard("A1") }
    @MainActor func testA2() throws { try captureBoard("A2") }
    @MainActor func testA3() throws { try captureBoard("A3") }
    @MainActor func testA4() throws { try captureBoard("A4") }
    @MainActor func testA5() throws { try captureBoard("A5") }
    @MainActor func testA6() throws { try captureBoard("A6") }
    @MainActor func testB1() throws { try captureBoard("B1") }
    @MainActor func testB2() throws { try captureBoard("B2") }
    @MainActor func testB3() throws { try captureBoard("B3") }
    @MainActor func testB4() throws { try captureBoard("B4") }
    @MainActor func testB5() throws { try captureBoard("B5") }
    @MainActor func testB6() throws { try captureBoard("B6") }
    @MainActor func testC1() throws { try captureBoard("C1") }
    @MainActor func testC2() throws { try captureBoard("C2") }
    @MainActor func testC3() throws { try captureBoard("C3") }
    @MainActor func testC4() throws { try captureBoard("C4") }
    @MainActor func testC5() throws { try captureBoard("C5") }
    @MainActor func testC6() throws { try captureBoard("C6") }
    @MainActor func testD1() throws { try captureBoard("D1") }
    @MainActor func testD2() throws { try captureBoard("D2") }
    @MainActor func testD3() throws { try captureBoard("D3") }
    @MainActor func testD4() throws { try captureBoard("D4") }
    @MainActor func testD5() throws { try captureBoard("D5") }
    @MainActor func testD6() throws { try captureBoard("D6") }
    @MainActor func testE1() throws { try captureBoard("E1") }
    @MainActor func testE2() throws { try captureBoard("E2") }
    @MainActor func testE3() throws { try captureBoard("E3") }
    @MainActor func testE4() throws { try captureBoard("E4") }
    @MainActor func testE5() throws { try captureBoard("E5") }
    @MainActor func testE6() throws { try captureBoard("E6") }
    @MainActor func testF1() throws { try captureBoard("F1") }
    @MainActor func testF2() throws { try captureBoard("F2") }
    @MainActor func testF3() throws { try captureBoard("F3") }
    @MainActor func testF4() throws { try captureBoard("F4") }
    @MainActor func testF5() throws { try captureBoard("F5") }
    @MainActor func testF6() throws { try captureBoard("F6") }
    @MainActor func testG1() throws { try captureBoard("G1") }
    @MainActor func testG2() throws { try captureBoard("G2") }
    @MainActor func testG3() throws { try captureBoard("G3") }
    @MainActor func testG4() throws { try captureBoard("G4") }
    @MainActor func testG5() throws { try captureBoard("G5") }
    @MainActor func testG6() throws { try captureBoard("G6") }
    @MainActor func testH1() throws { try captureBoard("H1") }
    @MainActor func testH2() throws { try captureBoard("H2") }
    @MainActor func testH3() throws { try captureBoard("H3") }
    @MainActor func testH4() throws { try captureBoard("H4") }
    @MainActor func testH5() throws { try captureBoard("H5") }
    @MainActor func testH6() throws { try captureBoard("H6") }
    @MainActor func testI1() throws { try captureBoard("I1") }
    @MainActor func testI2() throws { try captureBoard("I2") }
    @MainActor func testI3() throws { try captureBoard("I3") }
    @MainActor func testI4() throws { try captureBoard("I4") }
    @MainActor func testI5() throws { try captureBoard("I5") }
    @MainActor func testI6() throws { try captureBoard("I6") }
    @MainActor func testJ1() throws { try captureBoard("J1") }
    @MainActor func testJ2() throws { try captureBoard("J2") }
    @MainActor func testJ3() throws { try captureBoard("J3") }
    @MainActor func testJ4() throws { try captureBoard("J4") }
    @MainActor func testJ5() throws { try captureBoard("J5") }
    @MainActor func testJ6() throws { try captureBoard("J6") }
    @MainActor func testK1() throws { try captureBoard("K1") }
    @MainActor func testK2() throws { try captureBoard("K2") }
    @MainActor func testK3() throws { try captureBoard("K3") }
    @MainActor func testK4() throws { try captureBoard("K4") }
    @MainActor func testK5() throws { try captureBoard("K5") }
    @MainActor func testK6() throws { try captureBoard("K6") }
    @MainActor func testL1() throws { try captureBoard("L1") }
    @MainActor func testL2() throws { try captureBoard("L2") }
    @MainActor func testL3() throws { try captureBoard("L3") }
    @MainActor func testL4() throws { try captureBoard("L4") }
    @MainActor func testL5() throws { try captureBoard("L5") }
    @MainActor func testL6() throws { try captureBoard("L6") }
    @MainActor func testM1() throws { try captureBoard("M1") }
    @MainActor func testM2() throws { try captureBoard("M2") }
    @MainActor func testM3() throws { try captureBoard("M3") }
    @MainActor func testM4() throws { try captureBoard("M4") }
    @MainActor func testM5() throws { try captureBoard("M5") }
    @MainActor func testM6() throws { try captureBoard("M6") }

    @MainActor
    private func captureBoard(_ board: String) throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["FOLIO_VISUAL_REVIEW"] == "1" else {
            throw XCTSkip("Run capture.py --suite figma to collect 3.0 design-review evidence.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-folio-test-session", UUID().uuidString,
                               "-folio-review-board", board, "-AppleLanguages", "(zh-Hans)",
                               "-AppleLocale", "zh_CN"]
        if ["G4", "G5", "G6", "J5", "L2"].contains(board) {
            let font = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "FolioQATest", withExtension: "ttf"))
            app.launchEnvironment["FOLIO_QA_FACE"] = try Data(contentsOf: font).base64EncodedString()
        }
        app.launch()
        if board == "C5" { driveBatchImport(app) }
        if board == "L5" { driveCrossExcerpt(app) }
        if board == "J4" {
            // Enter the real global typography screen and test its reset action.
            // Do not present a confirmation from a background with no such control.
            let reset = app.buttons["typography.reset.defaults"]
            XCTAssertTrue(reset.waitForExistence(timeout: 15))
            for _ in 0..<4 where !reset.isHittable { app.swipeUp() }
            XCTAssertTrue(reset.isHittable)
            reset.tap()
        }

        if let confirmation = ["J3": "舍弃本书排版", "J4": "恢复出厂排版", "J5": "删除字体"][board] {
            // Overlay AX intentionally hides the underlying view and its board marker.
            requireLabel(confirmation, in: app)
            requireID("folio.options.cancel", in: app)
        } else if !["A2", "A6", "B3", "B5", "C2", "C3", "E1", "E6",
                         "I4", "J1", "J6", "L3", "L4", "M5"].contains(board) {
            requireID("review." + board, in: app, timeout: 30)
        }
        checkMeaningfulState(board, app)

        var screenshot = XCUIScreen.main.screenshot()
        if ["I1", "I2", "I4", "M1"].contains(board) {
            // A WebKit page-count message and an accessibility tree can both
            // precede the first composited frame. Never export a blank web view
            // with just the native header/footer or a menu on top.
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            while !hasVisibleArticle(screenshot), ProcessInfo.processInfo.systemUptime < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.20))
                screenshot = XCUIScreen.main.screenshot()
            }
            XCTAssertTrue(hasVisibleArticle(screenshot), "No rendered article below the title bar for \(board).")
        }
        let capture = XCTAttachment(data: screenshot.pngRepresentation, uniformTypeIdentifier: "public.png")
        capture.name = "folio-vqa-" + board
        capture.lifetime = .keepAlways
        add(capture)
        app.terminate()
        #else
        throw XCTSkip("Design-review captures use simulator-only data and UI routing.")
        #endif
    }

    @MainActor
    private func hasVisibleArticle(_ screenshot: XCUIScreenshot) -> Bool {
        guard let image = screenshot.image.cgImage else { return false }
        // The upper chapter heading is unobscured in all four states on compact
        // and full-height phones. Analyze this region only; the attachment is the
        // full unmodified XCUIScreen screenshot above.
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let region = CGRect(x: w * 0.05, y: h * 0.15, width: w * 0.7, height: h * 0.15)
        guard let sample = image.cropping(to: region.integral) else { return false }
        let width = 112, height = 52
        var values = [UInt8](repeating: 0, count: width * height)
        let read = values.withUnsafeMutableBytes { buffer -> Bool in
            guard let target = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                         bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            target.interpolationQuality = .high
            target.draw(sample, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard read, let low = values.min(), let high = values.max(), Int(high) - Int(low) >= 50 else { return false }
        let mean = values.reduce(0) { $0 + Int($1) } / values.count
        return values.lazy.filter { abs(Int($0) - mean) > 24 }.prefix(55).count == 55
    }

    @MainActor
    private func driveCrossExcerpt(_ app: XCUIApplication) {
        let page = app.staticTexts["cross.chapterPage"]
        func requirePage(_ number: Int) {
            let expected = NSPredicate(format: "value BEGINSWITH %@", "\(number) / ")
            let arrived = XCTNSPredicateExpectation(predicate: expected, object: page)
            XCTAssertEqual(XCTWaiter.wait(for: [arrived], timeout: 16), .completed, app.debugDescription)
        }
        let next = app.buttons["选择下一页"]
        XCTAssertTrue(next.waitForExistence(timeout: 25), app.debugDescription)
        requirePage(1)
        XCTAssertTrue(next.isHittable)
        next.tap()
        requirePage(2)
        let text = app.descendants(matching: .any).matching(identifier: "reading-text").firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        let copy = app.buttons["cross.copy"]
        // Line wraps and indents vary across phones. Only a real glyph hit in
        // the displayed native text view can produce the regular excerpt tray.
        let points: [CGVector] = [.init(dx: 86, dy: 15), .init(dx: 75, dy: 47),
                                  .init(dx: 120, dy: 81), .init(dx: 60, dy: 100)]
        for offset in points {
            text.coordinate(withNormalizedOffset: .zero).withOffset(offset).press(forDuration: 0.95)
            if copy.waitForExistence(timeout: 3) { break }
        }
        XCTAssertTrue(copy.exists, app.debugDescription)
        requirePage(2)
        XCTAssertTrue(app.staticTexts["cross.status"].label.contains("第 1 页至第 2 页"))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.27)).tap()
        requirePage(1)
        XCTAssertTrue(copy.exists, "Returning to the anchor must not discard the selected endpoint.")
    }

    @MainActor
    private func driveBatchImport(_ app: XCUIApplication) {
        func waitForFile(_ name: String) {
            let file = NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "import.filename", name)
            XCTAssertTrue(app.descendants(matching: .any).matching(file).firstMatch.waitForExistence(timeout: 12),
                          "Did not reach import item \(name)")
        }
        let commit = app.buttons["import.commit"]
        for filename in ["海风来信.txt", "数学札记.md"] {
            waitForFile(filename)
            XCTAssertTrue(commit.waitForExistence(timeout: 12))
            commit.tap()
        }
        waitForFile("飞鸟归城.epub")
        let skip = app.buttons["跳过"]
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        skip.tap()
    }

    @MainActor
    private func checkMeaningfulState(_ board: String, _ app: XCUIApplication) {
        switch board {
        case "A1", "B1", "H6": requireID("shelf.brand", in: app); requireID("shelf.continue", in: app)
                                requireLabel(board == "B1" ? "切换到封面模式" : "切换到列表模式", in: app)
        case "A2", "A6": requireID("reader.chapterPage", in: app); XCTAssertFalse(app.buttons["排版"].exists)
        case "A3": for name in ["目录", "搜索", "排版", "进度"] { requireLabel(name, in: app) }
        case "A4": requireID("directory.chapter.11", in: app)
        case "A5": requireID("typography.size.plus", in: app)
        case "B2": requireID("shelf.search", in: app); requireLabel("海风来信", in: app)
        case "B3": requireLabel("书架排序", in: app); requireLabel("书名", in: app)
        case "B4": requireLabel("编辑书籍", in: app); requireLabel("删除书籍", in: app)
        case "B5": XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5)); requireLabel("保存", in: app)
        case "B6": requireLabel("导入第一本书", in: app)
        case "C1": requireID("import.commit", in: app)
        case "C2": requireLabel("UTF-8", in: app); requireLabel("UTF-16", in: app)
        case "C3": requireLabel("标准编号", in: app); requireLabel("自定义正则", in: app)
        case "C4": requireLabel("同名书籍", in: app); requireID("import.commit", in: app)
        case "C5": requireLabel("已导入 2 本", in: app); requireLabel("已跳过 1 项", in: app); requireLabel("旧码头.zip", in: app)
        case "C6": requireLabel("重试", in: app); requireLabel("无法打开压缩包", in: app)
        case "D1": requireLabel("找到 3 章", in: app); requireID("directory.chapter.11", in: app)
        case "D2": requireLabel("3 章中有", in: app)
        case "D3":
            requireLabel("返回正在读", in: app)
            requireUnobscuredNativePage(in: app, buttonID: "返回正在读")
            XCTAssertTrue(app.buttons["关闭返回按钮"].isHittable)
        case "D4": XCTAssertTrue(app.sliders["全书进度"].waitForExistence(timeout: 6))
        case "D5": requireLabel("本页书签", in: app)
        case "D6":
            requireID("reader.chapterPage", in: app)
            requireLabel("松手添加书签", in: app)
            XCTAssertFalse(app.buttons["reader.pageBookmark"].exists, "A held pull has not committed a bookmark.")
        case "E1": requireLabel("重新识别目录", in: app); requireLabel("批量改名", in: app)
        case "E2": requireLabel("重新识别目录", in: app); requireLabel("应用新目录", in: app)
        case "E3": requireLabel("待核对", in: app)
        case "E4": XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        case "E5": requireLabel("修改章节标题", in: app)
        case "E6": requireLabel("并入上一章", in: app); requireLabel("合并章节", in: app)
        case "F1": requireLabel("复制", in: app); requireLabel("跨页选择", in: app)
        case "F2": requireLabel("选择终点", in: app)
        case "F3": requireLabel("在此分章", in: app)
        case "F4": requireLabel("书签、划线与笔记", in: app); requireID("marks.jump.00000000-0000-0000-0003-000000000003", in: app)
        case "F5": requireLabel("回到原文", in: app)
        case "F6": XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 6)); requireLabel("有未保存的修改", in: app)
        case "G1": requireLabel("段距", in: app)
        case "G2": requireLabel("左边距", in: app)
        case "G3": requireLabel("仅为本书调整", in: app)
        case "G4": requireLabel("管理已导入字体", in: app)
        case "G5": requireLabel("玄三粗体", in: app)
        case "G6": requireID("fonts.alias", in: app)
        case "H1", "H2": requireLabel("翻页动画", in: app); requireID("reading-paper-appearance", in: app)
        case "H3": requireLabel("加宽两侧", in: app); requireLabel("左手", in: app)
        case "H4": requireID("typography.section.paragraph", in: app)
        case "H5": requireLabel("版本与更新", in: app)
        case "I1":
            XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 8))
            // With the isolated default-size article, even the SE keeps the
            // complete original and its trailing link on one measured page.
            if app.frame.width >= 375 && app.frame.height >= 667 {
                let page = app.buttons["rich.pages"]
                let single = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "label == %@", "本章第 1 页，共 1 页，显示工具栏"),
                    object: page
                )
                XCTAssertEqual(XCTWaiter.wait(for: [single], timeout: 12), .completed, app.debugDescription)
                XCTAssertTrue(app.links["更多例题"].firstMatch.waitForExistence(timeout: 8),
                              "The complete Markdown article must include its last link.")
            }
        case "I2": requireLabel("显示原文", in: app); requireLabel("阅读进度", in: app)
        case "I3":
            requireID("reader.chapterPage", in: app)
            XCTAssertFalse(app.webViews.firstMatch.exists)
            requireUnobscuredNativePage(in: app, buttonID: "review.I3")
        case "I4": requireLabel("在浏览器中打开", in: app)
        case "I5": requireLabel("排版视图未能打开", in: app); requireLabel("重试排版", in: app)
        case "I6": requireLabel("雾中的渡口", in: app); requireID("reader.chapterPage", in: app)
        case "J1": requireID("删除书籍及其阅读记录？", in: app); requireLabel("删除书籍", in: app)
        case "J2": requireLabel("更新原书目录", in: app); requireLabel("保留两本", in: app)
        case "J3", "J4", "J5": break // Assertions are on the foreground overlay above.
        case "J6": requireLabel("放弃未保存的修改", in: app); requireLabel("继续编辑", in: app)
        case "K1": requireLabel("没有匹配的书籍", in: app)
        case "K2": requireLabel("没有匹配的内容", in: app)
        case "K3": requireLabel("暂无记录", in: app)
        case "K4": requireLabel("未保存，草稿仍在", in: app); requireLabel("复制草稿", in: app)
        case "K5": requireLabel("字体导入失败", in: app)
        case "K6": requireID("marks.jump.00000000-0000-0000-0003-000000000003", in: app)
                   XCTAssertFalse(app.buttons["marks.jump.00000000-0000-0000-0003-000000000004"].exists)
        case "L1": requireLabel("文字细节", in: app)
        case "L2": requireLabel("字体分工与替代", in: app)
        case "L3": requireLabel("修改标题", in: app); requireLabel("并入上一章", in: app)
        case "L4": requireLabel("删除这条笔记", in: app)
        case "L5": requireLabel("跨页摘录", in: app); requireLabel("写笔记", in: app)
        case "L6": requireID("chapter.pattern", in: app)
        case "M1":
            requireLabel("段落间距", in: app)
            let help = app.staticTexts["rich.gestures"]
            let source = app.buttons["显示原文"]
            XCTAssertTrue(help.waitForExistence(timeout: 6), app.debugDescription)
            XCTAssertTrue(help.label.contains("公式可单独横向滑动"))
            XCTAssertGreaterThan(help.frame.height, 26, "Do not truncate the two-line reading instructions.")
            XCTAssertTrue(source.isHittable, app.debugDescription)
            XCTAssertLessThanOrEqual(help.frame.maxY, source.frame.minY + 0.5)
            XCTAssertLessThanOrEqual(source.frame.maxY, app.frame.maxY + 0.5)
        case "M2": requireLabel("收起段间单空行", in: app)
        case "M3": requireLabel("已添加本页书签", in: app)
        case "M4": requireLabel("没有匹配的章节", in: app)
        case "M5": requireLabel("记录操作", in: app); requireLabel("跳转到原文", in: app)
        case "M6": requireLabel("正在排版", in: app)
        default: XCTFail("Missing design-state assertion: \(board)")
        }
    }

    @MainActor
    private func requireID(_ id: String, in app: XCUIApplication, timeout: TimeInterval = 8,
                           file: StaticString = #filePath, line: UInt = #line) {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "Missing active state or control \(id)",
                      file: file, line: line)
    }

    @MainActor
    private func requireLabel(_ expected: String, in app: XCUIApplication,
                              file: StaticString = #filePath, line: UInt = #line) {
        let label = NSPredicate(format: "label CONTAINS %@", expected)
        let element = app.descendants(matching: .any).matching(label).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 8), "Missing visible state text \(expected)",
                      file: file, line: line)
    }
}
