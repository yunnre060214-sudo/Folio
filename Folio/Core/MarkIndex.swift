import Foundation

/// A display index only. Table-of-contents edits change labels, never stored source ranges.
struct MarkIndex {
    struct Row: Identifiable {
        let mark: ReadingMark
        let chapter: String?
        let ordinal: Int?
        var id: UUID { mark.id }
        var located: Bool { chapter != nil }
        var location: String {
            guard let chapter else { return "原文位置无法确认" }
            return ordinal.map { chapter + " · 书签 " + String($0) } ?? chapter
        }
    }
    static let empty = MarkIndex(rows: [], validIDs: [])
    private init(rows: [Row], validIDs: Set<UUID>) { self.rows = rows; self.validIDs = validIDs }

    let rows: [Row]
    let validIDs: Set<UUID>

    init(marks: [ReadingMark], document: BookDocument, source: NSString) {
        var ordinals: [Int: Int] = [:]
        let sorted = marks.sorted { a, b in
            a.offset == b.offset ? a.id.uuidString < b.id.uuidString : a.offset < b.offset
        }
        rows = sorted.map { mark in
            let i = document.index(containing: mark.offset)
            guard document.chapters.indices.contains(i), mark.matches(source) else {
                return Row(mark: mark, chapter: nil, ordinal: nil)
            }
            let title = document.chapters[i].displayTitle
            let chapter = title.isEmpty ? "目录第 \(i + 1) 项" : title
            if mark.kind == .bookmark { ordinals[i, default: 0] += 1 }
            return Row(mark: mark, chapter: chapter, ordinal: mark.kind == .bookmark ? ordinals[i] : nil)
        }
        validIDs = Set(rows.lazy.filter(\.located).map(\.id))
    }
}

extension ReadingMark {
    func matches(_ source: NSString) -> Bool {
        guard offset >= 0, offset < source.length, length >= 0, length <= source.length - offset,
              source.rangeOfComposedCharacterSequence(at: offset).location == offset else { return false }
        if kind == .bookmark {
            guard length == 0 else { return false }
            // Old books have immutable canonical text and no verification prefix.
            guard let anchorPrefix else { return true }
            return Self.hasLiteral(anchorPrefix, at: offset, in: source)
        }
        guard length > 0, quote.utf16.count == length,
              source.rangeOfComposedCharacterSequence(at: offset + length - 1).upperBound == offset + length else { return false }
        return Self.hasLiteral(quote, at: offset, in: source)
    }

    static func hasLiteral(_ text: String, at offset: Int, in source: NSString) -> Bool {
        guard offset >= 0, offset < source.length, !text.isEmpty else { return false }
        let count = text.utf16.count
        guard count <= source.length - offset else { return false }
        return source.compare(text, options: .literal, range: NSRange(location: offset, length: count)) == .orderedSame
    }

    static func prefix(in source: NSString, at offset: Int) -> String? {
        guard offset >= 0, offset < source.length else { return nil }
        let range = source.rangeOfComposedCharacterSequences(for:
                NSRange(location: offset, length: min(20, source.length - offset)))
        return source.substring(with: range)
    }
}

struct NoteDraft {
    let original: ReadingMark
    var text: String
    var failed = false
    init(_ mark: ReadingMark) { original = mark; text = mark.note }
    var dirty: Bool { !text.utf8.elementsEqual(original.note.utf8) }
    var cleanText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    mutating func commit(_ save: (ReadingMark) -> Bool) -> Bool {
        guard !cleanText.isEmpty else { return false }
        var edited = original
        edited.note = cleanText
        failed = !save(edited)
        return !failed
    }
}
