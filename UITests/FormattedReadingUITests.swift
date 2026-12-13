import XCTest

/// Compare the full native TextKit viewport, not just the glyphs in our fixture,
/// with the actual tappable control. A shorter screen must repaginate rather
/// than letting even a single source row sit underneath this permanent action.
@MainActor
func requireUnobscuredNativePage(in app: XCUIApplication, buttonID: String) {
    let body = app.descendants(matching: .any).matching(identifier: "reading-text").firstMatch
    let enable = app.buttons[buttonID]
    let clear = NSPredicate { _, _ in
        guard body.exists, enable.exists, enable.isHittable else { return false }
        let text = body.frame, control = enable.frame
        return text.width > 0 && text.height > 0 && control.height >= 44 && text.maxY <= control.minY + 0.5
    }
    let ready = XCTNSPredicateExpectation(predicate: clear, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed,
                   "The source page is obscured by the action or its layout did not settle. \(app.debugDescription)")
}

final class FormattedReadingUITests: XCTestCase {
    @MainActor private func importAndRead(_ kind: String) -> XCUIApplication {
        let app=XCUIApplication()
        app.launchArguments=["-folio-test-reader","-folio-test-import-review",kind,"-folio-test-session",UUID().uuidString,
                             "-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launch()
        let start=app.buttons["test.import"]
        XCTAssertTrue(start.waitForExistence(timeout:12));start.tap()
        let commit=app.buttons["import.commit"];XCTAssertTrue(commit.waitForExistence(timeout:12));commit.tap()
        let read=app.buttons["import.read"];XCTAssertTrue(read.waitForExistence(timeout:12));read.tap()
        let pages=app.buttons["rich.pages"];XCTAssertTrue(pages.waitForExistence(timeout:12))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label BEGINSWITH %@", "本章第 1 页"),object:pages)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:15),.completed,app.debugDescription)
        return app
    }
    @MainActor func testImportedMarkdownRendersAndCanSwitchBackToNativeReader() {
        continueAfterFailure=false
        let app=importAndRead("-folio-test-rich-import"), pages=app.buttons["rich.pages"]
        let first=pages.label;app.buttons["下一页"].tap()
        let next=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label != %@",first),object:pages)
        XCTAssertEqual(XCTWaiter.wait(for:[next],timeout:7),.completed)
        app.buttons["rich.menu"].tap();app.buttons["显示原文"].tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout:12),app.debugDescription)
        requireUnobscuredNativePage(in: app, buttonID: "rich.enable")
        app.buttons["rich.enable"].tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20), app.debugDescription)
        let restored = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "本章第 "), object: pages
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 20), .completed, app.debugDescription)
        XCTAssertFalse(app.buttons["rich.enable"].exists)
    }

    @MainActor func testFormattedProgressJumpKeepsTheReturnControlOutsideWebKit() {
        continueAfterFailure = false
        let app = importAndRead("-folio-test-rich-import")
        let web = app.webViews.firstMatch
        let undo = app.buttons["返回正在读"]
        app.buttons["rich.menu"].tap()
        let progress = app.buttons["阅读进度"]
        XCTAssertTrue(progress.waitForExistence(timeout: 8), app.debugDescription)
        progress.tap()
        let slider = app.sliders["全书进度"]
        XCTAssertTrue(slider.waitForExistence(timeout: 8), app.debugDescription)
        slider.adjust(toNormalizedSliderPosition: 0.72)
        let jump = app.buttons["跳转到此处"]
        XCTAssertTrue(jump.isEnabled)
        jump.tap()
        let fits = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard web.exists, undo.exists, undo.isHittable else { return false }
            return web.frame.height > 0 && web.frame.maxY <= undo.frame.minY + 0.5
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [fits], timeout: 15), .completed, app.debugDescription)
        undo.tap()
        let returned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            !undo.exists && app.buttons["rich.pages"].label.hasPrefix("本章第 1 页")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [returned], timeout: 15), .completed, app.debugDescription)
    }

    @MainActor func testTXTWithNotationUsesRichReadingAutomatically() {
        continueAfterFailure=false
        let app=importAndRead("-folio-test-rich-txt")
        XCTAssertTrue(app.webViews.firstMatch.exists)
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Folio-2.9.0-mixed-TXT";shot.lifetime = .keepAlways;add(shot)
    }
}
