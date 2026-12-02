import CoreText
import SwiftUI
import UIKit

struct ReadingSettings: Codable, Hashable {
    enum Typeface: String, CaseIterable {
        case song = "宋体"
        case system = "黑体"
        case mono = "等宽"
    }

    enum Indent: String, Codable, CaseIterable {
        case two = "两字缩进"
        case one = "一字缩进"
        case none = "不缩进"

        var count: CGFloat {
            switch self {
            case .two: return 2
            case .one: return 1
            case .none: return 0
            }
        }
    }

    enum Paper: String, Codable, CaseIterable {
        case white = "白纸"
        case warm = "暖纸"
        case green = "护眼"
        case dark = "夜间"

        var background: UIColor {
            switch self {
            case .white: return UIColor(red: 0.966, green: 0.966, blue: 0.973, alpha: 1)
            case .warm: return UIColor(red: 0.957, green: 0.939, blue: 0.897, alpha: 1)
            case .green: return UIColor(red: 0.888, green: 0.923, blue: 0.883, alpha: 1)
            case .dark: return UIColor(red: 0.102, green: 0.110, blue: 0.105, alpha: 1)
            }
        }

        var ink: UIColor {
            self == .dark ? UIColor(white: 0.88, alpha: 1) : UIColor(white: 0.075, alpha: 1)
        }
        var secondary: Color {
            self == .dark ? Color(white: 0.65) : Color(white: 0.38)
        }
        var selection: UIColor {
            self == .dark ? UIColor(red: 0.42, green: 0.33, blue: 0.14, alpha: 1) :
                UIColor(red: 0.98, green: 0.88, blue: 0.57, alpha: 1)
        }
    }

    var fontName = Typeface.song.rawValue
    var size = 20.0
    var lineSpacing = 13.0
    var paragraphSpacing = 10.0
    var margin = 34.0
    var indent = Indent.two
    var paper = Paper.white

    func font(size: CGFloat, heading: Bool = false) -> UIFont {
        switch Typeface(rawValue: fontName) {
        case .song:
            return UIFont(name: "STSongti-SC-Bold", size: size) ?? UIFont.systemFont(ofSize: size, weight: .semibold)
        case .system:
            return UIFont.systemFont(ofSize: size, weight: heading ? .semibold : .regular)
        case .mono:
            return UIFont.monospacedSystemFont(ofSize: size, weight: heading ? .semibold : .regular)
        case nil:
            return UIFont(name: fontName, size: size) ??
                UIFont(name: "STSongti-SC-Bold", size: size) ?? UIFont.systemFont(ofSize: size, weight: .regular)
        }
    }
}

struct FontFace: Identifiable, Hashable {
    let name: String
    let label: String
    var id: String { name }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published private(set) var settings = ReadingSettings()
    @Published private(set) var fonts: [FontFace] = []
    @Published var error: String?

    private let root: URL
    private let docs: URL
    private let fontFolder: URL
    private let files = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Folio", isDirectory: true)
        docs = root.appendingPathComponent("Books", isDirectory: true)
        fontFolder = root.appendingPathComponent("Fonts", isDirectory: true)
        do {
            try files.createDirectory(at: docs, withIntermediateDirectories: true)
            try files.createDirectory(at: fontFolder, withIntermediateDirectories: true)
            let inventory = root.appendingPathComponent("library.json")
            let preferences = root.appendingPathComponent("reading.json")
            if files.fileExists(atPath: inventory.path) {
                books = try decoder.decode([Book].self, from: Data(contentsOf: inventory))
            }
            if let data = try? Data(contentsOf: preferences),
               let stored = try? decoder.decode(ReadingSettings.self, from: data) { settings = stored }
            for url in try files.contentsOfDirectory(at: fontFolder, includingPropertiesForKeys: nil) {
                if let faces = try? register(url) { fonts.append(contentsOf: faces.filter { !fonts.contains($0) }) }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func book(_ id: String) -> Book? { books.first { $0.id == id } }

    func document(_ id: String) throws -> BookDocument {
        try decoder.decode(BookDocument.self, from: Data(contentsOf: documentURL(id), options: .mappedIfSafe))
    }

    @discardableResult
    func add(_ item: ImportedBook) throws -> Book {
        if let existing = book(item.book.id) { return existing }
        try save(item.document, for: item.book.id)
        do { try updateBooks(books + [item.book]) }
        catch {
            try? files.removeItem(at: documentURL(item.book.id))
            throw error
        }
        return item.book
    }

    func save(_ document: BookDocument, for id: String) throws {
        try encoder.encode(document).write(to: documentURL(id), options: .atomic)
    }

    func change(_ id: String, _ body: (inout Book) -> Void) {
        guard let index = books.firstIndex(where: { $0.id == id }) else { return }
        var updated = books
        body(&updated[index])
        guard updated[index] != books[index] else { return }
        do { try updateBooks(updated) }
        catch { self.error = error.localizedDescription }
    }

    func remove(_ item: Book) {
        do {
            try updateBooks(books.filter { $0.id != item.id })
            try? files.removeItem(at: documentURL(item.id))
        } catch { self.error = error.localizedDescription }
    }

    func set(_ key: WritableKeyPath<ReadingSettings, Double>, _ value: Double) {
        var update = settings
        update[keyPath: key] = value
        set(update)
    }

    func set(_ updated: ReadingSettings) {
        guard updated != settings else { return }
        settings = updated
        do { try encoder.encode(updated).write(to: root.appendingPathComponent("reading.json"), options: .atomic) }
        catch { self.error = error.localizedDescription }
    }

    func importFont(_ source: URL) throws {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.lowercased()
        guard ["ttf", "otf"].contains(ext),
              (try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 32 * 1_024 * 1_024 else {
            throw ImportError.invalidFont
        }
        let url = fontFolder.appendingPathComponent(UUID().uuidString + "." + ext)
        try files.copyItem(at: source, to: url)
        do {
            let faces = try register(url)
            if faces.allSatisfy({ fonts.contains($0) }) { try? files.removeItem(at: url) }
            else { fonts.append(contentsOf: faces.filter { !fonts.contains($0) }) }
            if let face = faces.first {
                var update = settings
                update.fontName = face.name
                set(update)
            }
        } catch {
            try? files.removeItem(at: url)
            throw error
        }
    }

    private func register(_ url: URL) throws -> [FontFace] {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              !descriptors.isEmpty else { throw ImportError.invalidFont }
        var registrationError: Unmanaged<CFError>?
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, &registrationError)
        if let registrationError { _ = registrationError.takeRetainedValue() }
        let faces = descriptors.compactMap { descriptor -> FontFace? in
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
                  let font = UIFont(name: name, size: 20) else { return nil }
            let label = CTFontDescriptorCopyAttribute(descriptor, kCTFontDisplayNameAttribute) as? String ?? font.familyName
            return FontFace(name: name, label: label)
        }
        guard !faces.isEmpty else { throw ImportError.invalidFont }
        return faces
    }

    private func updateBooks(_ updated: [Book]) throws {
        try encoder.encode(updated).write(to: root.appendingPathComponent("library.json"), options: .atomic)
        books = updated
    }

    private func documentURL(_ id: String) -> URL {
        docs.appendingPathComponent(id + ".json")
    }
}
