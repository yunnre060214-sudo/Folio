import Foundation

enum ChapterRule: String, CaseIterable, Identifiable, Sendable {
    case automatic = "智能识别"
    case numbered = "标准编号"
    case none = "不识别标题"
    case custom = "自定义正则"

    var id: Self { self }
}

struct ChapterScan: Sendable {
    let chapters: [Chapter]
    let report: ChapterReport

    func chapter(for example: ChapterReport.Example) -> Chapter? {
        chapters.first { $0.start == example.chapterStart }
    }
}

struct TextImportPreview: Sendable {
    let document: BookDocument
    let scan: ChapterScan
    let removedAds: Int
}

struct ChapterReport: Sendable {
    enum Issue: Hashable, Sendable {
        case unrecognized, longBody, contents, weakNumbering, emptyBody, duplicate, numbering
    }

    struct Warning: Identifiable, Sendable {
        let id: Issue
        let message: String
    }

    /// Immutable reference to the precise occurrence in canonical UTF-16 coordinates.
    /// Display labels may repeat or change; an issue is identified by kind and source offset.
    struct Example: Identifiable, Sendable {
        struct ID: Hashable, Sendable {
            let issue: Issue
            let chapterStart: Int
        }

        let id: ID
        let label: String
        let explanation: String
        var issue: Issue { id.issue }
        var chapterStart: Int { id.chapterStart }
    }

    private(set) var recognized = 0
    var emptyHeadings = 0
    var contentsEntries = 0
    var weakEntries = 0
    var longBlocks = 0
    var noHeadingsInLongText = false
    var reviewCount: Int { emptyHeadings + duplicateCount + numberingCount + longBlocks + (noHeadingsInLongText ? 1 : 0) }
    var needsReview: Bool { reviewCount > 0 }
    private(set) var reviewExamples: [Example] = []
    var examples: [String] { reviewExamples.map(\.label) }
    private(set) var duplicateCount = 0
    private(set) var numberingCount = 0

    func summary(for rule: ChapterRule) -> String {
        if rule == .none { return "已关闭章节标题识别" }
        return recognized == 0 ? "未识别到章节标题，将按正文阅读" : "识别到 \(recognized) 个标题"
    }

    var warnings: [String] { reviewWarnings.map(\.message) }

    var reviewWarnings: [Warning] {
        var result: [Warning] = []
        if noHeadingsInLongText {
            result.append(Warning(id: .unrecognized, message: "长文本未识别到卷章；请核对正文或调整章节规则。"))
        }
        if longBlocks > 0 {
            result.append(Warning(id: .longBody, message: "\(longBlocks) 段正文异常长，可能有漏识别的章名；长章本身也属正常。"))
        }
        if contentsEntries > 0 {
            result.append(Warning(id: .contents, message: "\(contentsEntries) 行疑似前置目录或带页码的目录条目，已保留在原文，不重复建章。"))
        }
        if weakEntries > 0 {
            result.append(Warning(id: .weakNumbering, message: "\(weakEntries) 个列表式编号缺少连续章节依据，已保留在正文。"))
        }
        if emptyHeadings > 0 {
            result.append(Warning(id: .emptyBody, message: "\(emptyHeadings) 个无独立正文的标题已留在正文中"))
        }
        if duplicateCount > 0 {
            result.append(Warning(id: .duplicate, message: "\(duplicateCount) 个标题或编号重复"))
        }
        if numberingCount > 0 {
            result.append(Warning(id: .numbering, message: "\(numberingCount) 处编号不连续或倒序"))
        }
        return result
    }

    func count(for issue: Issue) -> Int {
        switch issue {
        case .unrecognized: return noHeadingsInLongText ? 1 : 0
        case .longBody: return longBlocks
        case .contents: return contentsEntries
        case .weakNumbering: return weakEntries
        case .emptyBody: return emptyHeadings
        case .duplicate: return duplicateCount
        case .numbering: return numberingCount
        }
    }

    mutating func inspect(_ chapters: [Chapter]) {
        recognized = chapters.count
        duplicateCount = 0
        numberingCount = 0
        reviewExamples.removeAll(keepingCapacity: true)
        var seenTitles: Set<String> = []
        var seenNumbers: Set<Int> = []
        var previous: Int?
        for chapter in chapters {
            if TextImport.isVolume(chapter.number) {
                previous = nil
                seenNumbers.removeAll(keepingCapacity: true)
                seenTitles.removeAll(keepingCapacity: true)
                continue
            }
            let label = chapter.title.isEmpty ? chapter.number : chapter.title
            let title = label.filter { !$0.isWhitespace }.lowercased()
            let repeatedTitle = !seenTitles.insert(title).inserted
            guard let number = Self.ordinal(chapter.number) else {
                if repeatedTitle { recordDuplicate(chapter) }
                continue
            }
            let repeatedNumber = !seenNumbers.insert(number).inserted
            if repeatedTitle || repeatedNumber { recordDuplicate(chapter) }
            if let previous, number != previous, number != previous + 1 {
                numberingCount += 1
                record(.numbering, chapter: chapter,
                       label: "编号 \(previous) → \(number) · \(chapter.displayTitle)",
                       explanation: "编号 \(previous) 后直接出现编号 \(number)。")
            }
            previous = number
        }
    }

    private mutating func recordDuplicate(_ chapter: Chapter) {
        duplicateCount += 1
        record(.duplicate, chapter: chapter,
               label: "重复 · \(chapter.displayTitle)",
               explanation: "\(chapter.number.isEmpty ? "这一章" : chapter.number)的标题或编号在本卷再次出现。")
    }

    private mutating func record(_ issue: Issue, chapter: Chapter, label: String, explanation: String) {
        guard reviewExamples.count < 6 else { return }
        reviewExamples.append(Example(id: .init(issue: issue, chapterStart: chapter.start), label: label, explanation: explanation))
    }

    static func ordinal(_ label: String) -> Int? {
        let compact = label.filter { !$0.isWhitespace }.lowercased()
        let digits: Substring
        if compact.hasPrefix("第"), let last = compact.last, "章节節回话話集幕".contains(last) {
            digits = compact.dropFirst().dropLast()
        } else if compact.hasPrefix("chapter") {
            digits = compact.dropFirst("chapter".count)
        } else if compact.allSatisfy({ $0.isNumber }) {
            digits = compact[...]
        } else {
            return nil
        }
        guard !digits.isEmpty, digits.count <= 12 else { return nil }
        if compact.hasPrefix("chapter"), let value = TXTDirectory.roman(String(digits)) { return value }
        let numerals: [Character: Int] = [
            "零": 0, "〇": 0, "一": 1, "壹": 1, "二": 2, "贰": 2, "貳": 2, "两": 2, "兩": 2,
            "三": 3, "叁": 3, "參": 3, "四": 4, "肆": 4, "五": 5, "伍": 5, "六": 6, "陆": 6,
            "陸": 6, "七": 7, "柒": 7, "八": 8, "捌": 8, "九": 9, "玖": 9
        ]
        let units: [Character: Int] = ["十": 10, "拾": 10, "百": 100, "佰": 100, "千": 1_000, "仟": 1_000]
        var total = 0
        var section = 0
        var pending = 0
        for character in digits {
            if let unit = units[character] {
                section += max(1, pending) * unit
                pending = 0
            } else if character == "万" || character == "萬" {
                total += (section + pending) * 10_000
                section = 0
                pending = 0
            } else if let digit = numerals[character] ?? character.wholeNumberValue {
                guard digit < 10, pending <= 1_000_000 else { return nil }
                pending = pending * 10 + digit
            } else {
                return nil
            }
        }
        let number = total + section + pending
        return number <= 1_000_000 ? number : nil
    }
}

/// Shared title validation for discrete chapter rename actions, independent of persistence.
enum ChapterReviewTitle {
    static func rename(_ chapter: Chapter, to candidate: String) -> Chapter? {
        let title = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let parts = TextImport.heading(title) ?? ("", title)
        var result = chapter
        result.number = parts.0
        result.title = parts.1
        result.opensPage = true
        return result
    }
}

struct CustomChapterRule {
    private let expression: NSRegularExpression
    private let deadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000

    init(_ pattern: String) throws {
        guard !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              pattern.utf16.count <= 240 else { throw ImportError.chapterPattern }
        do { expression = try NSRegularExpression(pattern: pattern) }
        catch { throw ImportError.chapterPattern }
    }

    func heading(_ value: String) throws -> (String, String)? {
        let line = value.trimmingCharacters(in: TextImport.trim)
        let source = line as NSString
        let full = NSRange(location: 0, length: source.length)
        guard full.length > 0 else { return nil }
        guard DispatchTime.now().uptimeNanoseconds < deadline else { throw ImportError.chapterPatternTimeout }
        var matched = false
        var timedOut = false
        expression.enumerateMatches(in: line, options: [.anchored, .reportProgress, .reportCompletion], range: full) {
            result, flags, stop in
            if Task.isCancelled || flags.contains(.internalError) || DispatchTime.now().uptimeNanoseconds >= deadline {
                timedOut = true
                stop.pointee = true
            } else if let result {
                matched = result.range == full
                stop.pointee = true
            }
        }
        try Task.checkCancellation()
        if timedOut { throw ImportError.chapterPatternTimeout }
        guard matched else { return nil }
        if let standard = TextImport.heading(line) { return standard }
        return ("", line)
    }
}
