import XCTest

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
    }
    @MainActor func testTXTWithNotationUsesRichReadingAutomatically() {
        continueAfterFailure=false
        let app=importAndRead("-folio-test-rich-txt")
        XCTAssertTrue(app.webViews.firstMatch.exists)
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Folio-2.9.0-mixed-TXT";shot.lifetime = .keepAlways;add(shot)
    }
}
