import UIKit
import XCTest

final class ReaderTypographyUITests: XCTestCase {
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
        for label in ["目录", "搜索", "书签与笔记", "进度"] { XCTAssertTrue(app.buttons[label].exists) }
        typography.tap()
        let plus = app.buttons["typography.size.plus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        let bold = app.switches["系统粗体"]
        XCTAssertTrue(bold.isHittable)
        let originalBold = try XCTUnwrap(bold.value as? String)
        bold.tap()
        XCTAssertNotEqual(bold.value as? String, originalBold)
        let switchImage = XCTAttachment(screenshot: app.screenshot())
        switchImage.name = "Typography switch with text controls"
        switchImage.lifetime = .keepAlways
        add(switchImage)
        bold.tap()
        XCTAssertEqual(bold.value as? String, originalBold)
        let slider = app.sliders["字号"]
        let original = try XCTUnwrap(slider.value as? String)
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
        XCTAssertNotEqual(slider.value as? String, original)
        var changed = false
        for _ in 0..<6 {
            if try visibleProse() != beforePreview { changed = true; break }
        }
        XCTAssertTrue(changed, "The visible book page must reflow before closing the typography panel")
        let scope = app.buttons["typography.scope"]
        scope.tap()
        app.buttons["仅为本书调整"].tap()
        XCTAssertEqual(scope.value as? String, "仅本书")

        let tabs = app.segmentedControls["typography.sections"]
        tabs.buttons["段落"].tap()
        XCTAssertTrue(app.sliders["行距"].exists)
        XCTAssertFalse(slider.exists)
        tabs.buttons["页边距"].tap()
        XCTAssertTrue(app.sliders["左边距"].exists)
        let done = app.buttons["typography.done"]
        done.tap()
        XCTAssertTrue(typography.waitForExistence(timeout: 5))
        typography.tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        XCTAssertEqual(scope.value as? String, "仅本书")
        XCTAssertNotEqual(slider.value as? String, original)
        done.tap()
        app.buttons["阅读偏好"].tap()
        XCTAssertTrue(app.buttons["reading-paper-appearance"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.sliders["字号"].exists)

        func verifyOptions(_ label: String, expected: [String]) throws {
            let row = app.buttons[label]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            let previousValue = try XCTUnwrap(row.value as? String)
            row.tap()
            let cancel = app.buttons["folio.options.cancel"]
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            for option in expected { XCTAssertTrue(app.buttons[option].exists) }
            cancel.tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertEqual(row.value as? String, previousValue)
        }
        try verifyOptions("翻页动画", expected: ["无动画", "水平滑动"])
        try verifyOptions("点按翻页", expected: ["两侧", "加宽两侧"])
        #else
        throw XCTSkip("The isolated fixture runs only in a simulator.")
        #endif
    }
}
