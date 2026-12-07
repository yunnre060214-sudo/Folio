import Foundation
import os

enum BookFormat: String, Codable {
    case txt, epub, md

    var name: String {
        switch self {
        case .txt: return "TXT"
        case .epub: return "EPUB"
        case .md: return "Markdown"
        }
    }
}

struct Chapter: Codable, Identifiable, Hashable {
    var start: Int
    var bodyStart: Int
    var number: String
    var title: String
    var opensPage: Bool
    // Optional canonical UTF-16 ranges, populated only from actual EPUB figcaption elements.
    // Existing book JSON remains valid and is never reimported just to get styling.
    var captionRanges: [NSRange]? = nil

    var openingTitle: String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let key: (String) -> String = { $0.filter { !$0.isWhitespace } }
        return !number.isEmpty && key(number) == key(clean) ? "" : clean
    }

    var id: Int { start }
    var displayTitle: String {
        [number, openingTitle].filter { !$0.isEmpty }.joined(separator: "  ")
    }

    static func matchingIndices(in chapters: [Chapter], query: String) -> [Int] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        guard !terms.isEmpty else { return Array(chapters.indices) }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        var matches: [Int] = []
        for (index, chapter) in chapters.enumerated() {
            guard !Task.isCancelled else { break }
            let title = chapter.displayTitle
            if terms.allSatisfy({ title.range(of: $0, options: options) != nil }) {
                matches.append(index)
            }
        }
        return matches
    }
}

struct BookDocument: Codable, Sendable {
    var text: String
    var chapters: [Chapter]
    /// New imports record whether canonical source is eligible for formatted reading. Missing in older libraries.
    var markupSource: Bool? = nil

    func validate(in source: NSString) throws {
        guard source.length > 0, chapters.first?.start == 0 else { throw LibraryDataError.document }
        var previousStart = -1
        var previousBodyStart = 0
        for chapter in chapters {
            guard chapter.start > previousStart, chapter.start >= previousBodyStart,
                  chapter.start < source.length, chapter.bodyStart >= chapter.start,
                  chapter.bodyStart <= source.length else { throw LibraryDataError.document }
            previousStart = chapter.start
            previousBodyStart = chapter.bodyStart
        }
    }

    func index(containing offset: Int) -> Int {
        var low = 0
        var high = chapters.count
        while low < high {
            let middle = (low + high) / 2
            if chapters[middle].start <= offset { low = middle + 1 }
            else { high = middle }
        }
        return max(0, low - 1)
    }

    func bodyRange(at index: Int, in source: NSString) -> NSRange {
        let start = chapters[index].bodyStart
        var end = index + 1 < chapters.count ? chapters[index + 1].start : source.length
        // The next header is hidden from this page, but retained in the canonical text.
        while end > start && [10, 13, 32, 9, 0x3000].contains(source.character(at: end - 1)) {
            end -= 1
        }
        return NSRange(location: start, length: end - start)
    }

    func search(for query: String, limit: Int = 250) -> [SearchHit] {
        searchPage(for: query, limit: limit).hits
    }

    func searchPage(for query: String, from offset: Int = 0, limit: Int = 100) -> SearchPage {
        let source = text as NSString
        guard !query.isEmpty, limit > 0 else { return SearchPage(hits: [], nextOffset: nil) }
        var hits: [SearchHit] = []
        var cursor = max(0, offset)
        while cursor < source.length && !Task.isCancelled {
            let scope = NSRange(location: cursor, length: source.length - cursor)
            let result = source.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: scope)
            guard result.location != NSNotFound, result.length > 0 else { break }
            if hits.count == limit { return SearchPage(hits: hits, nextOffset: result.location) }

            let chapter = index(containing: result.location)
            let lower = chapters.indices.contains(chapter) ? chapters[chapter].start : 0
            let upper = chapter + 1 < chapters.count ? chapters[chapter + 1].start : source.length
            // Never show an unrelated preceding chapter as context. Limit pasted long
            // queries in the row, but preserve the full canonical match for navigation.
            let left = max(lower, result.location - 32)
            let displayedEnd = min(NSMaxRange(result), result.location + 88)
            let right = displayedEnd < NSMaxRange(result) ? displayedEnd : max(NSMaxRange(result), min(upper, NSMaxRange(result) + 48))
            let window = source.rangeOfComposedCharacterSequences(for: NSRange(location: left, length: right - left))
            let prefix = window.location > lower ? "…" : ""
            let suffix = NSMaxRange(window) < upper || NSMaxRange(window) < NSMaxRange(result) ? "…" : ""
            let excerpt = prefix + source.substring(with: window)
                .replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ") + suffix
            let match = NSRange(location: prefix.utf16.count + result.location - window.location,
                                length: min(NSMaxRange(result), NSMaxRange(window)) - result.location)
            hits.append(SearchHit(sourceRange: result, excerpt: excerpt, match: match))
            cursor = NSMaxRange(result)
        }
        return SearchPage(hits: hits, nextOffset: nil)
    }
}

enum LibraryDataError: LocalizedError {
    case inventory, document

    var errorDescription: String? {
        switch self {
        case .inventory: return "书架索引无法安全写入。"
        case .document: return "这本书的正文或章节坐标已损坏。"
        }
    }
}

extension Chapter: Sendable {}

struct SearchPage: Sendable {
    let hits: [SearchHit]
    let nextOffset: Int?
}

struct SearchHit: Identifiable, Sendable {
    let sourceRange: NSRange
    let excerpt: String
    /// Match within the shortened preview, not the length or location in the source.
    let match: NSRange
    var offset: Int { sourceRange.location }
    var id: Int { offset }
}

struct Book: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var author: String
    var format: BookFormat
    var length: Int
    var position: Int = 0
    var opened: Date = .now
    var marks: [ReadingMark] = []
    var typography: ReadingSettings?
    var pinned: Bool?
    var sourceDigest: String?
    var chapterReadCoverage: ChapterReadCoverage?
    /// Canonical UTF-16 location before a temporary navigation away from the text.
    var returnPosition: Int? = nil

    // Missing in older libraries: the import-time date was never proof of opening.
    var readerOpened: Bool? = false
    /// Per-edition presentation preference, never a conversion of the underlying document.
    var formattedReading: Bool? = nil

    var progress: Double {
        min(1, Double(max(position, 0)) / Double(max(length - 1, 1)))
    }
}

struct ReadingMark: Identifiable, Codable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case bookmark, highlight, note
        var title: String {
            switch self {
            case .bookmark: return "书签"
            case .highlight: return "划线"
            case .note: return "笔记"
            }
        }
        var icon: String {
            switch self {
            case .bookmark: return "bookmark"
            case .highlight: return "highlighter"
            case .note: return "note.text"
            }
        }
    }
    var id = UUID()
    var kind: Kind
    var offset: Int
    var length: Int = 0
    var quote: String
    var note: String = ""

    /// Exact canonical prefix for new page bookmarks; a legacy display quote may start after a heading.
    var anchorPrefix: String? = nil

    var endOffset: Int {
        let (end, overflow) = offset.addingReportingOverflow(max(0, length))
        return overflow ? Int.max : end
    }
}

struct ImportedBook: Sendable {
    let book: Book
    let document: BookDocument
}

extension Book: Sendable {}
extension BookFormat: Sendable {}
extension ReadingMark: Sendable {}
extension ReadingMark.Kind: Sendable {}

enum ImportError: LocalizedError {
    case unsupported, empty, tooLarge, encoding, archive, epub, protected, invalidFont, invalidPosition
    case emptyArchive, archiveLimit, chapterPattern, chapterPatternTimeout, tooManyChapters, conflictingFont
    case replacementChangesText, replacementUnavailable, unsupportedCompression, replacementSourceMismatch

    var errorDescription: String? {
        switch self {
        case .unsupported: return "请选择 TXT、EPUB、Markdown 或 ZIP 文件。"
        case .empty: return "这份文件没有可阅读的正文。"
        case .tooLarge: return "文件超过 Folio 的导入大小上限。"
        case .encoding: return "无法按当前编码读取文本。请选择其他编码，或将原文件另存为 UTF-8。"
        case .archive: return "压缩包已损坏或使用了不支持的压缩方式。"
        case .epub: return "无法读取这份 EPUB 的正文结构。"
        case .protected: return "文件受保护或压缩条目已加密。"
        case .invalidFont: return "无法读取字体，请选择有效的 TTF 或 OTF 文件。"
        case .conflictingFont: return "此文件包含与已安装字体同名的字体。"
        case .invalidPosition: return "请在本章正文中选中新的章节起点。"
        case .emptyArchive: return "ZIP 中没有可导入的 TXT、EPUB 或 Markdown。"
        case .archiveLimit: return "ZIP 可导入文件超过 200 个，或展开后合计超过 160 MB。"
        case .chapterPattern: return "请输入有效的章节正则表达式，最多 240 个字符。"
        case .chapterPatternTimeout: return "章节正则匹配超时，请缩小匹配范围或简化规则。"
        case .tooManyChapters: return "识别到超过 50,000 个标题，请缩小章节规则的匹配范围。"
        case .replacementChangesText: return "当前导入设置改变了正文。请选择保留两本，以保存原书的阅读位置和批注。"
        case .unsupportedCompression: return "压缩方式不受支持。"
        case .replacementSourceMismatch: return "原文件内容不同，不能覆盖已有书籍。请保留为独立版本。"
        case .replacementUnavailable: return "书架上已找不到要替换的原书。"
        }
    }
}

enum ReadingTrace {
    static let signposter = OSSignposter(subsystem: "io.github.yunnre060214.folio", category: "Reading")
}

// A single immutable text bridge can be shared by the reader and background layout tasks.
struct ReadingContent: @unchecked Sendable {
    let document: BookDocument
    let source: NSString

    let markupDetected: Bool
    let markupCarry: [Int:String]

    init(_ document: BookDocument) {
        self.document = document
        let text = document.text as NSString
        source = text
        markupDetected = document.markupSource ?? MarkdownSignals.detect(text)
        markupCarry = markupDetected ? MarkdownSignals.carry(for: document, source: text) : [:]
    }
}
