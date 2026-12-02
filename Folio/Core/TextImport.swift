import Foundation
import CoreFoundation
import CryptoKit

enum BookLoader {
    static let fileLimit = 80 * 1_024 * 1_024

    static func load(_ url: URL) throws -> ImportedBook {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let ext = url.pathExtension.lowercased()
        guard let format = BookFormat(rawValue: ext == "markdown" ? "md" : ext) else {
            throw ImportError.unsupported
        }
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > fileLimit {
            throw ImportError.tooLarge
        }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard data.count <= fileLimit else { throw ImportError.tooLarge }
        var title = url.deletingPathExtension().lastPathComponent
        var author = ""
        let document: BookDocument
        switch format {
        case .epub:
            let publication = try EPUB.read(data)
            document = publication.document
            if !publication.title.isEmpty { title = publication.title }
            author = publication.author
        case .txt, .md:
            document = try TextImport.read(TextImport.decode(data), markdown: format == .md)
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let book = Book(id: digest, title: title, author: author, format: format,
                        length: (document.text as NSString).length)
        return ImportedBook(book: book, document: document)
    }
}

enum TextImport {
    private static let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}\u{200B}"))
    private static let chapterPattern = try! NSRegularExpression(
        pattern: #"^(第[ \t　]*[零〇一二两三四五六七八九十百千万壹贰叁肆伍陆柒捌玖拾佰仟0-9０-９]+[ \t　]*[章节卷回部篇话集幕]|卷[ \t　]*[零〇一二两三四五六七八九十百千万0-9０-９]+|chapter[ \t]+[0-9ivxlcdm]+\b)[ \t　:：.、·—_-]*(.*)$"#,
        options: .caseInsensitive
    )
    private static let specialPattern = try! NSRegularExpression(
        pattern: #"^(楔子|序章|序言|序幕|引子|前言|终章|尾声|后记|番外(?:篇|章)?)(?:[ \t　:：.、·—_（(【\[-]*)(.{0,40})$"#
    )
    private static let markdownHeading = try! NSRegularExpression(pattern: #"^#{1,6}[ \t]+(.+?)[ \t#]*$"#)
    private static let separator = try! NSRegularExpression(pattern: #"^[ \t]*(?:-{3,}|\*{3,}|_{3,})[ \t]*$"#)
    private static let listMarker = try! NSRegularExpression(pattern: #"^(?:[ \t]*>[ \t]?|[ \t]*[-+*][ \t]+)"#)
    private static let markdownLink = try! NSRegularExpression(pattern: #"!?(?:\[([^\]\n]+)\])\([^\n)]*\)"#)
    private static let markdownInline = try! NSRegularExpression(pattern: #"(\*\*|__|\*|_|\x60)([^\n]+?)\1"#)
    private static let bodyPunctuation = CharacterSet(charactersIn: "。！？!?；;“”「」﹁﹂")
    private static let wrap = CharacterSet(charactersIn: "【】[]［］《》〈〉")
    private static let softLimit = 24_000

    static func decode(_ data: Data) throws -> String {
        if data.starts(with: [0xFF, 0xFE]), let value = String(data: data, encoding: .utf16LittleEndian) { return value }
        if data.starts(with: [0xFE, 0xFF]), let value = String(data: data, encoding: .utf16BigEndian) { return value }
        let prefix = Array(data.prefix(256))
        if prefix.count >= 8 {
            let oddZeroes = prefix.indices.filter { $0 % 2 == 1 && prefix[$0] == 0 }.count
            let evenZeroes = prefix.indices.filter { $0 % 2 == 0 && prefix[$0] == 0 }.count
            if oddZeroes > prefix.count / 5 && evenZeroes == 0,
               let value = String(data: data, encoding: .utf16LittleEndian) { return value }
            if evenZeroes > prefix.count / 5 && oddZeroes == 0,
               let value = String(data: data, encoding: .utf16BigEndian) { return value }
        }
        if let value = String(data: data, encoding: .utf8), !value.contains("\0") { return value }
        let supported = [CFStringEncodings.GB_18030_2000, .big5]
        let candidates = supported.compactMap { encoding in
            String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))))
        }.filter { !$0.contains("\0") && !$0.contains("\u{FFFD}") }
        func score(_ value: String) -> Int {
            let common: Set<Character> = Set("的一是了我不人在有他这中大来上个到说着也为就和你们得是她下之而天什对还以里地从第章节进开书的這個說著們為來時國讀書進開東")
            return value.prefix(4096).reduce(0) { $0 + (common.contains($1) ? 1 : 0) }
        }
        if let value = candidates.max(by: { score($0) < score($1) }) { return value }
        throw ImportError.encoding
    }

    static func read(_ input: String, markdown: Bool) throws -> BookDocument {
        var text = input.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: trim)
        if markdown { text = cleanMarkdown(text) }
        let source = text as NSString
        guard source.length > 0 else { throw ImportError.empty }
        var candidates: [Chapter] = []
        var cursor = 0
        while cursor < source.length {
            var end = 0
            var contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd,
                                for: NSRange(location: cursor, length: 0))
            if contentsEnd - cursor <= 100 {
                let line = source.substring(with: NSRange(location: cursor, length: contentsEnd - cursor))
                if let head = heading(line, markdown: markdown) {
                    candidates.append(Chapter(start: cursor, bodyStart: end, number: head.0,
                                              title: head.1, opensPage: true))
                }
            }
            cursor = end
        }
        // A compact run of consecutive headers usually comes from an exported table of contents.
        var headings: [Chapter] = []
        for (index, item) in candidates.enumerated() {
            let next = index + 1 < candidates.count ? candidates[index + 1].start : source.length
            let body = source.substring(with: NSRange(location: item.bodyStart, length: next - item.bodyStart))
            if !body.trimmingCharacters(in: trim).isEmpty ||
                (item.number.hasSuffix("卷") || item.number.hasPrefix("卷")) {
                var kept = item
                while kept.bodyStart < next && isSpace(source.character(at: kept.bodyStart)) {
                    kept.bodyStart += 1
                }
                headings.append(kept)
            }
        }
        if let first = headings.first, first.start > 0 {
            headings.insert(Chapter(start: 0, bodyStart: 0, number: "", title: "引言", opensPage: false), at: 0)
        }
        if headings.isEmpty { headings = [Chapter(start: 0, bodyStart: 0, number: "", title: "正文", opensPage: false)] }
        return BookDocument(text: text, chapters: addContinuations(headings, in: source))
    }

    static func addContinuations(_ chapters: [Chapter], in source: NSString) -> [Chapter] {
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
                else { boundary = source.rangeOfComposedCharacterSequence(at: boundary).location }
                result.append(Chapter(start: boundary, bodyStart: boundary, number: "",
                                      title: chapter.displayTitle + "（续）", opensPage: false))
                start = boundary
            }
        }
        return result
    }

    static func heading(_ input: String, markdown: Bool = false) -> (String, String)? {
        var line = input.trimmingCharacters(in: trim)
        guard !line.isEmpty else { return nil }
        var isMarkdown = false
        if markdown, let match = match(markdownHeading, line) {
            line = (line as NSString).substring(with: match.range(at: 1))
            isMarkdown = true
        }
        line = line.trimmingCharacters(in: wrap).trimmingCharacters(in: trim)
        if let match = match(chapterPattern, line) {
            let source = line as NSString
            let number = source.substring(with: match.range(at: 1))
            let title = source.substring(with: match.range(at: 2)).trimmingCharacters(in: trim.union(wrap))
            if isMarkdown || (title.count <= 50 && !title.contains("\t") &&
                !title.hasSuffix("。") && (title.rangeOfCharacter(from: bodyPunctuation) == nil ||
                                           (title.count <= 28 && number.count + title.count <= 34))) {
                return (number, title)
            }
        }
        if let match = match(specialPattern, line) {
            let source = line as NSString
            let number = source.substring(with: match.range(at: 1))
            let title = source.substring(with: match.range(at: 2)).trimmingCharacters(in: trim.union(wrap))
            if title.rangeOfCharacter(from: bodyPunctuation) == nil,
               title.isEmpty || line.dropFirst(number.count).first?.isLetter != true || number.hasPrefix("番外") {
                return (number, title)
            }
        }
        return isMarkdown ? ("", line) : nil
    }

    private static func match(_ regex: NSRegularExpression, _ value: String) -> NSTextCheckingResult? {
        regex.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length))
    }

    private static func cleanMarkdown(_ value: String) -> String {
        func replacing(_ expression: NSRegularExpression, in value: String, with template: String) -> String {
            expression.stringByReplacingMatches(in: value, range: NSRange(location: 0, length: (value as NSString).length),
                                                withTemplate: template)
        }
        var fenced = false
        var output: [String] = []
        for raw in value.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fenced.toggle()
                output.append("")
            } else if fenced {
                output.append(raw.hasPrefix("#") ? "　" + raw : raw)
            } else if match(separator, raw) != nil {
                output.append("")
            } else {
                let withoutMarkers = replacing(listMarker, in: raw, with: "")
                let links = replacing(markdownLink, in: withoutMarkers, with: "$1")
                output.append(replacing(markdownInline, in: links, with: "$2"))
            }
        }
        return output.joined(separator: "\n").trimmingCharacters(in: trim)
    }

    private static func isSpace(_ value: unichar) -> Bool {
        [10, 13, 32, 9, 0x3000].contains(value)
    }
}
