import Foundation

enum ShelfReadingState: Equatable {
    case unopened, noRecord, savedPosition, opened, reading, reachedEnd, fullyRead

    init(_ book: Book) {
        let spans = book.chapterReadCoverage
        if book.length > 0, spans?.contains(.init(start: 0, end: book.length)) == true { self = .fullyRead }
        else if book.length > 0, spans?.contains(.init(start: book.length - 1, end: book.length)) == true { self = .reachedEnd }
        else if spans?.spans.isEmpty == false { self = .reading }
        else if book.readerOpened == true { self = .opened }
        else if book.position > 0 { self = .savedPosition }
        else { self = book.readerOpened == false ? .unopened : .noRecord }
    }

    var label: String {
        switch self {
        case .unopened: return "未打开"
        case .noRecord: return "无阅读记录"
        case .savedPosition: return "已存位置"
        case .opened: return "已打开"
        case .reading: return "阅读中"
        case .reachedEnd: return "到过书末"
        case .fullyRead: return "全书已读"
        }
    }
}

enum DirectoryRole: Equatable {
    case volume, appendix, chapter, continuation
    init(_ chapter: Chapter) {
        if !chapter.opensPage && chapter.title.hasSuffix("（续）") { self = .continuation; return }
        // Only style explicit labels, never fabricate an EPUB nav-tree parent.
        let label = chapter.number.trimmingCharacters(in: .whitespacesAndNewlines)
        if chapter.opensPage && TextImport.isVolume(label) { self = .volume; return }
        let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if label.hasPrefix("附录") || label.hasPrefix("附錄") || title.hasPrefix("附录") || title.hasPrefix("附錄")
            || title.caseInsensitiveCompare("Appendix") == .orderedSame || title.lowercased().hasPrefix("appendix ") {
            self = .appendix
        } else { self = .chapter }
    }
}

/// A collection view over either the canonical index range or the immutable search result.
/// The unfiltered 50,000-row directory doesn't allocate an array as scroll state changes.
struct DirectoryIndices: RandomAccessCollection {
    typealias Index = Int
    typealias Element = Row
    struct Row: Identifiable {
        let id: Int // canonical source offset
        let index: Int
    }
    let chapters: [Chapter]
    let matches: [Int]?
    var startIndex: Int { 0 }
    var endIndex: Int { matches?.count ?? chapters.count }
    subscript(_ position: Int) -> Row {
        let index = matches?[position] ?? position
        return Row(id: chapters[index].start, index: index)
    }
}
