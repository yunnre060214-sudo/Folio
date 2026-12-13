import CoreText
import SwiftUI
import UIKit

struct ReadingSettings: Codable, Hashable, Sendable {
    static let systemFontName = ".system"
    static let systemFontLabel = "系统默认"
    static let systemSerifFontName = ".system.serif"
    static let systemSerifFontLabel = "系统宋体"
    static let systemSansFontLabel = "系统黑体"
    static let sizeRange = 14.0...34.0
    static let sizeStep = 0.5

    mutating func stepSize(_ direction: Double) {
        size = min(Self.sizeRange.upperBound, max(Self.sizeRange.lowerBound, size + direction * Self.sizeStep))
    }

    static let trackingRange = -1.0...5.0
    static let trackingStep = 0.25
    static let paragraphSpacingRange = 0.0...32.0
    static let paragraphSpacingStep = 0.5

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

    enum BodyWeight: String, Codable, CaseIterable {
        case standard = "默认", regular = "常规", bold = "粗体"
    }

    enum Paper: String, Codable, CaseIterable {
        // The two following-appearance papers are distinct from fixed white / pure black.
        case folioDay = "书页·昼"
        case folioNight = "书页·夜"
        case white = "白纸"
        case cream = "米黄纸"
        case sage = "雾绿纸"
        case mist = "雾蓝纸"
        case dark = "夜间"

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer().decode(String.self)
            // Upgrading a warm or green theme keeps all of the book's typography settings.
            self = Self(rawValue: value) ?? .white
        }

        var isDark: Bool { self == .dark || self == .folioNight }

        var background: UIColor {
            switch self {
            case .folioDay: return FolioPalette.ui(FolioPalette.paper)
            case .folioNight: return FolioPalette.ui(FolioPalette.night)
            case .white: return .white
            case .cream: return FolioPalette.ui(FolioPalette.sand)
            case .sage: return FolioPalette.ui(FolioPalette.leaf)
            case .mist: return FolioPalette.ui(FolioPalette.blue)
            case .dark: return .black
            }
        }

        var ink: UIColor {
            switch self {
            case .folioDay: return FolioPalette.ui(FolioPalette.ink)
            case .folioNight: return FolioPalette.ui(FolioPalette.nightInk)
            case .white: return .black
            case .cream: return Self.rgb(40, 35, 24)
            case .sage: return Self.rgb(25, 40, 32)
            case .mist: return Self.rgb(24, 35, 52)
            case .dark: return .white
            }
        }

        /// Fixed against the selected paper, independently of the surrounding interface.
        func secondaryInk(increasedContrast: Bool) -> UIColor {
            if increasedContrast { return ink }
            switch self {
            case .folioDay: return FolioPalette.ui(FolioPalette.sub)
            case .folioNight: return FolioPalette.ui(FolioPalette.nightSub)
            case .white: return Self.rgb(86, 89, 94)
            case .cream: return Self.rgb(95, 81, 58)
            case .sage: return Self.rgb(68, 87, 75)
            case .mist: return Self.rgb(66, 84, 103)
            case .dark: return Self.rgb(179, 184, 190)
            }
        }

        var selection: UIColor {
            switch self {
            case .folioDay: return FolioPalette.ui(FolioPalette.highlight)
            case .folioNight: return FolioPalette.ui(0x4A4330)
            case .white: return UIColor(white: 0.87, alpha: 1)
            case .cream: return Self.rgb(235, 215, 170)
            case .sage: return Self.rgb(201, 225, 210)
            case .mist: return Self.rgb(198, 217, 241)
            case .dark: return UIColor(white: 0.25, alpha: 1)
            }
        }

        private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> UIColor {
            UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
        }
        var searchHighlight: UIColor {
            if self == .folioDay { return FolioPalette.ui(FolioPalette.highlight) }
            if self == .folioNight { return FolioPalette.ui(0x404B36) }
            return self == .dark ? UIColor(red: 0.12, green: 0.28, blue: 0.51, alpha: 1)
                : UIColor(red: 0.76, green: 0.87, blue: 1, alpha: 1)
        }
    }

    var fontName = Self.systemFontName
    var size = 20.0
    var lineSpacing = 9.0
    var paragraphSpacing = 7.0
    var margin = 28.0
    var indent = Indent.two
    var paper: Paper? // Retained for migrating older appearance settings.
    var leftMarginOverride: Double?
    var rightMarginOverride: Double?
    var topPadding: Double?
    var bottomPadding: Double?
    var tracking: Double?
    var compactBlankLines: Bool?
    var bodyWeight: BodyWeight?
    var justifyText: Bool?

    var leftMargin: Double {
        get { leftMarginOverride ?? margin }
        set { leftMarginOverride = newValue }
    }

    var rightMargin: Double {
        get { rightMarginOverride ?? margin }
        set { rightMarginOverride = newValue }
    }

    var usesSystemTypeface: Bool {
        fontName == Self.systemFontName || fontName == Self.systemSerifFontName
    }

    /// Use the book design on first install and explicit reset only. Older settings,
    /// including the .system sentinel and a missing v2 preferences file, stay intact.
    static var factory: Self {
        var style = Self()
        style.fontName = systemSerifFontName
        style.size = 19
        style.lineSpacing = max(0, 34 - style.font(size: 19).lineHeight)
        style.paragraphSpacing = 15
        // The paper design separates paragraphs once, even in a TXT with a blank
        // line between paragraphs. PageSourceMap preserves all source offsets.
        style.compactBlankLines = true
        style.margin = 25
        return style
    }

    var letterSpacing: Double {
        get { tracking ?? 0 }
        set { tracking = newValue }
    }

    func font(size: CGFloat, heading: Bool = false) -> UIFont {
        let body = bodyWeight ?? .standard
        let systemWeight: UIFont.Weight = heading ? .semibold : (body == .bold ? .bold : .regular)
        if fontName == Self.systemSerifFontName {
            let weight = heading || body == .bold ? 700 : (body == .regular ? 400 : 500)
            return FolioTypeface.readingSerif(size: size, weight: weight)
        }
        if !usesSystemTypeface, EditorialFaces.Role(rawValue: fontName) == nil, let custom = UIFont(name: fontName, size: size) { return custom }
        return UIFont.systemFont(ofSize: size, weight: systemWeight)
    }
}

struct FontFace: Identifiable, Hashable {
    let name: String
    let label: String
    let file: URL
    var id: String { name }
    // The copied file has a stable, locally generated UUID basename. Deleting and
    // reinstalling a typeface cannot accidentally resurrect an old display name.
    var aliasKey: String { file.lastPathComponent + "/" + name }
}

enum FontAliasError: LocalizedError {
    case invalid, duplicate, missing
    var errorDescription: String? {
        switch self {
        case .invalid: return "请使用最多 48 个字符的单行名称。"
        case .duplicate: return "此显示名称已被其他字体使用。"
        case .missing: return "这款字体已不在本机字体库中。"
        }
    }
}

@MainActor
final class Library: ObservableObject {
    private struct ReadingActivity {
        var position: Int?
        var opened: Date?
        var coverage: ChapterReadCoverage?

        func apply(to book: inout Book) {
            if let position { book.position = position }
            if let opened { book.opened = opened; book.readerOpened = true }
            if let coverage { book.chapterReadCoverage = coverage }
        }
    }

    @Published private(set) var books: [Book] = []
    @Published private(set) var settings = ReadingSettings()
    @Published private(set) var appearance = AppearanceSettings()
    @Published private(set) var fonts: [FontFace] = []
    @Published private(set) var fontAliases: [String: String] = [:]
    private var aliasesFile: URL { root.appendingPathComponent("font-display-names.json") }
    @Published private(set) var editorialFaces = EditorialFaces.resolved()
    private func refreshEditorialFaces() {
        let current = EditorialFaces.resolved()
        if current != editorialFaces { editorialFaces = current }
    }
    @Published var error: String?

    private let root: URL
    private let docs: URL
    private let originals: URL
    private let fontFolder: URL
    private var covers: URL { root.appendingPathComponent("Covers", isDirectory: true) }
    private var appearanceFile: URL { root.appendingPathComponent("appearance.json") }
    private let files = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let inventoryQueue = DispatchQueue(label: "folio.library.write", qos: .utility)
    private var activity: [String: ReadingActivity] = [:]
    private var activityTimer: Task<Void, Never>?
    private var inventoryRevision = 0
    private var inventoryNeedsRetry = false
    private var checkpointFailures = 0
    private var didReportCheckpointFailure = false
    private var canWriteInventory = true
    private var inventoryFile: URL { root.appendingPathComponent("library.json") }
    private var recoveryFile: URL { root.appendingPathComponent("library-recovery.json") }
    private var lastOpened: (id: String, content: ReadingContent, pagination: PaginationCache)?
    private var documentRevision = 0

    init(root location: URL? = nil) {
        root = location ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Folio", isDirectory: true)
        docs = root.appendingPathComponent("Books", isDirectory: true)
        originals = root.appendingPathComponent("Originals", isDirectory: true)
        fontFolder = root.appendingPathComponent("Fonts", isDirectory: true)
        let firstOpen = !files.fileExists(atPath: inventoryFile.path)
            && !files.fileExists(atPath: recoveryFile.path) && !files.fileExists(atPath: docs.path)
        loadInventory()
        if let saved = try? Data(contentsOf: aliasesFile),
           let aliases = try? decoder.decode([String: String].self, from: saved) { fontAliases = aliases }
        let preferences = root.appendingPathComponent("reading.json")
        if let data = try? Data(contentsOf: preferences),
           let stored = try? decoder.decode(ReadingSettings.self, from: data) {
            settings = stored
        } else if firstOpen && canWriteInventory && !files.fileExists(atPath: preferences.path) {
            set(.factory)
        }
        loadAppearance(migrating: settings.paper)
        settings.paper = nil
        do {
            try files.createDirectory(at: fontFolder, withIntermediateDirectories: true)
            let fontFiles = try files.contentsOfDirectory(at: fontFolder, includingPropertiesForKeys: nil)
            for url in fontFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                guard let faces = try? fontFaces(in: url),
                      faces.allSatisfy({ face in !fonts.contains { $0.name == face.name } }),
                      (try? registerFontFile(url)) != nil else { continue }
                fonts.append(contentsOf: faces)
            }
            refreshEditorialFaces()
            reconcileFontSelections()
        } catch {
            if self.error == nil { self.error = "无法读取导入的字体。\(error.localizedDescription)" }
        }
    }

    private func loadInventory() {
        let hasInventory = files.fileExists(atPath: inventoryFile.path)
        if let primary = try? readInventory(inventoryFile) {
            books = primary
            if (try? readInventory(recoveryFile)) != primary {
                try? encoder.encode(primary).write(to: recoveryFile, options: .atomic)
            }
            return
        }
        if let recovered = try? readInventory(recoveryFile) {
            books = recovered
            do {
                if hasInventory {
                    let damaged = root.appendingPathComponent("library-damaged-\(UUID().uuidString).json")
                    try files.copyItem(at: inventoryFile, to: damaged)
                }
                try encoder.encode(recovered).write(to: inventoryFile, options: .atomic)
                error = "书架索引已从本地检查点恢复。"
            } catch {
                canWriteInventory = false
                self.error = "已读取书架检查点。无法写回索引，本次仍可阅读，阅读记录和书架改动暂时无法保存。\(error.localizedDescription)"
            }
            return
        }

        do {
            try files.createDirectory(at: docs, withIntermediateDirectories: true)
            guard !hasInventory, !files.fileExists(atPath: recoveryFile.path),
                  try files.contentsOfDirectory(atPath: docs.path).isEmpty else { throw LibraryDataError.inventory }
            try Self.writeInventory([], to: inventoryFile, recovery: recoveryFile)
        } catch {
            canWriteInventory = false
            self.error = "无法打开书架索引。已有正文和原文件仍保留在本机。\(error.localizedDescription)"
        }
    }

    private func readInventory(_ url: URL) throws -> [Book] {
        let items = try decoder.decode([Book].self, from: Data(contentsOf: url))
        guard Set(items.map(\.id)).count == items.count, items.allSatisfy({ book in
            !book.id.isEmpty && book.id == (book.id as NSString).lastPathComponent && book.id != "." && book.id != ".."
                && book.length >= 0 && book.position >= 0
        }) else { throw LibraryDataError.inventory }
        return items
    }

    func book(_ id: String) -> Book? {
        guard var book = books.first(where: { $0.id == id }) else { return nil }
        activity[id]?.apply(to: &book)
        return book
    }

    func document(_ id: String) async throws -> BookDocument {
        try await readingContent(id).content.document
    }

    func readingContent(_ id: String) async throws -> (content: ReadingContent, pagination: PaginationCache) {
        if let lastOpened, lastOpened.id == id {
            ReadingTrace.signposter.emitEvent("Document Cache Hit")
            return (lastOpened.content, lastOpened.pagination)
        }
        lastOpened = nil
        let url = documentURL(id)
        let revision = documentRevision
        let read = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let data: Data
            do {
                let interval = ReadingTrace.signposter.beginInterval("Read Book Data")
                defer { ReadingTrace.signposter.endInterval("Read Book Data", interval) }
                data = try Data(contentsOf: url, options: .mappedIfSafe)
            }
            try Task.checkCancellation()
            let decoding = ReadingTrace.signposter.beginInterval("Decode Book")
            defer { ReadingTrace.signposter.endInterval("Decode Book", decoding) }
            let document = try JSONDecoder().decode(BookDocument.self, from: data)
            let content = ReadingContent(document)
            try document.validate(in: content.source)
            try Task.checkCancellation()
            return content
        }
        let content = try await withTaskCancellationHandler {
            try await read.value
        } onCancel: {
            read.cancel()
        }
        try Task.checkCancellation()
        // A replacement or directory edit while decoding must not leave stale content cached.
        if revision != documentRevision { return try await readingContent(id) }
        let pagination = PaginationCache()
        let textBytes = content.document.text.utf8.count + content.source.length * 2
        if textBytes <= 24 * 1_024 * 1_024 { lastOpened = (id, content, pagination) }
        return (content, pagination)
    }

    func discardReadingCache() {
        documentRevision += 1
        lastOpened = nil
    }

    func duplicate(of source: BookImportSource) -> Book? {
        books.first { $0.format == source.format && ($0.sourceDigest ?? $0.id) == source.digest }
    }

    func sameTitle(as title: String, excluding source: BookImportSource) -> Book? {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return books.first {
            ($0.format != source.format || ($0.sourceDigest ?? $0.id) != source.digest) &&
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
                .compare(key, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }
    }

    enum ImportDecision {
        case add, keepBoth, replace(String)
    }

    func storeImport(_ preview: PreparedBook, source: BookImportSource, decision: ImportDecision) async throws -> Book {
        guard canWriteInventory else { throw LibraryDataError.inventory }
        let timing = ReadingTrace.signposter.beginInterval("Save Imported Book")
        defer { ReadingTrace.signposter.endInterval("Save Imported Book", timing) }
        let document = preview.item.document
        let existingURL: URL?
        if case .replace(let id) = decision {
            guard let prior = book(id) else { throw ImportError.replacementUnavailable }
            guard prior.format == source.format, (prior.sourceDigest ?? prior.id) == source.digest else {
                throw ImportError.replacementSourceMismatch
            }
            existingURL = documentURL(id)
        }
        else { existingURL = nil }
        let encoded = try await prepareImportWork {
            if let existingURL {
                let old = try JSONDecoder().decode(BookDocument.self, from: Data(contentsOf: existingURL))
                guard old.text.utf16.elementsEqual(document.text.utf16) else {
                    throw ImportError.replacementChangesText
                }
            }
            try Task.checkCancellation()
            return try JSONEncoder().encode(document)
        }
        try Task.checkCancellation()

        var imported = preview.item.book
        switch decision {
        case .add:
            if let existing = duplicate(of: source) { return existing }
            if book(imported.id) != nil { imported.id = UUID().uuidString }
        case .keepBoth:
            imported.id = UUID().uuidString
        case .replace(let id):
            guard let existing = book(id) else { throw ImportError.replacementUnavailable }
            guard existing.format == source.format, (existing.sourceDigest ?? existing.id) == source.digest else {
                throw ImportError.replacementSourceMismatch
            }
            imported = existing
        }
        let directory = originals.appendingPathComponent(imported.id, isDirectory: true)
        let newOriginal = originalURL(for: imported) == nil
        let destination = documentURL(imported.id)
        do {
            try files.createDirectory(at: docs, withIntermediateDirectories: true)
            if newOriginal {
                try files.createDirectory(at: directory, withIntermediateDirectories: true)
                try source.data.write(to: directory.appendingPathComponent(source.filename), options: .atomic)
            }
            try encoded.write(to: destination, options: .atomic)
            if existingURL != nil { invalidateDocument(imported.id) }
            if existingURL == nil { try updateBooks(books + [imported]) }
        }
        catch {
            if existingURL == nil { try? files.removeItem(at: destination) }
            if newOriginal { try? files.removeItem(at: directory) }
            throw error
        }
        if let cover = preview.cover {
            try? files.createDirectory(at: covers, withIntermediateDirectories: true)
            try? cover.write(to: coverURL(for: imported.id), options: .atomic)
        }
        return imported
    }

    func coverURL(for id: String) -> URL {
        covers.appendingPathComponent(id + ".jpg")
    }

    func originalURL(for book: Book) -> URL? {
        let directory = originals.appendingPathComponent(book.id, isDirectory: true)
        return try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
            .first { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    func save(_ document: BookDocument, for id: String) throws {
        guard canWriteInventory else { throw LibraryDataError.inventory }
        try document.validate(in: document.text as NSString)
        try files.createDirectory(at: docs, withIntermediateDirectories: true)
        try encoder.encode(document).write(to: documentURL(id), options: .atomic)
        invalidateDocument(id)
    }

    @discardableResult
    func change(_ id: String, _ body: (inout Book) -> Void) -> Bool {
        guard let index = books.firstIndex(where: { $0.id == id }) else { return false }
        var updated = books
        body(&updated[index])
        guard updated[index] != books[index] else { return true }
        do {
            try updateBooks(updated)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func remove(_ item: Book) {
        do {
            try updateBooks(books.filter { $0.id != item.id })
            invalidateDocument(item.id)
            try? files.removeItem(at: documentURL(item.id))
            try? files.removeItem(at: originals.appendingPathComponent(item.id, isDirectory: true))
            try? files.removeItem(at: coverURL(for: item.id))
        } catch { self.error = error.localizedDescription }
    }

    func recordReading(_ id: String, position: Int? = nil, opened: Date? = nil) {
        guard canWriteInventory, let item = book(id) else { return }
        let position = position.flatMap { (0...item.length).contains($0) ? $0 : nil }
        guard position != nil && position != item.position || opened != nil && (opened != item.opened || item.readerOpened != true) else { return }
        if let position { activity[id, default: ReadingActivity()].position = position }
        if let opened { activity[id, default: ReadingActivity()].opened = opened }
        scheduleReadingCheckpoint()
    }

    /// A jump and its remembered origin must commit together. A pending page turn must
    /// not overwrite the explicit destination, nor be lost when the transaction fails.
    @discardableResult
    func setReadingExcursion(_ id: String, position: Int, returnPosition: Int?) -> Bool {
        guard let index = books.firstIndex(where: { $0.id == id }) else { return false }
        let length = books[index].length
        guard (0...length).contains(position),
              returnPosition.map({ (0...length).contains($0) }) ?? true else { return false }
        var snapshot = booksApplyingActivity(to: books)
        snapshot[index].position = position
        snapshot[index].returnPosition = returnPosition
        do {
            try commitInventory(snapshot)
            return true
        } catch {
            self.error = "无法保存阅读位置。\(error.localizedDescription)"
            return false
        }
    }

    func recordChapterExposure(_ exposure: ChapterReadCoverage.Span, for id: String) {
        guard canWriteInventory, let book = book(id), exposure.start >= 0, exposure.end <= book.length else { return }
        var coverage = book.chapterReadCoverage ?? ChapterReadCoverage()
        guard coverage.insert(exposure) else { return }
        activity[id, default: ReadingActivity()].coverage = coverage
        scheduleReadingCheckpoint()
    }

    private func scheduleReadingCheckpoint(after delay: Duration = .seconds(1)) {
        guard activityTimer == nil, !activity.isEmpty || inventoryNeedsRetry else { return }
        // An active reading session checkpoints even when turns never stop long enough to debounce.
        activityTimer = Task { [weak self] in
            do { try await Task.sleep(for: delay) }
            catch { return }
            self?.flushReadingActivity()
        }
    }

    func flushReadingActivity(completion: (@MainActor @Sendable () -> Void)? = nil) {
        activityTimer?.cancel()
        activityTimer = nil
        if !activity.isEmpty || inventoryNeedsRetry {
            let snapshot = booksApplyingActivity(to: books)
            activity.removeAll()
            inventoryNeedsRetry = false
            inventoryRevision += 1
            let revision = inventoryRevision
            let url = inventoryFile
            let recovery = recoveryFile
            inventoryQueue.async { [weak self] in
                let failure: String?
                do {
                    try Self.writeInventory(snapshot, to: url, recovery: recovery)
                    failure = nil
                } catch { failure = error.localizedDescription }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.inventoryRevision == revision else { return }
                    if let failure {
                        self.inventoryNeedsRetry = true
                        self.checkpointFailures = min(self.checkpointFailures + 1, 3)
                        switch self.checkpointFailures {
                        case 1: self.scheduleReadingCheckpoint()
                        case 2: self.scheduleReadingCheckpoint(after: .seconds(3))
                        default:
                            if !self.didReportCheckpointFailure, self.error == nil {
                                self.didReportCheckpointFailure = true
                                self.error = "暂时无法保存阅读记录。上一次保存的记录仍保留。\(failure)"
                            }
                        }
                    } else {
                        self.checkpointFailures = 0
                        self.didReportCheckpointFailure = false
                    }
                }
            }
            if books != snapshot { books = snapshot }
        }
        if let completion {
            inventoryQueue.async { DispatchQueue.main.async { completion() } }
        }
    }

    func retryReadingCheckpointIfNeeded() {
        guard inventoryNeedsRetry else { return }
        checkpointFailures = 0
        flushReadingActivity()
    }

    func flushOnBackground() {
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let finish: @MainActor @Sendable () -> Void = {
            guard task != .invalid else { return }
            let ending = task
            task = .invalid
            app.endBackgroundTask(ending)
        }
        task = app.beginBackgroundTask(withName: "Folio Reading Progress", expirationHandler: finish)
        flushReadingActivity(completion: finish)
    }

    func readingSettings(for bookID: String) -> ReadingSettings {
        var active = book(bookID)?.typography ?? settings
        active.paper = nil
        return typographyWithAvailableFont(active)
    }

    /// Starting an override copies the current preview without changing other books.
    /// Returning to the global default discards only this book's override (confirmed by the reader).
    @discardableResult
    func setBookTypographyScope(_ local: Bool, draft: ReadingSettings, for bookID: String) -> ReadingSettings {
        guard let item = book(bookID), (item.typography != nil) != local else { return readingSettings(for: bookID) }
        var value = typographyWithAvailableFont(draft)
        value.paper = nil
        change(bookID) { $0.typography = local ? value : nil }
        return readingSettings(for: bookID)
    }

    func setTypography(_ typography: ReadingSettings, for bookID: String) {
        guard let item = book(bookID) else { return }
        var updated = typographyWithAvailableFont(typography)
        updated.paper = nil
        if item.typography != nil {
            change(bookID) { $0.typography = updated }
        } else {
            set(updated)
        }
    }

    func setInterfaceAppearance(_ value: AppearanceSettings.Interface) {
        var updated = appearance
        updated.interface = value
        setAppearance(updated)
    }

    func setReadingAppearance(_ value: AppearanceSettings.Reading) {
        var updated = appearance
        updated.reading = value
        setAppearance(updated)
    }

    private func loadAppearance(migrating paper: ReadingSettings.Paper?) {
        do {
            if files.fileExists(atPath: appearanceFile.path) {
                appearance = try decoder.decode(AppearanceSettings.self, from: Data(contentsOf: appearanceFile))
            } else {
                if let paper { appearance.interface = paper.isDark ? .dark : .light }
                try encoder.encode(appearance).write(to: appearanceFile, options: .atomic)
            }
        } catch {
            self.error = "无法读取或保存外观设置。\(error.localizedDescription)"
        }
    }

    private func setAppearance(_ updated: AppearanceSettings) {
        guard updated != appearance else { return }
        do {
            try encoder.encode(updated).write(to: appearanceFile, options: .atomic)
            appearance = updated
        } catch {
            self.error = error.localizedDescription
        }
    }

    func set(_ requested: ReadingSettings) {
        var updated = typographyWithAvailableFont(requested)
        updated.paper = nil
        guard updated != settings else { return }
        do {
            try encoder.encode(updated).write(to: root.appendingPathComponent("reading.json"), options: .atomic)
            settings = updated
        }
        catch { self.error = error.localizedDescription }
    }

    func importFont(_ source: URL) throws -> FontFace {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.lowercased()
        let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard ["ttf", "otf"].contains(ext), values.isRegularFile == true,
              (values.fileSize ?? Int.max) <= 32 * 1_024 * 1_024 else {
            throw ImportError.invalidFont
        }
        let url = fontFolder.appendingPathComponent(UUID().uuidString + "." + ext)
        try files.copyItem(at: source, to: url)
        do {
            let faces = try fontFaces(in: url)
            let matching = faces.compactMap { candidate in fonts.first { $0.name == candidate.name } }
            if matching.count == faces.count, let existing = matching.first {
                try files.removeItem(at: url)
                return existing
            }
            guard matching.isEmpty else { throw ImportError.conflictingFont }
            try registerFontFile(url)
            fonts.append(contentsOf: faces)
            refreshEditorialFaces()
            return faces[0]
        } catch {
            try? files.removeItem(at: url)
            throw error
        }
    }

    func displayName(for face: FontFace) -> String { fontAliases[face.aliasKey] ?? face.label }

    func setDisplayName(_ requested: String, for face: FontFace) throws {
        guard fonts.contains(face) else { throw FontAliasError.missing }
        let name = requested.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count <= 48, name.utf8.count <= 192,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw FontAliasError.invalid
        }
        var next = fontAliases
        if name.isEmpty || name == face.label { next[face.aliasKey] = nil }
        else {
            let same: (String) -> Bool = { name.localizedCaseInsensitiveCompare($0) == .orderedSame }
            guard !same(ReadingSettings.systemFontLabel), !same(ReadingSettings.systemSerifFontLabel),
                  !same(ReadingSettings.systemSansFontLabel),
                  !fonts.contains(where: { $0.name != face.name && same(displayName(for: $0)) }) else {
                throw FontAliasError.duplicate
            }
            next[face.aliasKey] = name
        }
        guard next != fontAliases else { return }
        try encoder.encode(next).write(to: aliasesFile, options: .atomic)
        fontAliases = next
    }

    func removeFont(_ font: FontFace) throws {
        guard let installed = fonts.first(where: { $0 == font }) else { return }
        let url = installed.file
        let unregistered = CTFontManagerUnregisterFontsForURL(url as CFURL, .process, nil)
        do {
            try files.removeItem(at: url)
        } catch let reason as NSError where reason.domain == NSCocoaErrorDomain && reason.code == NSFileNoSuchFileError {
            // The file was already removed. Its selections still need to be cleared.
        } catch {
            if unregistered { try? registerFontFile(url) }
            throw error
        }
        let removed = Set(fonts.filter { $0.file == url }.map(\.aliasKey))
        fonts.removeAll { $0.file == url }
        let kept = fontAliases.filter { !removed.contains($0.key) }
        if kept != fontAliases {
            fontAliases = kept
            // A stale on-disk UUID key is inert even if alias cleanup fails.
            do { try encoder.encode(kept).write(to: aliasesFile, options: .atomic) }
            catch { self.error = "字体已移除；无法清理显示名称记录。" }
        }
        refreshEditorialFaces()
        reconcileFontSelections()
    }

    func typographyWithAvailableFont(_ typography: ReadingSettings) -> ReadingSettings {
        guard !typography.usesSystemTypeface, EditorialFaces.Role(rawValue: typography.fontName) != nil || !fonts.contains(where: { $0.name == typography.fontName }) else {
            return typography
        }
        var updated = typography
        updated.fontName = ReadingSettings.systemFontName
        return updated
    }

    private func reconcileFontSelections() {
        set(settings)
        let updated = books.map { book in
            var book = book
            book.typography = book.typography.map(typographyWithAvailableFont)
            return book
        }
        guard updated != books else { return }
        do { try updateBooks(updated) }
        catch {
            books = updated
            self.error = error.localizedDescription
        }
    }

    private func fontFaces(in url: URL) throws -> [FontFace] {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else {
            throw ImportError.invalidFont
        }
        let faces = descriptors.compactMap { descriptor -> FontFace? in
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { return nil }
            let label = CTFontDescriptorCopyAttribute(descriptor, kCTFontDisplayNameAttribute) as? String ?? name
            return FontFace(name: name, label: label, file: url)
        }
        guard !faces.isEmpty else { throw ImportError.invalidFont }
        return faces
    }

    private func registerFontFile(_ url: URL) throws {
        var error: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        let failure = error?.takeRetainedValue()
        if registered || failure.map(CFErrorGetCode) == CTFontManagerError.alreadyRegistered.rawValue { return }
        if failure.map(CFErrorGetCode) == CTFontManagerError.duplicatedName.rawValue { throw ImportError.conflictingFont }
        throw ImportError.invalidFont
    }

    private func updateBooks(_ updated: [Book]) throws {
        try commitInventory(booksApplyingActivity(to: updated))
    }

    private func commitInventory(_ snapshot: [Book]) throws {
        guard canWriteInventory else { throw LibraryDataError.inventory }
        let url = inventoryFile
        let recovery = recoveryFile
        // Metadata mutations keep their synchronous error handling and serialize with checkpoints.
        try inventoryQueue.sync { try Self.writeInventory(snapshot, to: url, recovery: recovery) }
        inventoryRevision += 1
        inventoryNeedsRetry = false
        checkpointFailures = 0
        didReportCheckpointFailure = false
        activityTimer?.cancel()
        activityTimer = nil
        activity.removeAll()
        books = snapshot
    }

    private func booksApplyingActivity(to books: [Book]) -> [Book] {
        books.map { book in
            var updated = book
            activity[book.id]?.apply(to: &updated)
            return updated
        }
    }

    nonisolated private static func writeInventory(_ books: [Book], to url: URL, recovery: URL) throws {
        let interval = ReadingTrace.signposter.beginInterval("Write Library Index", "\(books.count) books")
        defer { ReadingTrace.signposter.endInterval("Write Library Index", interval) }
        let data = try JSONEncoder().encode(books)
        try data.write(to: url, options: .atomic)
        // The primary commit is authoritative. An older valid checkpoint survives a failed mirror write.
        try? data.write(to: recovery, options: .atomic)
    }

    private func invalidateDocument(_ id: String) {
        documentRevision += 1
        if lastOpened?.id == id { lastOpened = nil }
    }

    private func documentURL(_ id: String) -> URL {
        docs.appendingPathComponent(id + ".json")
    }
}
