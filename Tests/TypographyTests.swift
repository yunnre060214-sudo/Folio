import XCTest
@testable import Folio

final class TypographyTests: XCTestCase {
    func testSizeButtonsShareSliderStepAndBounds() {
        var style = ReadingSettings()
        style.stepSize(1)
        XCTAssertEqual(style.size, 20.5)
        style.stepSize(-1)
        XCTAssertEqual(style.size, 20)
        for _ in 0..<100 { style.stepSize(-1) }
        XCTAssertEqual(style.size, ReadingSettings.sizeRange.lowerBound)
        for _ in 0..<100 { style.stepSize(1) }
        XCTAssertEqual(style.size, ReadingSettings.sizeRange.upperBound)
    }

    @MainActor
    func testIndependentBookCanFollowDefaultsAgainWithoutOverwritingDefaultsOrAnnotations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var first = Book(id: "one", title: "甲", author: "", format: .txt, length: 100)
        first.position = 36
        first.marks = [ReadingMark(kind: .bookmark, offset: 36, quote: "标记")]
        let second = Book(id: "two", title: "乙", author: "", format: .txt, length: 200)
        try JSONEncoder().encode([first, second]).write(to: root.appendingPathComponent("library.json"))

        let library = Library(root: root)
        var shared = ReadingSettings()
        shared.size = 21.5
        shared.indent = .one
        library.set(shared)
        library.setReadingAppearance(.night)
        var draft = shared
        draft.size = 26
        XCTAssertEqual(library.setBookTypographyScope(true, draft: draft, for: first.id), draft)
        draft.paragraphSpacing = 17
        library.setTypography(draft, for: first.id)
        XCTAssertEqual(library.readingSettings(for: second.id), shared)
        let reopened = Library(root: root)
        XCTAssertEqual(reopened.readingSettings(for: first.id), draft)
        var newDefault = shared
        newDefault.size = 30
        reopened.setTypography(newDefault, for: second.id)
        XCTAssertEqual(reopened.readingSettings(for: first.id), draft)
        XCTAssertEqual(reopened.setBookTypographyScope(false, draft: draft, for: first.id), newDefault)
        let restored = Library(root: root)
        XCTAssertNil(restored.book(first.id)?.typography)
        restored.setTypography(ReadingSettings(), for: "missing")
        XCTAssertEqual(restored.settings, newDefault)
        XCTAssertEqual(restored.book(first.id)?.position, first.position)
        XCTAssertEqual(restored.book(first.id)?.marks, first.marks)
        XCTAssertEqual(restored.appearance.reading, .night)
    }
}
