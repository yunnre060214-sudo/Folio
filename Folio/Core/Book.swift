import Foundation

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

    var id: Int { start }
    var displayTitle: String {
        [number, title].filter { !$0.isEmpty }.joined(separator: "  ")
    }
}

struct BookDocument: Codable, Sendable {
    var text: String
    var chapters: [Chapter]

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
        let source = text as NSString
        guard !query.isEmpty else { return [] }
        var hits: [SearchHit] = []
        var offset = 0
        while offset < source.length && hits.count < limit && !Task.isCancelled {
            let scope = NSRange(location: offset, length: source.length - offset)
            let result = source.range(of: query, options: [.caseInsensitive, .diacriticInsensitive], range: scope)
            guard result.location != NSNotFound else { break }
            let start = max(0, result.location - 16)
            let end = min(source.length, NSMaxRange(result) + 26)
            let snippetRange = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
            let excerpt = source.substring(with: snippetRange).replacingOccurrences(of: "\n", with: " ")
            hits.append(SearchHit(offset: result.location, excerpt: excerpt))
            offset = NSMaxRange(result)
        }
        return hits
    }
}

extension Chapter: Sendable {}

struct SearchHit: Identifiable, Sendable {
    let offset: Int
    let excerpt: String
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

    var progress: Double {
        min(1, Double(position) / Double(max(length - 1, 1)))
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

    var errorDescription: String? {
        switch self {
        case .unsupported: return "请选择 TXT、EPUB 或 Markdown 文件。"
        case .empty: return "这份文件没有可阅读的正文。"
        case .tooLarge: return "文件超过 Folio 的导入大小上限。"
        case .encoding: return "无法识别文本编码，请尝试保存为 UTF-8。"
        case .archive: return "EPUB 压缩包已损坏或使用了不支持的压缩方式。"
        case .epub: return "无法读取这份 EPUB 的正文结构。"
        case .protected: return "这份 EPUB 含有受保护的正文。"
        case .invalidFont: return "无法读取字体，请选择有效的 TTF 或 OTF 文件。"
        case .invalidPosition: return "请在本章正文中选中新的章节起点。"
        }
    }
}
