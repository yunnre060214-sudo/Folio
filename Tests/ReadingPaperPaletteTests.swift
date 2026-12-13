import SwiftUI
import UIKit
import XCTest
@testable import Folio

final class ReadingPaperPaletteTests: XCTestCase {
    func testExplicitPaperPresetsDoNotDependOnInterfaceScheme() {
        let presets: [(AppearanceSettings.Reading, ReadingSettings.Paper)] = [
            (.white, .white), (.cream, .cream), (.sage, .sage), (.mist, .mist), (.night, .dark)
        ]
        for (setting, paper) in presets {
            XCTAssertEqual(setting.paper(for: .light), paper)
            XCTAssertEqual(setting.paper(for: .dark), paper)
        }
        XCTAssertEqual(AppearanceSettings.Reading.appearance.paper(for: .light), .folioDay)
        XCTAssertEqual(AppearanceSettings.Reading.appearance.paper(for: .dark), .folioNight)
        XCTAssertEqual(ReadingSettings.Paper.dark.background, .black)
        XCTAssertEqual(Set(presets.map { $0.1.background }).count, presets.count)
    }

    func testPaperTextMaintainsContrastOnPageAnnotationsAndSearchResults() {
        for paper in ReadingSettings.Paper.allCases {
            for background in [paper.background, paper.selection, paper.searchHighlight] {
                let light = max(luminance(paper.ink), luminance(background))
                let dark = min(luminance(paper.ink), luminance(background))
                XCTAssertGreaterThanOrEqual((light + 0.05) / (dark + 0.05), 4.5, paper.rawValue)
            }
        }
    }

    func testRunningFurnitureHasIndependentAccessibleContrastOnEveryPaper() {
        for paper in ReadingSettings.Paper.allCases {
            let base = luminance(paper.background)
            for high in [false, true] {
                let ink = luminance(paper.secondaryInk(increasedContrast: high))
                XCTAssertGreaterThanOrEqual((max(base, ink) + 0.05) / (min(base, ink) + 0.05), 4.5, paper.rawValue)
            }
            XCTAssertEqual(paper.secondaryInk(increasedContrast: true), paper.ink)
        }
    }

    @MainActor
    func testTintedPaperRemainsIndependentAcrossLibraryRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let library = Library(root: root)
        library.setReadingAppearance(.sage)
        library.setInterfaceAppearance(.dark)
        XCTAssertEqual(library.appearance.reading, .sage)
        library.setInterfaceAppearance(.light)

        let restored = Library(root: root)
        XCTAssertEqual(restored.appearance, AppearanceSettings(interface: .light, reading: .sage))
        XCTAssertEqual(restored.appearance.reading.paper(for: .light), .sage)
    }

    private func luminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        if !color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            XCTAssertTrue(color.getWhite(&red, alpha: &alpha))
            green = red
            blue = red
        }
        XCTAssertEqual(alpha, 1)
        func linear(_ component: CGFloat) -> Double {
            let value = Double(component)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
