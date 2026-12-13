import SwiftUI
import XCTest
@testable import Folio

final class AppearanceTests: XCTestCase {
    func testReadingColorsResolveIndependentlyOfInterfaceAppearance() {
        XCTAssertEqual(AppearanceSettings.Interface.system.interfaceStyle, .unspecified)
        XCTAssertEqual(AppearanceSettings.Interface.light.interfaceStyle, .light)
        XCTAssertEqual(AppearanceSettings.Interface.dark.interfaceStyle, .dark)
        XCTAssertEqual(AppearanceSettings.Reading.appearance.paper(for: .light), .folioDay)
        XCTAssertEqual(AppearanceSettings.Reading.appearance.paper(for: .dark), .folioNight)
        XCTAssertEqual(AppearanceSettings.Reading.white.paper(for: .dark), .white)
        XCTAssertEqual(AppearanceSettings.Reading.night.paper(for: .light), .dark)
    }

    @MainActor
    func testLegacyAppearanceMigratesWithoutChangingTypographyAndStaysIndependentOnRestart() throws {
        for paper in [ReadingSettings.Paper.white, .dark] {
            let root = try makeRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            var old = ReadingSettings()
            old.paper = paper
            old.size = 23
            let metadata = root.appendingPathComponent("reading.json")
            try JSONEncoder().encode(old).write(to: metadata)
            var book = Book(id: "legacy", title: "旧书", author: "", format: .txt, length: 200)
            var typography = old
            typography.paper = paper == .dark ? .white : .dark
            typography.margin = 45
            book.typography = typography
            book.position = 42
            try JSONEncoder().encode([book]).write(to: root.appendingPathComponent("library.json"))

            let library = Library(root: root)
            XCTAssertEqual(library.appearance.interface, paper == .dark ? .dark : .light)
            XCTAssertEqual(library.appearance.reading, .appearance)
            XCTAssertEqual(library.settings.size, 23)
            XCTAssertNil(library.readingSettings(for: book.id).paper)
            XCTAssertEqual(library.readingSettings(for: book.id).margin, 45)
            XCTAssertEqual(library.book(book.id)?.position, 42)

            library.setReadingAppearance(.night)
            library.setInterfaceAppearance(.system)
            library.set(ReadingSettings())
            let restored = Library(root: root)
            XCTAssertEqual(restored.appearance, AppearanceSettings(interface: .system, reading: .night))
            XCTAssertEqual(restored.readingSettings(for: book.id).margin, 45)
            XCTAssertEqual(restored.book(book.id)?.position, 42)
        }
    }

    @MainActor
    func testNewInstallFollowsSystemEvenAfterSavingTypography() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        XCTAssertEqual(library.appearance, AppearanceSettings())
        var settings = library.settings
        settings.lineSpacing = 16
        library.set(settings)
        let restored = Library(root: root)
        XCTAssertEqual(restored.appearance.interface, .system)
        XCTAssertEqual(restored.appearance.reading, .appearance)
        XCTAssertEqual(restored.settings.lineSpacing, 16)
    }

    func testReadingColorsTintTheSamePageAndKeepAnnotations() throws {
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)
        let source: NSString = "风吹过书页。"
        let geometry = PageGeometry(width: 402, height: 778, topInset: 62, bottomInset: 34, settings: ReadingSettings())
        let layout = try Pagination(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length),
                                source: source, geometry: geometry)
        let marks = [ReadingMark(kind: .note, offset: 2, length: 2, quote: "过书", note: "读后感")]
        let light = layout.attributedPage(0, marks: marks, paper: .white)
        let dark = layout.attributedPage(0, marks: marks, paper: .dark)
        XCTAssertEqual(light.string, dark.string)
        XCTAssertEqual(light.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .black)
        XCTAssertEqual(dark.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor, .white)
        for (output, paper) in [(light, ReadingSettings.Paper.white), (dark, .dark)] {
            var range = NSRange()
            XCTAssertEqual(output.attribute(.backgroundColor, at: 2, effectiveRange: &range) as? UIColor, paper.selection)
            XCTAssertEqual(range, NSRange(location: 2, length: 2))
            XCTAssertNotNil(output.attribute(.underlineStyle, at: 2, effectiveRange: nil))
        }
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
