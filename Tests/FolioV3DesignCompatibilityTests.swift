import CoreText
import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import Folio

final class FolioV3DesignCompatibilityTests: XCTestCase {
    @MainActor
    func testAllDesignGlyphsResolveFromTheCompiledIOSAssetCatalog() throws {
        var variants = Set<String>()
        for (name, optical) in FolioSymbol.opticalSizes {
            for (weight, sizes) in optical {
                for size in sizes {
                    let symbol = FolioSymbol(name, size: CGFloat(size), weight: weight == "light" ? .light : .regular)
                    let asset = try XCTUnwrap(symbol.assetName(designation: weight))
                    XCTAssertTrue(variants.insert(asset).inserted)
                    let image = try XCTUnwrap(UIImage(named: asset), "Missing vector: \(asset)")
                    XCTAssertEqual(image.size.width, CGFloat(size), accuracy: 0.25, asset)
                    XCTAssertEqual(image.size.height, CGFloat(size), accuracy: 0.25, asset)
                }
            }
        }
        // The other two Figma names, signal and wifi, belong to the iOS status bar.
        let inAppSymbols: Set<String> = [
            "addmark", "arrow", "book", "check", "checkcircle", "clock", "close", "edit", "file",
            "font", "grid", "info", "left", "link", "list", "mark", "marked", "minus", "more",
            "notes", "pen", "pin", "plus", "progress", "refresh", "right", "search", "settings",
            "share", "shelf", "sort", "toc", "trash", "undo", "warning"
        ]
        XCTAssertEqual(Set(FolioSymbol.opticalSizes.keys), inAppSymbols)
        XCTAssertEqual(variants.count, 61)
        XCTAssertEqual(FolioSymbol("checkCircle", size: 49).assetName(designation: "light"),
                       "FolioSymbol-checkcircle-light-49")
        XCTAssertNil(FolioSymbol("square.and.arrow.down").assetName(designation: "light"))
    }

    @MainActor
    func testFreshLibraryPersistsSerifPresetAndExplicitSystemSansStillRoundTrips() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = Library(root: root)
        XCTAssertNil(first.error)
        XCTAssertEqual(first.settings, .factory)
        XCTAssertEqual(first.settings.fontName, ".system.serif")
        XCTAssertEqual(first.settings.size, 19)
        XCTAssertEqual(first.settings.font(size: 19).lineHeight + first.settings.lineSpacing, 34, accuracy: 0.001)
        XCTAssertEqual(first.settings.paragraphSpacing, 15)
        XCTAssertEqual(first.settings.compactBlankLines, true)
        XCTAssertEqual(first.settings.leftMargin, 25)
        XCTAssertEqual(first.settings.rightMargin, 25)
        XCTAssertTrue(first.settings.usesSystemTypeface)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("reading.json").path))
        XCTAssertEqual(Library(root: root).settings, first.settings)

        var sans = first.settings
        sans.fontName = ".system"
        sans.bodyWeight = .bold
        first.set(sans)
        let afterChoice = Library(root: root)
        XCTAssertEqual(afterChoice.settings, sans, "The two sentinels must not be coalesced on restart")
        XCTAssertEqual(afterChoice.settings.font(size: 19).fontName, UIFont.systemFont(ofSize: 19, weight: .bold).fontName)
        afterChoice.set(.factory)
        XCTAssertEqual(Library(root: root).settings, .factory)
    }

    @MainActor
    func testV29ShelfWithoutReadingFileKeepsSystemSansAndExistingPerBookChoices() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let oldIndex = """
        [
          {"id":"older","title":"原来的书","author":"","format":"txt","length":13,"position":10,"returnPosition":8,
           "readerOpened":true,"opened":812345678,"marks":[
             {"id":"A0300000-0000-4000-8000-000000000001","kind":"note","offset":8,"length":2,"quote":"😀","note":"旧批注"}
           ],"typography":{"fontName":".system","size":24,"lineSpacing":14,"paragraphSpacing":8,
                           "margin":39,"indent":"一字缩进","bodyWeight":"粗体"}},
          {"id":"default","title":"未改排版","author":"","format":"txt","length":13,"position":0,
           "readerOpened":false,"opened":812345679,"marks":[]}
        ]
        """
        let doc = ##"""
        {"text":"第一章 桥\n甲乙😀旁读。","chapters":[{"start":0,"bodyStart":6,"number":"第一章","title":"桥","opensPage":true}]}
        """##
        let inventory = Data(oldIndex.utf8)
        let canonical = Data(doc.utf8)
        let appearance = Data(#"{"interface":"dark","reading":"white"}"#.utf8)
        let fixedFiles = ["library.json": inventory, "library-recovery.json": inventory, "Books/older.json": canonical,
                          "Books/default.json": canonical, "appearance.json": appearance]
        for (path, data) in fixedFiles { try write(data, at: path, in: root) }

        for _ in 0..<2 {
            let library = Library(root: root)
            XCTAssertNil(library.error)
            XCTAssertEqual(library.settings.fontName, ".system")
            XCTAssertEqual(library.settings.size, 20)
            XCTAssertNil(library.settings.compactBlankLines, "An upgrade must preserve existing paragraph handling")
            XCTAssertEqual(library.settings.lineSpacing, 9)
            XCTAssertEqual(library.readingSettings(for: "default"), library.settings)
            let older = try XCTUnwrap(library.book("older"))
            let local = library.readingSettings(for: older.id)
            XCTAssertEqual(local.fontName, ".system")
            XCTAssertEqual(local.size, 24)
            XCTAssertEqual(local.leftMargin, 39)
            XCTAssertEqual(local.bodyWeight, .bold)
            XCTAssertEqual(older.position, 10)
            XCTAssertEqual(older.returnPosition, 8)
            let content = try await library.readingContent(older.id).content
            XCTAssertEqual(content.source.length, older.length)
            XCTAssertEqual(content.document.text, "第一章 桥\n甲乙😀旁读。")
            let mark = try XCTUnwrap(older.marks.first)
            XCTAssertEqual(mark.note, "旧批注")
            XCTAssertTrue(mark.matches(content.source))

            XCTAssertEqual(library.appearance.interface, .dark)
            XCTAssertEqual(library.appearance.reading.paper(for: .dark).background, .white,
                           "An explicit white paper stays white in the dark interface")
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("reading.json").path),
                           "Opening an older shelf must not install new typography defaults")
            for (path, data) in fixedFiles {
                XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), data, path)
            }
        }
    }

    @MainActor
    func testSearchFieldNeverOffsetsTheInsertionPointOrHintOutsideItsOwnBounds() {
        let field = FolioSearchInput(frame: .zero)
        for direction in [UISemanticContentAttribute.forceLeftToRight, .forceRightToLeft] {
            field.semanticContentAttribute = direction
            for width in [CGFloat(120), 195, 260, 310] {
                field.bounds = CGRect(x: 0, y: 0, width: width, height: 44)
                field.applySearchStyle(prompt: "在本书中搜索")
                XCTAssertEqual(field.placeholder, "在本书中搜索")
                XCTAssertEqual(field.accessibilityLabel, field.placeholder)
                XCTAssertEqual(field.font?.familyName, UIFont(name: FolioTypeface.sans, size: 16)?.familyName)
                XCTAssertTrue(field.adjustsFontForContentSizeCategory)
                for value in ["", "渡口", String(repeating: "ملف 目录🌊", count: 20)] {
                    field.text = value
                    field.layoutIfNeeded()
                    let area = field.textRect(forBounds: field.bounds)
                    XCTAssertEqual(area, field.editingRect(forBounds: field.bounds))
                    XCTAssertEqual(area, field.placeholderRect(forBounds: field.bounds))
                    XCTAssertTrue(field.bounds.contains(area))
                    XCTAssertEqual(area.minX, 4, accuracy: 0.01)
                    XCTAssertEqual(area.width, width - 8, accuracy: 0.01)
                }
            }
        }
    }

    func testFolioChapterOpeningUsesTheDesignFacesIndependentlyOfBodyOverrides() throws {
        var page = PageGeometry(width: 402, height: 784, topInset: 62, bottomInset: 28,
                                settings: .factory, folioChrome: true)
        let sans = try XCTUnwrap(UIFont(name: FolioTypeface.sans, size: 15))
        let serif = try XCTUnwrap(UIFont(name: FolioTypeface.serif, size: 32))
        XCTAssertEqual(page.numberFont.familyName, sans.familyName)
        XCTAssertEqual(page.titleFont.familyName, serif.familyName)
        XCTAssertEqual(page.numberFont.pointSize, 15)
        XCTAssertEqual(page.titleFont.pointSize, 32)
        XCTAssertEqual(page.runningTitleFont.pointSize, 13)
        let title = page.titleFont
        let number = page.numberFont
        page.settings.size = 31
        page.settings.fontName = "Menlo-Regular"
        XCTAssertEqual(page.titleFont, title)
        XCTAssertEqual(page.numberFont, number)
        XCTAssertNotEqual(page.font.familyName, title.familyName)
    }

    func testBuiltInFontNamesLoadAndVariableSerifUsesDifferentNativeWeights() throws {
        let names = [FolioTypeface.sans, FolioTypeface.serif, FolioTypeface.numbers, FolioTypeface.brand]
        let preV3Names = ["NotoSansSC-Thin", "NotoSerifSC-ExtraLight", "DMSans-9ptRegular", "Newsreader16pt-Regular"]
        XCTAssertTrue(Set(names).isDisjoint(with: preV3Names), "Bundled faces must not own v2 user's PostScript names")
        for name in names {
            XCTAssertNotNil(UIFont(name: name, size: 20), "Bundled UIFont failed to register: \(name)")
        }

        var typography = ReadingSettings.factory
        typography.bodyWeight = .regular
        let regular = typography.font(size: 32)
        typography.bodyWeight = .bold
        let bold = typography.font(size: 32)
        let sample = "MWmwmMWmwm" as NSString
        let regularWidth = sample.size(withAttributes: [.font: regular]).width
        let boldWidth = sample.size(withAttributes: [.font: bold]).width
        XCTAssertGreaterThan(regularWidth, 0)
        XCTAssertGreaterThan(boldWidth, regularWidth + 1, "Bold must reach the variable font's actual native weight")
    }

    @MainActor
    func testPreviouslyImportedPostScriptNameIsNotTakenByTheNewBundledTypeface() throws {
        let root = try makeRoot()
        let legacyName = "NotoSerifSC-ExtraLight"
        let fontFile = "A0300000-0000-4000-8000-000000000002.ttf"
        let relativeFont = "Fonts/\(fontFile)"
        let fontURL = root.appendingPathComponent(relativeFont)
        defer {
            CTFontManagerUnregisterFontsForURL(fontURL as CFURL, .process, nil)
            try? FileManager.default.removeItem(at: root)
        }

        // Derived from the existing synthetic Folio QA test face: glyphs are unchanged,
        // only its names deliberately collide with the un-namespaced upstream serif.
        let personalFont = try XCTUnwrap(Data(base64Encoded: "AAEAAAAKAIAAAwAgT1MvMkUA5QgAAAEoAAAAYGNtYXAAVZlYAAABmAAAAERnbHlmqBxoqAAAAegAAABCaGVhZDDzomAAAACsAAAANmhoZWEGxAN1AAAA5AAAACRobXR4COgAggAAAYgAAAAQbG9jYQAhABEAAAHcAAAACm1heHAABgAIAAABCAAAACBuYW1lqSzcFQAAAiwAAAH4cG9zdGp5aJsAAAQkAAAALwABAAAAAQAAIdj0Rl8PPPUAAwPoAAAAAOc2r0kAAAAA5zavSQAeAAADUgLuAAAAAwACAAAAAAAAAAEAAANS/2oAAAPoAB4AHgNSAAEAAAAAAAAAAAAAAAAAAAAEAAEAAAAEAAYAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwI6AZAABQAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABCAAAAAAAAAAAAAAAPz8/PwAAACCYzgNS/2oAAANSAJYAAAAAAAAAAAAAAAAAAAAgAAAB9AAAASwAAAHgAB4D6ABkAAAAAgAAAAMAAAAUAAMAAQAAABQABAAwAAAACAAIAAIAAAAgAEGYzv//AAAAIABBmM7////h/8FnNQABAAAAAAAAAAAAAAAAAAAAEQAhAAAAAQAeAAABwgK8AAUAADMTEyMDAx7cyIJQWgK8/UQBpP5cAAEAZABkA1IC7gAFAAA3ESEVIRFkAu79dmQCimT92gAAAAAAAAoAfgABAAAAAAABAB4AAAABAAAAAAACAAcAHgABAAAAAAADAB0AJQABAAAAAAAEACYAQgABAAAAAAAGABYAaAADAAEECQABADwAfgADAAEECQACAA4AugADAAEECQADADoAyAADAAEECQAEAEwBAgADAAEECQAGACwBTkZvbGlvIFFBIExlZ2FjeSBQZXJzb25hbCBTZXJpZlJlZ3VsYXJGb2xpbyBRQSBjb2xsaXNpb24gZml4dHVyZSB2MUZvbGlvIFFBIExlZ2FjeSBQZXJzb25hbCBTZXJpZiBSZWd1bGFyTm90b1NlcmlmU0MtRXh0cmFMaWdodABGAG8AbABpAG8AIABRAEEAIABMAGUAZwBhAGMAeQAgAFAAZQByAHMAbwBuAGEAbAAgAFMAZQByAGkAZgBSAGUAZwB1AGwAYQByAEYAbwBsAGkAbwAgAFEAQQAgAGMAbwBsAGwAaQBzAGkAbwBuACAAZgBpAHgAdAB1AHIAZQAgAHYAMQBGAG8AbABpAG8AIABRAEEAIABMAGUAZwBhAGMAeQAgAFAAZQByAHMAbwBuAGEAbAAgAFMAZQByAGkAZgAgAFIAZQBnAHUAbABhAHIATgBvAHQAbwBTAGUAcgBpAGYAUwBDAC0ARQB4AHQAcgBhAEwAaQBnAGgAdAACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAADACQBAgR3aW5kAA=="))
        let settings = ##"""
        {"fontName":"NotoSerifSC-ExtraLight","size":23,"lineSpacing":9,"paragraphSpacing":7,"margin":28,"indent":"两字缩进"}
        """##
        let index = ##"""
        [{"id":"personal","title":"字体测试","author":"","format":"txt","length":100,"position":18,"opened":812345677,
          "marks":[],"typography":{"fontName":"NotoSerifSC-ExtraLight","size":20,"lineSpacing":11,
                                  "paragraphSpacing":9,"margin":32,"indent":"一字缩进"}}]
        """##
        let aliases = Data(#"{"A0300000-0000-4000-8000-000000000002.ttf/NotoSerifSC-ExtraLight":"我的旧字体"}"#.utf8)
        let fixedFiles = [relativeFont: personalFont, "library.json": Data(index.utf8),
                          "library-recovery.json": Data(index.utf8), "reading.json": Data(settings.utf8),
                          "font-display-names.json": aliases]
        for (path, data) in fixedFiles { try write(data, at: path, in: root) }

        let library = Library(root: root)
        XCTAssertNil(library.error)
        let face = try XCTUnwrap(library.fonts.first { $0.name == legacyName })
        XCTAssertEqual(face.file, fontURL)
        XCTAssertEqual(library.displayName(for: face), "我的旧字体")
        XCTAssertEqual(library.settings.fontName, legacyName)
        XCTAssertEqual(library.readingSettings(for: "personal").fontName, legacyName)
        XCTAssertEqual(library.readingSettings(for: "personal").size, 20)
        XCTAssertEqual(library.settings.font(size: 23).familyName, "Folio QA Legacy Personal Serif")
        XCTAssertNotEqual(library.settings.font(size: 23).familyName, ReadingSettings.factory.font(size: 23).familyName)
        XCTAssertEqual(try library.importFont(fontURL), face, "Reimport must not duplicate or replace the user's existing face")

        let afterRestart = Library(root: root)
        XCTAssertEqual(afterRestart.displayName(for: face), "我的旧字体")
        XCTAssertEqual(afterRestart.book("personal")?.position, 18)
        XCTAssertEqual(afterRestart.settings.fontName, legacyName)
        XCTAssertEqual(afterRestart.readingSettings(for: "personal").fontName, legacyName)
        for (path, data) in fixedFiles {
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(path)), data, path)
        }

        try afterRestart.removeFont(face)
        XCTAssertTrue(afterRestart.fonts.isEmpty)
        XCTAssertEqual(afterRestart.settings.fontName, ".system")
        XCTAssertEqual(afterRestart.readingSettings(for: "personal").fontName, ".system")
        XCTAssertNotNil(UIFont(name: FolioTypeface.serif, size: 23), "Removing a local face may not unregister bundled fonts")
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("Folio-V3-Compatibility-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ data: Data, at path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}
