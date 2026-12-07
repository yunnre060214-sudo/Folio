import Foundation

enum TextImport {
    static let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}\u{200B}"))
    private static let numerals = "零〇一二两兩三四五六七八九十百千万萬壹贰貳叁參肆伍陆陸柒捌玖拾佰仟0-9０-９"
    private static let chapterPattern = try! NSRegularExpression(
        pattern: "^(第[ \\t　]*[\(numerals)]+[ \\t　]*[章节節卷回部篇话話集幕]|[卷部篇][ \\t　]*[\(numerals)]+|[上中下][卷部篇]|(?:chapter|volume)[ \\t]+[0-9ivxlcdm]+\\b)(.*)$",
        options: .caseInsensitive
    )
    private static let bareNumberPattern = try! NSRegularExpression(
        pattern: #"^([0-9０-９]{1,5})[.．、][ \t　]*(\S.*)$"#
    )
    private static let specialPattern = try! NSRegularExpression(
        pattern: "^(终章|終章|楔子|序章|序言|序幕|引子|前言|尾声|尾聲|后记|後記|结语|結語|附录|附錄|番外(?:篇|章|[ \\t　]*[\(numerals)]+)?)(.*)$"
    )
    private static let markdownHeading = try! NSRegularExpression(pattern: #"^#{1,6}[ \t]+(.+?)[ \t#]*$"#)
    private static let bodyPunctuation = CharacterSet(charactersIn: "。！？!?；;“”「」﹁﹂")
    private static let wrap = CharacterSet(charactersIn: "【】[]［］《》〈〉")
    private static let softLimit = 24_000

    static func read(_ input: String, markdown: Bool) throws -> BookDocument {
        try prepare(input, markdown: markdown).document
    }

    static func prepare(_ input: String, markdown: Bool, rule: ChapterRule = .automatic,
                        pattern: String = "", filterAds: Bool = false) throws -> TextImportPreview {
        var text = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if !markdown { text = text.trimmingCharacters(in: trim) }
        else if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        guard text.rangeOfCharacter(from: trim.inverted) != nil else { throw ImportError.empty }
        let removed = filterAds && !markdown ? try removeAdvertisementLines(from: &text) : 0
        let scan = try scanChapters(in: text, markdown: markdown, rule: rule, pattern: pattern)
        return TextImportPreview(document: BookDocument(text: text, chapters: scan.chapters,
                                                        markupSource: markdown || MarkdownSignals.detect(text as NSString)),
                                 scan: scan, removedAds: removed)
    }

    // Rebuilding a directory always scans the existing canonical text as-is.
    static func scanChapters(in text: String, markdown: Bool = false, rule: ChapterRule = .automatic,
                             pattern: String = "") throws -> ChapterScan {
        let source = text as NSString
        guard source.length > 0 else { throw ImportError.empty }
        let matcher = rule == .custom ? try CustomChapterRule(pattern) : nil
        var candidates: [Chapter] = []
        let paired = MarkdownSignals.closedBlocks(source)
        var report = ChapterReport()
        if rule != .none {
            let infer = !markdown && rule == .automatic
            var pending: [TXTDirectory.Hit] = []
            var cursor = 0, row = 0
            var contentsRow: Int?
            var protectedBlock = MarkdownSignals.BlockState()
            let protectedTXT = !markdown && rule == .automatic ? paired : []
            var protectedIndex = 0
            while cursor < source.length {
                try Task.checkCancellation()
                var end = 0, contentsEnd = 0
                source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd,
                                    for: NSRange(location: cursor, length: 0))
                while protectedIndex < protectedTXT.count, NSMaxRange(protectedTXT[protectedIndex]) <= cursor { protectedIndex += 1 }
                if protectedIndex < protectedTXT.count, NSLocationInRange(cursor,protectedTXT[protectedIndex]) { row += 1; cursor = end; continue }
                if markdown {
                    let head = source.substring(with: NSRange(location: cursor, length: min(contentsEnd - cursor, 1024)))
                    if protectedBlock.consume(head as NSString) { row += 1; cursor = end; continue }
                    // Lower Markdown levels stay inside the current section with their own heading style.
                    if markdown, head.hasPrefix("###") { row += 1; cursor = end; continue }
                }
                if contentsEnd - cursor > 160 { row += 1 }
                else if contentsEnd > cursor {
                    let line = source.substring(with: NSRange(location: cursor, length: contentsEnd - cursor))
                    if !line.trimmingCharacters(in: trim).isEmpty {
                        row += 1
                        if infer {
                            if contentsRow == nil, row <= 80, line.utf16.count <= 32,
                               TXTDirectory.isContentsLabel(line) { contentsRow = row }
                            if TXTDirectory.mayStart(line) {
                                if TXTDirectory.isPageLine(line) { report.contentsEntries += 1 }
                                else { pending += TXTDirectory.hits(line, start: cursor, end: end, row: row) }
                            }
                        } else {
                            let head: (String, String)?
                            if let matcher { head = try matcher.heading(line) }
                            else { head = heading(line, markdown: markdown, numberedOnly: rule == .numbered) }
                            if let head {
                                candidates.append(Chapter(start: cursor, bodyStart: end, number: head.0,
                                                          title: head.1, opensPage: true))
                            }
                        }
                        guard max(candidates.count, pending.count) <= 50_000 else { throw ImportError.tooManyChapters }
                    }
                }
                cursor = end
            }
            if infer { candidates = try TXTDirectory.resolve(pending, contentsRow: contentsRow, lastRow: row, report: &report) }
        }
        var headings: [Chapter] = []
        for (index, item) in candidates.enumerated() {
            try Task.checkCancellation()
            let next = index + 1 < candidates.count ? candidates[index + 1].start : source.length
            var chapter = item
            while chapter.bodyStart < next && isSpace(source.character(at: chapter.bodyStart)) {
                chapter.bodyStart += 1
            }
            if chapter.bodyStart < next || (isVolume(item.number) && index + 1 < candidates.count) {
                headings.append(chapter)
            } else {
                report.emptyHeadings += 1
            }
        }
        report.inspect(headings)
        if rule != .none, !markdown {
            for (i, item) in headings.enumerated() {
                let end = i + 1 < headings.count ? headings[i + 1].start : source.length
                if end - item.bodyStart > 48_000 { report.longBlocks += 1 }
            }
            if headings.isEmpty, source.length >= 8_000 { report.noHeadingsInLongText = true }
        }
        if let first = headings.first, first.start > 0 {
            headings.insert(Chapter(start: 0, bodyStart: 0, number: "", title: "引言", opensPage: false), at: 0)
        }
        if headings.isEmpty {
            headings = [Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)]
        }
        return ChapterScan(chapters: addContinuations(headings, in: source, structural: paired), report: report)
    }

    static func isVolume(_ number: String) -> Bool {
        guard let first = number.first, let last = number.last else { return false }
        return ("第上中下".contains(first) && "卷部篇".contains(last)) ||
            "卷部篇".contains(first) || ["volume", "book", "part"].contains(String(number.lowercased().prefix { !$0.isWhitespace }))
    }

    private static let adLine = try! NSRegularExpression(
        pattern: #"^(?:本(?:书|文)(?:由|来自)[^。！？]{0,48}(?:小说网|文学网|电子书站|[\w-]+\.(?:com|net|org|cn))[^。！？]{0,16}(?:整理|制作|提供|下载)(?:[。！!]|[ \t]*[（(](?:https?://|www\.)[^ ）)]+[）)])?|(?:更多(?:精彩)?(?:小说|好书)|最新章节|手机阅读)(?:请)?(?:访问|关注|搜索)[：: \t]*(?:https?://|www\.)[\w./?%&=~#:+-]+[。！!]?)$"#,
        options: .caseInsensitive
    )

    private static func removeAdvertisementLines(from text: inout String) throws -> Int {
        var count = 0
        var result = ""
        var keepFrom = 0
        let source = text as NSString
        var cursor = 0
        while cursor < source.length {
            try Task.checkCancellation()
            var end = 0
            var contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd,
                                for: NSRange(location: cursor, length: 0))
            if contentsEnd - cursor <= 128 {
                let line = source.substring(with: NSRange(location: cursor, length: contentsEnd - cursor))
                    .trimmingCharacters(in: trim)
                if match(adLine, line) != nil {
                    count += 1
                    result += source.substring(with: NSRange(location: keepFrom, length: cursor - keepFrom))
                    keepFrom = end
                }
            }
            cursor = end
        }
        if count > 0 {
            result += source.substring(from: keepFrom)
            text = result.trimmingCharacters(in: trim)
        }
        return count
    }

    static func addContinuations(_ chapters: [Chapter], in source: NSString, structural: [NSRange] = []) -> [Chapter] {
        var region = 0
        var result: [Chapter] = []
        for (index, chapter) in chapters.enumerated() {
            result.append(chapter)
            let end = index + 1 < chapters.count ? chapters[index + 1].start : source.length
            var start = chapter.bodyStart
            while end - start > softLimit + 2_000 {
                var boundary = start + softLimit
                let window = NSRange(location: boundary - 500, length: 1_000)
                let line = source.range(of: "\n", options: [.backwards], range: window)
                if line.location != NSNotFound { boundary = line.location + 1 }
                else {
                    let cluster = source.rangeOfComposedCharacterSequence(at: boundary)
                    boundary = cluster.location > start ? cluster.location : NSMaxRange(cluster)
                }
                while region < structural.count, NSMaxRange(structural[region]) <= boundary { region += 1 }
                // Do not bisect a closed formula or code block merely to create an artificial
                // chapter. Very large verbatim blocks still use capped continuation slices.
                if region < structural.count {
                    let block = structural[region]
                    if block.length <= 250_000, block.location < boundary, NSMaxRange(block) > boundary {
                        boundary = block.location > start ? block.location : min(end,NSMaxRange(block))
                    }
                }
                guard boundary > start, boundary < end else { break }
                result.append(Chapter(start: boundary, bodyStart: boundary, number: "",
                                      title: chapter.displayTitle + "（续）", opensPage: false))
                start = boundary
            }
        }
        return result
    }

    static func heading(_ input: String, markdown: Bool = false,
                        numberedOnly: Bool = false) -> (String, String)? {
        var line = input.trimmingCharacters(in: trim)
        guard !line.isEmpty else { return nil }
        var isMarkdown = false
        if markdown, let match = match(markdownHeading, line) {
            line = (line as NSString).substring(with: match.range(at: 1))
            isMarkdown = true
        }
        let brackets = trim.union(wrap)
        line = line.trimmingCharacters(in: brackets)
        let separators = brackets.union(CharacterSet(charactersIn: ":：.．、·—_-（(）)"))
        if let match = match(chapterPattern, line) {
            let source = line as NSString
            let number = source.substring(with: match.range(at: 1))
            let suffix = source.substring(with: match.range(at: 2))
            let title = suffix.trimmingCharacters(in: separators)
            if isMarkdown || (plausible(title) && (!numberedOnly || separated(suffix, by: separators))
                && !isReference(suffix, separators: separators)) {
                return (number, title)
            }
        }
        if !numberedOnly, let match = match(specialPattern, line) {
            let source = line as NSString
            let number = source.substring(with: match.range(at: 1))
            let suffix = source.substring(with: match.range(at: 2))
            let title = suffix.trimmingCharacters(in: separators)
            if plausible(title), separated(suffix, by: separators) ||
                (number.hasPrefix("番外") && !isReference(suffix, separators: separators)) {
                return (number, title)
            }
        }
        if !numberedOnly, let match = match(bareNumberPattern, line) {
            let source = line as NSString
            let number = source.substring(with: match.range(at: 1))
            let title = source.substring(with: match.range(at: 2)).trimmingCharacters(in: brackets)
            if plausible(title), title.first?.isNumber != true { return (number, title) }
        }
        return isMarkdown ? ("", line) : nil
    }

    private static func separated(_ suffix: String, by separators: CharacterSet) -> Bool {
        suffix.unicodeScalars.first.map(separators.contains) ?? true
    }

    private static func isReference(_ suffix: String, separators: CharacterSet) -> Bool {
        guard !separated(suffix, by: separators) else { return false }
        return ["的", "中提到", "中写", "中寫", "里说", "裡說", "是", "讲了", "講了", "写到", "寫到",
                "，", ",", "。", "！", "？", "；"].contains {
            suffix.hasPrefix($0)
        }
    }

    private static func plausible(_ title: String) -> Bool {
        let sentenceLike = title.hasSuffix("。") || title.contains("。") ||
            title.rangeOfCharacter(from: bodyPunctuation) != nil
        return title.count <= 50 && !title.contains("\t") && !title.contains("。") &&
            (!sentenceLike || (title.count <= 26 && title.dropLast().rangeOfCharacter(from: bodyPunctuation) == nil))
    }

    private static func match(_ regex: NSRegularExpression, _ value: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length))
    }

    private static func isSpace(_ value: unichar) -> Bool {
        [10, 13, 32, 9, 0x3000].contains(value)
    }
}
