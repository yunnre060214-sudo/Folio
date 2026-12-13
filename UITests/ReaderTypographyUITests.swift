import UIKit
import XCTest

/// Wait for the control users can actually touch, not just for an element whose
/// accessibility identity exists during the reader's animated layout change.
@MainActor
func waitForStableTypographyControl(_ element: XCUIElement, in app: XCUIApplication,
                                    timeout: TimeInterval = 8, file: StaticString = #filePath,
                                    line: UInt = #line) {
    var stableFrame: CGRect?
    var stableSince: TimeInterval = 0
    let predicate = NSPredicate { _, _ in
        guard element.exists, element.isHittable else {
            stableFrame = nil
            return false
        }
        let frame = element.frame
        guard !frame.isEmpty, !frame.isInfinite, !frame.isNull else {
            stableFrame = nil
            return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        if frame != stableFrame {
            stableFrame = frame
            stableSince = now
            return false
        }
        return now - stableSince >= 0.26
    }
    let ready = XCTNSPredicateExpectation(predicate: predicate, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed,
                   "Control \(element) never reached a stable hittable frame. AX hierarchy:\n\(app.debugDescription)",
                   file: file, line: line)
}

final class ReaderTypographyUITests: XCTestCase {
    @MainActor
    func testChangingPaperInLiveTypographyIsReflectedInPreferences() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        app.buttons["排版"].tap()
        let row = app.buttons["阅读纸色"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        if !row.isHittable { app.scrollViews.firstMatch.swipeUp() }
        row.tap()
        let greenPicker = app.buttons["reading-paper-sage"]
        XCTAssertTrue(greenPicker.waitForExistence(timeout: 5))
        greenPicker.tap()
        XCTAssertTrue(greenPicker.isSelected)
        app.buttons["返回排版"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let applied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "雾绿"), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [applied], timeout: 5), .completed)
        app.buttons["typography.done"].tap()
        app.buttons["阅读偏好"].tap()
        let green = app.buttons["reading-paper-sage"]
        XCTAssertTrue(green.waitForExistence(timeout: 5))
        XCTAssertTrue(green.isSelected)
        #else
        throw XCTSkip("Requires the isolated simulator library.")
        #endif
    }

    @MainActor
    func testShelfToReaderTypographyAndPreferences() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()

        let typography = app.buttons["排版"]
        XCTAssertTrue(typography.waitForExistence(timeout: 5))
        for label in ["目录", "搜索", "书签、划线与笔记", "进度"] { XCTAssertTrue(app.buttons[label].exists) }
        typography.tap()
        let plus = app.buttons["typography.size.plus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        let size = app.descendants(matching: .any)["typography.size.value"].firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        let original = try XCTUnwrap(size.value as? String)
        // Compare only visible prose, excluding the status bar and all editing controls.
        func visibleProse() throws -> Data {
            let screen = try XCTUnwrap(app.screenshot().image.cgImage)
            let width = CGFloat(screen.width), height = CGFloat(screen.height)
            let crop = try XCTUnwrap(screen.cropping(to: CGRect(x: width * 0.1, y: height * 0.17,
                                                                 width: width * 0.8, height: height * 0.20).integral))
            return try XCTUnwrap(UIImage(cgImage: crop).pngData())
        }
        let beforePreview = try visibleProse()
        plus.tap()
        plus.tap()
        XCTAssertNotEqual(size.value as? String, original)
        var changed = false
        for _ in 0..<6 {
            if try visibleProse() != beforePreview { changed = true; break }
        }
        XCTAssertTrue(changed, "The visible book page must reflow before closing the typography panel")
        app.buttons["typography.textDetails"].tap()
        let bold = app.switches["typography.systemBold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        let screenBounds = app.windows.firstMatch.frame
        XCTAssertGreaterThan(bold.frame.minX, screenBounds.minX)
        XCTAssertLessThanOrEqual(bold.frame.maxX, screenBounds.maxX - 8)
        XCTAssertTrue(bold.isHittable)
        let weight = try XCTUnwrap(bold.value as? String)
        bold.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertNotEqual(bold.value as? String, weight, "The trailing switch must respond to a direct tap")
        app.buttons["返回排版"].tap()
        let scope = app.buttons["typography.scope"]
        scope.tap()
        app.buttons["仅为本书调整"].tap()
        XCTAssertEqual(scope.value as? String, "仅本书")

        app.buttons["typography.section.paragraph"].tap()
        XCTAssertTrue(app.sliders["行距"].exists)
        XCTAssertFalse(size.exists)
        app.buttons["typography.section.page"].tap()
        XCTAssertTrue(app.sliders["左边距"].exists)
        let done = app.buttons["typography.done"]
        done.tap()
        XCTAssertTrue(typography.waitForExistence(timeout: 5))
        typography.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        XCTAssertEqual(scope.value as? String, "仅本书")
        XCTAssertNotEqual(size.value as? String, original)
        done.tap()
        app.buttons["阅读偏好"].tap()
        XCTAssertTrue(app.buttons["reading-paper-appearance"].waitForExistence(timeout: 5))
        XCTAssertFalse(size.exists)
        XCTAssertFalse(app.sliders["字号"].exists)

        func verifyOptions(_ label: String, expected: [String]) throws {
            let row = app.buttons[label]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            let previousValue = try XCTUnwrap(row.value as? String)
            row.tap()
            XCTAssertTrue(app.buttons["settings.turnStyle.slide"].waitForExistence(timeout: 5))
            let done = app.buttons["完成"]
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            for option in expected { XCTAssertTrue(app.buttons[option].exists) }
            done.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertEqual(row.value as? String, previousValue)
        }
        try verifyOptions("翻页动画", expected: ["settings.turnStyle.instant", "settings.turnStyle.slide"])
        try verifyOptions("点按翻页", expected: ["两侧", "加宽两侧"])
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }

    @MainActor
    func testOnlyThisBookCanDiscardItsOwnTypographyAfterConfirmation() throws {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-folio-test-reader", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let book = app.buttons["排版测试用书"]
        XCTAssertTrue(book.waitForExistence(timeout: 12))
        book.tap()
        XCTAssertTrue(app.staticTexts["reader.progress"].waitForExistence(timeout: 12))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        let typography = app.buttons["排版"]
        waitForStableTypographyControl(typography, in: app)
        typography.tap()
        let scope = app.buttons["typography.scope"]
        waitForStableTypographyControl(scope, in: app)
        XCTAssertEqual(scope.value as? String, "通用排版")
        scope.tap()
        app.buttons["仅为本书调整"].tap()
        XCTAssertEqual(scope.value as? String, "仅本书")
        let size = app.descendants(matching: .any)["typography.size.value"].firstMatch
        let defaultSize = try XCTUnwrap(size.value as? String)
        app.buttons["typography.size.plus"].tap()
        let bookSize = try XCTUnwrap(size.value as? String)
        XCTAssertNotEqual(bookSize, defaultSize)
        scope.tap()
        app.buttons["通用排版"].tap()
        let discard = app.buttons["舍弃本书排版"]
        let cancel = app.buttons["folio.options.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        XCTAssertTrue(discard.exists)
        cancel.tap()
        XCTAssertTrue(app.buttons["仅为本书调整"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertEqual(scope.value as? String, "仅本书")
        XCTAssertEqual(size.value as? String, bookSize)
        scope.tap()
        app.buttons["通用排版"].tap()
        XCTAssertTrue(discard.waitForExistence(timeout: 5))
        discard.tap()
        XCTAssertTrue(scope.waitForExistence(timeout: 5))
        XCTAssertEqual(scope.value as? String, "通用排版")
        XCTAssertEqual(size.value as? String, defaultSize)
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }

}
