import SwiftUI
import UIKit

struct PageGeometry: Hashable, Sendable {
    var width: CGFloat
    var height: CGFloat
    var topInset: CGFloat
    var bottomInset: CGFloat
    var settings: ReadingSettings
    var footerSpace: CGFloat = 37
    var editorialFaces = EditorialFaces()
    /// Rendering metrics used by the redesigned reader, not by the canonical text/offset mapper.
    var folioChrome = false

    var leftMargin: CGFloat { min(settings.leftMargin, width / 5) }
    var rightMargin: CGFloat { min(settings.rightMargin, width / 5) }
    var bodyWidth: CGFloat { max(1, width - leftMargin - rightMargin) }
    var fullHeight: CGFloat { height + topInset + bottomInset }
    var headerTop: CGFloat {
        guard folioChrome else { return height < 440 ? 8 : max(36, min(95, fullHeight * 0.133 - topInset)) }
        return height < 440 ? 12 : max(68, 133 - topInset)
    }
    var runningHeaderTop: CGFloat { height < 440 ? 6 : (folioChrome ? max(0, 63 - topInset) : 16) }
    var normalBodyTop: CGFloat {
        let leading: CGFloat = folioChrome && height >= 440 ? 124 : 82
        return max(54, leading - topInset) + (settings.topPadding ?? 0)
    }
    var bodyBottom: CGFloat { max(normalBodyTop + font.lineHeight + 8, height - footerSpace - (settings.bottomPadding ?? 0)) }
    // Keep the installed display face as an explicit user override. Without one,
    // chapter labels and titles use the same two faces for measuring and rendering.
    var numberFont: UIFont {
        if folioChrome && !editorialFaces.hasDisplay { return FolioTypeface.chapterNumber(size: 15) }
        return editorialFaces.font(.display, size: folioChrome ? 15 : 26)
    }
    var titleFont: UIFont {
        if folioChrome && !editorialFaces.hasDisplay {
            return FolioTypeface.readingSerif(size: 32, weight: 900)
        }
        return editorialFaces.font(.display, size: 32)
    }
    var runningTitleFont: UIFont { editorialFaces.font(.runningTitle, size: folioChrome ? 13 : 14) }
    var font: UIFont { settings.font(size: settings.size) }

    struct Opening {
        var headerY: CGFloat
        var gap: CGFloat
        var titleLines: Int
        var bodyY: CGFloat
    }

    func opening(for chapter: Chapter, short: Bool = false, titleOnly: Bool = false) -> Opening {
        guard chapter.opensPage else {
            return Opening(headerY: runningHeaderTop, gap: 0, titleLines: 1, bodyY: normalBodyTop)
        }
        let hasNumber = !chapter.number.isEmpty
        let title = chapter.openingTitle
        guard hasNumber || !title.isEmpty else {
            return Opening(headerY: headerTop, gap: 0, titleLines: 1, bodyY: normalBodyTop)
        }
        let gap: CGFloat = hasNumber && !title.isEmpty ? (height < 500 ? 6 : (folioChrome ? 23 : 13)) : 0
        let numberHeight = hasNumber ? ceil(numberFont.lineHeight) : 0
        let line = ceil(titleFont.lineHeight)
        let spacing = ReaderChapterTypography.titleLineSpacing
        let clearance: CGFloat = height < 440 ? 9 : (folioChrome ? 43 : 19)
        let bodyReserve = min(max(font.lineHeight * 2 + settings.lineSpacing + 4, 45),
                              max(font.lineHeight + 4, bodyBottom * 0.42))
        let limit = max(1, min(4, Int((bodyBottom - bodyReserve - headerTop - clearance
                                      - numberHeight - gap + spacing) / (line + spacing))))
        let titleMax = line * CGFloat(limit) + spacing * CGFloat(limit - 1)
        let titleHeight: CGFloat = title.isEmpty ? 0 : min(titleMax, max(line, ceil(
            (String(title.prefix(512)) as NSString).boundingRect(
                with: CGSize(width: bodyWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: titleFont, .paragraphStyle: ReaderChapterTypography.titleParagraph], context: nil).height) + 4))
        let headerHeight = numberHeight + gap + titleHeight
        let y = titleOnly ? max(headerTop, (bodyBottom - headerHeight) * 0.40) : headerTop
        let floor = y + headerHeight + clearance
        let midpoint = fullHeight * (folioChrome ? 0.339 : 0.5) - topInset - (font.lineHeight - font.ascender) / 2 + (settings.topPadding ?? 0)
        let ideal = short || height < 440 ? floor + (settings.topPadding ?? 0) : midpoint
        return Opening(headerY: y, gap: gap, titleLines: limit,
                       bodyY: min(bodyBottom - font.lineHeight - 4, max(normalBodyTop, ideal, floor)))
    }

    func bodyTop(for chapter: Chapter, opening: Bool) -> CGFloat {
        opening ? self.opening(for: chapter).bodyY : normalBodyTop
    }

    func style(continuing: Bool = false) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = settings.lineSpacing
        style.paragraphSpacing = settings.paragraphSpacing
        style.firstLineHeadIndent = continuing ? 0 : settings.indent.count * settings.size
        style.alignment = settings.justifyText == false ? .natural : .justified
        style.lineBreakMode = .byWordWrapping
        style.lineBreakStrategy = .standard
        return style
    }

    var attributes: [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: style()]
        if let tracking = settings.tracking, tracking != 0 { attributes[.kern] = tracking }
        return attributes
    }
}

/// Chapter display typography is independent from every body-text setting, including imported faces.
enum ReaderChapterTypography {
    static let titleLineSpacing: CGFloat = 5

    static var titleParagraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = titleLineSpacing
        style.lineBreakMode = .byWordWrapping
        return style
    }

}

// The source is an immutable NSString bridged from the canonical book text.
struct PaginationInput: @unchecked Sendable {
    let chapter: Chapter
    let source: NSString
    let range: NSRange
    let isContinuation: Bool
    let isPreview: Bool

    init(chapter original: Chapter, bodyRange: NSRange, source: NSString, previewAt offset: Int? = nil) {
        var chapter = original
        let range: NSRange
        if let offset, bodyRange.length > 0, offset > bodyRange.location {
            let anchor = min(offset, NSMaxRange(bodyRange) - 1)
            let start = source.rangeOfComposedCharacterSequence(at: anchor).location
            range = NSRange(location: start, length: NSMaxRange(bodyRange) - start)
            chapter.opensPage = false
        } else {
            range = bodyRange
        }
        self.chapter = chapter
        self.source = source
        self.range = range
        isPreview = offset != nil
        isContinuation = range.location > 0 && range.length > 0 &&
            (range.location > bodyRange.location || !chapter.opensPage) &&
            !followsLineBreak(in: source, at: range.location)
    }
}

private struct PageSourceMap: Sendable {
    struct Gap: Sendable {
        let start: Int
        let end: Int
        let displayOffset: Int
    }

    let gaps: [Gap]

    init(text: NSString, compact: Bool) throws {
        guard compact else { gaps = []; return }
        var gaps: [Gap] = []
        var cursor = 0
        var previous: NSRange?
        var blank: NSRange?
        while cursor < text.length {
            try Task.checkCancellation()
            var end = 0
            var contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
            let line = NSRange(location: cursor, length: contentsEnd - cursor)
            let visible = text.rangeOfCharacter(from: CharacterSet.whitespaces.inverted, range: line)
            if visible.location == NSNotFound {
                if previous != nil, blank == nil { blank = NSRange(location: cursor, length: end - cursor) }
                else { previous = nil }
            } else {
                if let previous, let blank,
                   text.rangeOfCharacter(from: .alphanumerics, range: previous).location != NSNotFound,
                   text.rangeOfCharacter(from: .alphanumerics, range: line).location != NSNotFound {
                    let omitted = gaps.last.map { $0.end - $0.displayOffset } ?? 0
                    gaps.append(Gap(start: blank.location, end: NSMaxRange(blank), displayOffset: blank.location - omitted))
                }
                previous = line
                blank = nil
            }
            cursor = end
        }
        self.gaps = gaps
    }

    func projected(_ text: NSString) throws -> String {
        guard !gaps.isEmpty else { return text as String }
        var output = ""
        var start = 0
        for gap in gaps {
            try Task.checkCancellation()
            output += text.substring(with: NSRange(location: start, length: gap.start - start))
            start = gap.end
        }
        output += text.substring(from: start)
        return output
    }

    func sourceOffset(_ display: Int, afterGap: Bool = true) -> Int {
        let index = lastGap { $0.displayOffset < display || (afterGap && $0.displayOffset == display) }
        guard let index else { return display }
        let gap = gaps[index]
        return display + gap.end - gap.displayOffset
    }

    func displayOffset(_ source: Int) -> Int {
        guard let index = lastGap(where: { $0.start <= source }) else { return source }
        let gap = gaps[index]
        return gap.displayOffset + max(0, source - gap.end)
    }

    private func lastGap(where precedes: (Gap) -> Bool) -> Int? {
        var low = 0
        var high = gaps.count
        while low < high {
            let middle = (low + high) / 2
            if precedes(gaps[middle]) { low = middle + 1 }
            else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }

    var estimatedBytes: Int { gaps.count * MemoryLayout<Gap>.stride }
}

// All stored text and attributes are immutable. Each calculation owns its TextKit stack.
struct Pagination: @unchecked Sendable {
    enum Goal: Sendable {
        case complete
        case offset(Int)
        case page(Int)
    }

    let id: UUID
    let chapter: Chapter
    let sourceStart: Int
    let text: NSAttributedString
    private var measuredPages: [NSRange] = []
    private(set) var pages: ArraySlice<NSRange> = []
    let geometry: PageGeometry
    let opening: PageGeometry.Opening
    var openingTop: CGFloat { opening.bodyY }
    let normalTop: CGFloat
    let bottom: CGFloat
    private let plainText: NSString
    private let sourceMap: PageSourceMap
    private static let tailReserve = 2

    var isComplete: Bool { pages.count == measuredPages.count }
    var estimatedBytes: Int { text.length * 4 + measuredPages.count * 16 + sourceMap.estimatedBytes }

    init(chapter: Chapter, bodyRange: NSRange, source: NSString, geometry: PageGeometry,
         previewAt offset: Int? = nil) throws {
        try self.init(input: PaginationInput(chapter: chapter, bodyRange: bodyRange, source: source,
                                             previewAt: offset), geometry: geometry)
    }

    init(input: PaginationInput, geometry: PageGeometry, goal: Goal = .complete) throws {
        try Task.checkCancellation()
        var range = input.range
        // A preview needs only the first page. Start with a small window and grow it if it all fits.
        if input.isPreview, range.length > 2_048 {
            range.length = NSMaxRange(input.source.rangeOfComposedCharacterSequence(at: range.location + 2_047)) - range.location
        }
        while true {
            let layout = try Pagination(input: input, range: range, geometry: geometry, goal: goal)
            if !input.isPreview || NSMaxRange(range) == NSMaxRange(input.range) ||
                NSMaxRange(layout.pages[0]) < layout.text.length {
                self = layout
                return
            }
            let end = min(NSMaxRange(input.range), range.location + range.length * 2)
            range.length = NSMaxRange(input.source.rangeOfComposedCharacterSequence(at: end - 1)) - range.location
        }
    }

    private init(input: PaginationInput, range: NSRange, geometry: PageGeometry, goal: Goal) throws {
        try Task.checkCancellation()
        id = UUID()
        let trace = ReadingTrace.signposter.beginInterval("Pagination", "\(input.isPreview ? "preview" : "chapter", privacy: .public), \(range.length) UTF-16 units")
        defer { ReadingTrace.signposter.endInterval("Pagination", trace) }
        chapter = input.chapter
        sourceStart = input.range.location
        self.geometry = geometry
        opening = geometry.opening(for: input.chapter, short: input.range.length <= 80, titleOnly: input.range.length == 0)
        normalTop = geometry.normalBodyTop
        bottom = geometry.bodyBottom
        let original = input.source.substring(with: range) as NSString
        let sourceMap = try PageSourceMap(text: original, compact: geometry.settings.compactBlankLines == true)
        self.sourceMap = sourceMap
        let body = try sourceMap.projected(original)
        let string = body as NSString
        plainText = string
        let text = NSMutableAttributedString(string: body, attributes: geometry.attributes)
        let isContinuation = input.isContinuation
        let indentFont = UIFont.systemFont(ofSize: 0.1)
        // Hide indentation already present in imported prose while retaining its character offsets.
        var cursor = 0
        while cursor < string.length {
            try Task.checkCancellation()
            var lineEnd = 0
            var contentsEnd = 0
            string.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
            var end = cursor
            while end < contentsEnd && [32, 9, 0x3000].contains(string.character(at: end)) {
                if end.isMultiple(of: 1_024) { try Task.checkCancellation() }
                end += 1
            }
            if end > cursor, end < contentsEnd, cursor > 0 || !isContinuation {
                let leading = NSRange(location: cursor, length: end - cursor)
                text.addAttribute(.font, value: indentFont, range: leading)
                text.removeAttribute(.kern, range: leading)
            }
            cursor = lineEnd
        }
        if isContinuation {
            var firstEnd = 0
            string.getLineStart(nil, end: &firstEnd, contentsEnd: nil, for: NSRange(location: 0, length: 0))
            text.addAttribute(.paragraphStyle, value: geometry.style(continuing: true),
                              range: NSRange(location: 0, length: firstEnd))
        }
        // Apply only real EPUB captions; never guess an illustration from prose that starts with “图”.
        for caption in chapter.captionRanges ?? [] {
            try Task.checkCancellation()
            guard caption.location >= 0, caption.location <= input.source.length, caption.length > 0,
                  caption.length <= input.source.length - caption.location else { continue }
            let intersection = NSIntersectionRange(range, caption)
            guard intersection.length > 0 else { continue }
            let start = sourceMap.displayOffset(intersection.location - range.location)
            let end = sourceMap.displayOffset(NSMaxRange(intersection) - range.location)
            guard end > start else { continue }
            let style = geometry.style(continuing: true).mutableCopy() as! NSMutableParagraphStyle
            style.alignment = .natural
            style.paragraphSpacingBefore = 3
            style.lineSpacing = min(geometry.settings.lineSpacing, 6)
            let font = geometry.settings.font(size: max(14, geometry.settings.size * 0.88))
            text.addAttributes([.font: font, .paragraphStyle: style], range: NSRange(location: start, length: end - start))
        }
        self.text = NSAttributedString(attributedString: text)
        let ranges = try pageRanges(through: goal, startingWith: [], preview: input.isPreview)
        measuredPages = ranges
        pages = Self.readablePages(ranges, textLength: text.length, preview: input.isPreview)
    }

    private init(extending base: Pagination, through goal: Goal) throws {
        id = base.id
        chapter = base.chapter
        sourceStart = base.sourceStart
        text = base.text
        plainText = base.plainText
        sourceMap = base.sourceMap
        geometry = base.geometry
        opening = base.opening
        normalTop = base.normalTop
        bottom = base.bottom
        let ranges = try base.pageRanges(through: goal, startingWith: base.measuredPages, preview: false)
        measuredPages = ranges
        pages = Self.readablePages(ranges, textLength: text.length, preview: false)
    }

    func extended(through goal: Goal) throws -> Pagination {
        if covers(goal) { return self }
        return try Pagination(extending: self, through: goal)
    }

    func covers(_ goal: Goal) -> Bool {
        if isComplete { return true }
        switch goal {
        case .complete: return false
        case .offset(let offset):
            return sourceMap.displayOffset(max(0, offset - sourceStart)) < NSMaxRange(pages[pages.count - 1])
        case .page(let index): return pages.indices.contains(index)
        }
    }

    private static func readablePages(_ ranges: [NSRange], textLength: Int, preview: Bool) -> ArraySlice<NSRange> {
        if preview || ranges.last.map(NSMaxRange) == textLength { return ranges[...] }
        // Keep the two potential tail pages private until it is safe to publish their boundaries.
        return ranges.dropLast(tailReserve)
    }

    private func pageRanges(through goal: Goal, startingWith previous: [NSRange], preview: Bool) throws -> [NSRange] {
        guard text.length > 0 else {
            return [NSRange(location: 0, length: 0)]
        }
        let string = plainText
        let measuringPage = PageMeasurer(width: geometry.bodyWidth)
        var ranges = previous
        var covered = ranges.last.map(NSMaxRange) ?? 0
        let targetDisplay: Int?
        switch goal {
        case .offset(let offset):
            targetDisplay = min(text.length - 1, sourceMap.displayOffset(max(0, offset - sourceStart)))
        default: targetDisplay = nil
        }
        while covered < text.length {
            try Task.checkCancellation()
            let height = bottom - (ranges.isEmpty ? openingTop : normalTop)
            let minimum = string.rangeOfComposedCharacterSequence(at: covered).length
            var length = min(text.length - covered, 1_024)
            length = NSMaxRange(string.rangeOfComposedCharacterSequence(at: covered + length - 1)) - covered
            while true {
                try Task.checkCancellation()
                let probe = NSRange(location: covered, length: length)
                let content = Self.slice(text, source: string, in: probe, geometry: geometry)
                let fits = measuringPage.visibleEnd(of: content, height: height)
                if fits < length {
                    // Check the exact slice again, since ending a paragraph at a page break can move its last line.
                    length = max(fits, minimum)
                    while length > minimum {
                        try Task.checkCancellation()
                        let page = Self.slice(text, source: string, in: NSRange(location: covered, length: length),
                                              geometry: geometry)
                        let visible = measuringPage.visibleEnd(of: page, height: height)
                        guard visible < length else { break }
                        length = max(visible, minimum)
                    }
                    break
                }
                if covered + length == text.length { break }
                length = min(text.length - covered, length * 2)
                length = NSMaxRange(string.rangeOfComposedCharacterSequence(at: covered + length - 1)) - covered
            }
            // TextKit lays out each page independently. Recheck the seam in the *full* source so
            // the next page cannot begin with an orphan closing mark or half a short Latin token.
            while covered + length < text.length, length > minimum {
                let edge = ReaderLineBreak.seam(in: string, start: covered, proposed: covered + length)
                guard edge < covered + length else { break }
                length = max(minimum, edge - covered)
                let page = Self.slice(text, source: string, in: NSRange(location: covered, length: length), geometry: geometry)
                length = max(minimum, min(length, measuringPage.visibleEnd(of: page, height: height)))
            }
            ranges.append(NSRange(location: covered, length: length))
            covered += length
            if preview { break }
            let readyCount = ranges.count - Self.tailReserve
            // Prepare a few nearby pages along with the target to keep repeated turns responsive.
            if readyCount >= 4 {
                switch goal {
                case .offset where targetDisplay.map({ NSMaxRange(ranges[readyCount - 4]) > $0 }) == true:
                    if covered < text.length { return ranges }
                case .page(let index) where readyCount > index + 3:
                    if covered < text.length { return ranges }
                default: break
                }
            }
        }
        if !preview, ranges.count > 1 {
            // Give a final page with a single line one more line if both pages still fit.
            let lastIndex = ranges.count - 1
            let last = ranges[lastIndex]
            let previous = ranges[lastIndex - 1]
            let pageHeight = bottom - normalTop
            let lastPage = Self.slice(text, source: string, in: last, geometry: geometry)
            if measuringPage.lineEnds(of: lastPage, height: pageHeight).count == 1 {
                let precedingHeight = lastIndex == 1 ? bottom - openingTop : pageHeight
                let precedingPage = Self.slice(text, source: string, in: previous, geometry: geometry)
                let lines = measuringPage.lineEnds(of: precedingPage, height: precedingHeight)
                if lines.count > 2 {
                    let split = lines[lines.count - 2]
                    let head = NSRange(location: previous.location, length: split)
                    let tail = NSRange(location: NSMaxRange(head), length: text.length - NSMaxRange(head))
                    let tailPage = Self.slice(text, source: string, in: tail, geometry: geometry)
                    let tailLines = measuringPage.lineEnds(of: tailPage, height: pageHeight)
                    if ReaderLineBreak.seam(in: string, start: previous.location, proposed: NSMaxRange(head)) == NSMaxRange(head),
                       tailLines.count > 1, tailLines.last == tail.length,
                       measuringPage.lineEnds(of: Self.slice(text, source: string, in: head, geometry: geometry),
                                              height: precedingHeight).last == head.length {
                        ranges[lastIndex - 1] = head
                        ranges[lastIndex] = tail
                    }
                }
            }
        }
        try Task.checkCancellation()
        return ranges
    }

    static func prepare(input: PaginationInput, geometry: PageGeometry, priority: TaskPriority) async -> Pagination? {
        let work = Task.detached(priority: priority) { try? Pagination(input: input, geometry: geometry) }
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }

    func page(containing offset: Int) -> Int {
        let local = sourceMap.displayOffset(max(0, offset - sourceStart))
        var low = 0
        var high = pages.count
        while low < high {
            let middle = (low + high) / 2
            if pages[middle].location <= local { low = middle + 1 }
            else { high = middle }
        }
        return max(0, low - 1)
    }

    func absoluteStart(of page: Int) -> Int {
        page == 0 ? chapter.start : sourceRange(of: page).location
    }

    func sourceRange(of page: Int) -> NSRange {
        let range = pages[page]
        let start = sourceMap.sourceOffset(range.location)
        return NSRange(location: sourceStart + start, length: sourceMap.sourceOffset(NSMaxRange(range)) - start)
    }

    func sourceSelection(on page: Int, range: NSRange) -> NSRange {
        let start = pages[page].location + range.location
        let first = sourceMap.sourceOffset(start)
        let end = sourceMap.sourceOffset(start + range.length, afterGap: false)
        return NSRange(location: sourceStart + first, length: max(0, end - first))
    }

    func attributedPage(_ index: Int, marks: [ReadingMark], paper: ReadingSettings.Paper = .white,
                        searchMatch: NSRange? = nil, selectedRange: NSRange? = nil, increasedContrast: Bool = false) -> NSAttributedString {
        let range = pages[index]
        let result = Self.slice(text, source: plainText, in: range, geometry: geometry)
        result.addAttribute(.foregroundColor, value: paper.ink, range: NSRange(location: 0, length: result.length))
        for mark in marks where mark.kind != .bookmark {
            if let local = overlap(of: mark.offset, end: mark.endOffset, with: range) {
                result.addAttribute(.backgroundColor, value: paper.selection, range: local)
                if increasedContrast && mark.kind == .highlight {
                    result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.union(.patternDot).rawValue, range: local)
                }
                if mark.kind == .note {
                    result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: local)
                }
            }
        }
        if let searchMatch, let local = overlap(of: searchMatch.location, end: NSMaxRange(searchMatch), with: range) {
            result.addAttribute(.backgroundColor, value: geometry.folioChrome ? ReaderOverlayPalette.search(on: paper) : paper.searchHighlight, range: local)
            if increasedContrast { result.addAttribute(.underlineStyle, value: NSUnderlineStyle.double.rawValue, range: local) }
        }
        if let selectedRange, let local = overlap(of: selectedRange.location, end: NSMaxRange(selectedRange), with: range) {
            result.addAttribute(.backgroundColor, value: geometry.folioChrome ? ReaderOverlayPalette.selection(on: paper) : paper.ink.withAlphaComponent(0.28), range: local)
        }
        return result
    }

    func displaySelection(on page: Int, sourceRange: NSRange) -> NSRange? {
        overlap(of: sourceRange.location, end: NSMaxRange(sourceRange), with: pages[page])
    }

    private func overlap(of offset: Int, end: Int, with page: NSRange) -> NSRange? {
        let start = sourceMap.displayOffset(max(offset, sourceStart) - sourceStart)
        let end = sourceMap.displayOffset(max(end, sourceStart) - sourceStart)
        let intersection = NSIntersectionRange(page, NSRange(location: start, length: max(0, end - start)))
        guard intersection.length > 0 else { return nil }
        return NSRange(location: intersection.location - page.location, length: intersection.length)
    }

    private static func slice(_ text: NSAttributedString, source: NSString, in range: NSRange,
                              geometry: PageGeometry) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        if range.location > 0, range.length > 0, !followsLineBreak(in: source, at: range.location) {
            var firstEnd = 0
            (result.string as NSString).getLineStart(nil, end: &firstEnd, contentsEnd: nil, for: NSRange(location: 0, length: 0))
            let inherited = result.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            let continuation = (inherited ?? geometry.style()).mutableCopy() as! NSMutableParagraphStyle
            continuation.firstLineHeadIndent = 0
            continuation.paragraphSpacingBefore = 0
            result.addAttribute(.paragraphStyle, value: continuation, range: NSRange(location: 0, length: firstEnd))
        }
        return result
    }
}

enum ReaderLineBreak {
    private static let closing = Set("，。；：、？！）》】」』”’…".utf16)
    private static let opening = Set("（《【「『“‘".utf16)

    private static func partOfToken(_ c: unichar) -> Bool {
        (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || [45, 46, 47, 58, 95].contains(c)
    }

    static func seam(in source: NSString, start: Int, proposed: Int) -> Int {
        guard proposed > start, proposed < source.length else { return proposed }
        var edge = proposed
        while edge > start, closing.contains(source.character(at: edge)) || opening.contains(source.character(at: edge - 1)) {
            let previous = source.rangeOfComposedCharacterSequence(at: edge - 1).location
            if previous <= start || followsLineBreak(in: source, at: edge) { break }
            edge = previous
        }
        if edge > start, partOfToken(source.character(at: edge - 1)), partOfToken(source.character(at: edge)) {
            var lo = edge, hi = edge
            while lo > start, edge - lo < 13, partOfToken(source.character(at: lo - 1)) { lo -= 1 }
            while hi < source.length, hi - lo <= 12, partOfToken(source.character(at: hi)) { hi += 1 }
            if lo > start, hi - lo <= 12 { edge = lo }
        }
        return edge
    }
}

private func followsLineBreak(in source: NSString, at offset: Int) -> Bool {
    switch source.character(at: offset - 1) {
    case 10, 13, 0x2028, 0x2029: return true
    default: return false
    }
}

private final class PageMeasurer {
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container: NSTextContainer
    private let width: CGFloat

    init(width: CGFloat) {
        self.width = width
        container = NSTextContainer(size: .zero)
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
    }

    func lineEnds(of text: NSAttributedString, height: CGFloat) -> [Int] {
        prepare(text, height: height)
        return visibleLineEnds(in: layout, container: container, text: text, height: height)
    }

    func visibleEnd(of text: NSAttributedString, height: CGFloat) -> Int {
        prepare(text, height: height)
        var last: NSRange?
        forEachVisibleLine(in: layout, container: container, height: height) { last = $0 }
        guard let last else { return 0 }
        return characterEnd(of: last, in: layout, source: text.string as NSString)
    }

    private func prepare(_ text: NSAttributedString, height: CGFloat) {
        // TextKit also checks the full line fragment, including paragraph spacing, against the viewport.
        let size = CGSize(width: width, height: height)
        if container.size != size { container.size = size }
        storage.setAttributedString(text)
    }
}

final class ReadingTextView: UITextView {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let tap = gestureRecognizer as? UITapGestureRecognizer, tap.numberOfTapsRequired > 1 { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

final class ReadingPageView: UIView {
    let textView = ReadingTextView(usingTextLayoutManager: false)

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.contentInsetAdjustmentBehavior = .never
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.widthTracksTextView = false
        textView.textContainer.heightTracksTextView = false
        textView.accessibilityIdentifier = "reading-text"
        addSubview(textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    func setPageSize(_ size: CGSize) {
        // Use the pagination size even if SwiftUI has not sized the host yet.
        if textView.textContainer.size != size {
            textView.textContainer.size = size
        }
        let frame = CGRect(origin: .zero, size: size)
        if textView.frame != frame { textView.frame = frame }
    }

    func visibleLength(of text: NSAttributedString, height: CGFloat) -> Int {
        lineEnds(of: text, height: height).last ?? 0
    }

    func lineEnds(of text: NSAttributedString, height: CGFloat) -> [Int] {
        textView.attributedText = text
        textView.layoutIfNeeded()
        return visibleLineEnds(in: textView.layoutManager, container: textView.textContainer, text: text, height: height)
    }

    func character(at point: CGPoint) -> NSRange? {
        let layout = textView.layoutManager
        let container = textView.textContainer
        layout.ensureLayout(for: container)
        let glyph = layout.glyphIndex(for: point, in: container)
        guard glyph < layout.numberOfGlyphs,
              layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).insetBy(dx: -12, dy: -2).contains(point)
        else { return nil }
        let offset = layout.characterIndexForGlyph(at: glyph)
        let text = textView.attributedText.string as NSString
        guard offset < text.length else { return nil }
        return text.rangeOfComposedCharacterSequence(at: offset)
    }
}

private func visibleLineEnds(in layout: NSLayoutManager, container: NSTextContainer,
                             text: NSAttributedString, height: CGFloat) -> [Int] {
    let source = text.string as NSString
    var ends: [Int] = []
    forEachVisibleLine(in: layout, container: container, height: height) { line in
        let boundary = characterEnd(of: line, in: layout, source: source)
        if boundary > (ends.last ?? 0) { ends.append(boundary) }
    }
    return ends
}

private func forEachVisibleLine(in layout: NSLayoutManager, container: NSTextContainer, height: CGFloat,
                                _ body: @escaping (NSRange) -> Void) {
    layout.ensureLayout(for: container)
    let glyphs = layout.glyphRange(for: container)
    layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, line, stop in
        guard used.maxY <= height + 0.25 else {
            stop.pointee = true
            return
        }
        body(line)
    }
}

private func characterEnd(of line: NSRange, in layout: NSLayoutManager, source: NSString) -> Int {
    let end = NSMaxRange(layout.characterRange(forGlyphRange: line, actualGlyphRange: nil))
    return end < source.length ? source.rangeOfComposedCharacterSequence(at: end).location : end
}

struct PageText: UIViewRepresentable {
    let pagination: Pagination
    let index: Int
    let marks: [ReadingMark]
    let size: CGSize
    let paper: ReadingSettings.Paper
    var increasedContrast = false
    let searchMatch: NSRange?
    let canSplit: Bool
    let selectingAcrossPages: Bool
    let selectionEpoch: Int
    let selectedRange: NSRange?
    var onMark: (ReadingMark.Kind, NSRange) -> Void
    var onSplit: (Int) -> Void
    var beginCrossPageSelection: (NSRange) -> Void
    var selectEndpoint: (NSRange) -> Void
    var selectionChanged: (NSRange?, CGRect?) -> Void
    var initialReviewRange: NSRange? = nil
    var systemSelectionIsActive: () -> Bool = { true }
    var systemSelectionChanged: (ReaderSelectionActions?) -> Void = { _ in }

    private var geometryUsesFolioChrome: Bool { pagination.geometry.folioChrome }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> ReadingPageView {
        let view = ReadingPageView()
        view.textView.delegate = context.coordinator
        let hold = context.coordinator.endpointPress
        hold.delegate = context.coordinator
        hold.cancelsTouchesInView = false
        hold.delaysTouchesBegan = false
        view.addGestureRecognizer(hold)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReadingPageView, context: Context) -> CGSize? {
        size
    }

    func updateUIView(_ view: ReadingPageView, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.parent
        coordinator.parent = self
        view.setPageSize(size)
        let textView = view.textView
        textView.tintColor = geometryUsesFolioChrome ? ReaderOverlayPalette.accent(on: paper) : paper.ink
        if previous.selectionEpoch != selectionEpoch {
            textView.selectedRange = NSRange(location: 0, length: 0)
            textView.resignFirstResponder()
            coordinator.selectionActions.clear()
        }
        // Keep UITextView's selection interaction installed while the page handles the endpoint press.
        if textView.isUserInteractionEnabled == selectingAcrossPages {
            textView.isUserInteractionEnabled = !selectingAcrossPages
        }
        let sameText = coordinator.didRender && previous.pagination.id == pagination.id && previous.index == index
        let sameDecorations = previous.marks == marks && previous.searchMatch == searchMatch
            && previous.selectedRange == selectedRange && previous.initialReviewRange == initialReviewRange
        guard !sameText || !sameDecorations || previous.paper != paper || previous.increasedContrast != increasedContrast else { return }
        coordinator.didRender = true
        let content = pagination.attributedPage(index, marks: marks, paper: paper, searchMatch: searchMatch,
                                                selectedRange: selectedRange, increasedContrast: increasedContrast)
        if textView.attributedText?.isEqual(to: content) != true {
            let selection = sameText && sameDecorations && !selectingAcrossPages ? textView.selectedRange : NSRange(location: 0, length: 0)
            textView.attributedText = content
            if !selectingAcrossPages { textView.selectedRange = selection }
            textView.setContentOffset(.zero, animated: false)
            textView.layoutManager.ensureLayout(for: textView.textContainer)
        }
        #if DEBUG && targetEnvironment(simulator)
        if let initialReviewRange, previous.initialReviewRange == nil || !sameText,
           let local = pagination.displaySelection(on: index, sourceRange: initialReviewRange) {
            textView.becomeFirstResponder()
            textView.selectedRange = local
            coordinator.textViewDidChangeSelection(textView)
        }
        #endif
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        var parent: PageText
        var didRender = false
        let selectionActions = ReaderSelectionActionBridge()
        private var selectionUpdate = 0

        private var selectionContext: ReaderSelectionActionBridge.Context {
            .init(layout: parent.pagination.id, page: parent.index, epoch: parent.selectionEpoch)
        }
        lazy var endpointPress = UILongPressGestureRecognizer(target: self, action: #selector(longPressEndpoint(_:)))

        init(parent: PageText) { self.parent = parent }

        @objc private func longPressEndpoint(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let view = gesture.view as? ReadingPageView,
                  let range = view.character(at: gesture.location(in: view.textView)) else { return }
            if parent.selectingAcrossPages {
                parent.selectEndpoint(range)
            } else {
                // UIKit owns the handles. Start the opaque strip synchronously so the
                // page-tracking gesture cannot mistake this hold for reading navigation.
                let text = view.textView
                let existing = text.selectedRange
                let start = existing.length > 0 && NSLocationInRange(range.location, existing) ? existing : range
                if start == range {
                    text.becomeFirstResponder()
                    text.selectedRange = start
                }
                if let selected = Self.validSelection(start, in: text) {
                    parent.selectionChanged(selected, Self.selectionBounds(text))
                }
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer === endpointPress
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            selectionActions.selectionDidChange(in: textView)
            enqueueSelection(from: textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            selectionActions.clear()
            enqueueSelection(from: textView)
        }

        private func enqueueSelection(from textView: UITextView, menuRange: NSRange? = nil) {
            // UIKit may emit several callbacks for the same selection, including while
            // updating a UIViewRepresentable. Publish one live result on the next turn.
            selectionUpdate &+= 1
            let update = selectionUpdate
            let epoch = parent.selectionEpoch
            let layout = parent.pagination.id
            let page = parent.index
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView, update == self.selectionUpdate,
                      epoch == self.parent.selectionEpoch, layout == self.parent.pagination.id,
                      page == self.parent.index, !self.parent.selectingAcrossPages else { return }
                let selected = Self.validSelection(textView.selectedRange, in: textView)
                    ?? menuRange.flatMap { Self.validSelection($0, in: textView) }
                self.parent.selectionChanged(selected, selected == nil ? nil : Self.selectionBounds(textView))
                if let selected {
                    let actions = self.selectionActions.snapshot(
                        for: textView, range: selected, context: self.selectionContext,
                        currentContext: { [weak self] in self?.selectionContext },
                        isActive: { [weak self] in self?.parent.systemSelectionIsActive() == true }
                    )
                    self.parent.systemSelectionChanged(actions)
                } else {
                    self.selectionActions.clear()
                    self.parent.systemSelectionChanged(nil)
                }
            }
        }

        private static func validSelection(_ range: NSRange, in textView: UITextView) -> NSRange? {
            guard let text = textView.attributedText, range.location != NSNotFound, range.location >= 0,
                  range.length > 0, range.location < text.length,
                  range.length <= text.length - range.location else { return nil }
            return range
        }

        static func selectionBounds(_ textView: UITextView) -> CGRect? {
            guard textView.selectedRange.length > 0, let selected = textView.selectedTextRange else { return nil }
            let bounds = textView.selectionRects(for: selected)
                .map(\.rect).filter { !$0.isEmpty && !$0.isInfinite && !$0.isNull }
                .reduce(CGRect.null) { $0.union($1) }
            return bounds.isNull ? nil : bounds
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            menu(for: range, in: textView, suggestedActions: suggestedActions)
        }

        @available(iOS 26.0, *)
        func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue],
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            let range = ranges.lazy.map(\.rangeValue).first { Self.validSelection($0, in: textView) != nil }
            guard let range else { return parent.geometryUsesFolioChrome ? UIMenu(children: []) : nil }
            return menu(for: range, in: textView, suggestedActions: suggestedActions)
        }

        private func menu(for range: NSRange, in textView: UITextView,
                          suggestedActions: [UIMenuElement]) -> UIMenu? {
            let validated = Self.validSelection(range, in: textView)
            if parent.geometryUsesFolioChrome {
                // Even when UIKit only asks for a menu (e.g. VoiceOver), route a valid
                // range to Folio. Suppress the system menu even for an empty caret.
                if let validated {
                    selectionActions.record(suggestedActions, from: textView, range: validated, context: selectionContext)
                    enqueueSelection(from: textView, menuRange: validated)
                } else {
                    selectionActions.clear()
                }
                return UIMenu(children: [])
            }
            guard let range = validated else { return nil }
            var actions: [UIMenuElement] = [
                UIAction(title: "划线", image: UIImage(systemName: ReadingMark.Kind.highlight.icon)) { _ in
                    self.parent.onMark(.highlight, range)
                    textView.selectedRange = NSRange(location: 0, length: 0)
                },
                UIAction(title: "写笔记", image: UIImage(systemName: ReadingMark.Kind.note.icon)) { _ in
                    self.parent.onMark(.note, range)
                    textView.selectedRange = NSRange(location: 0, length: 0)
                },
                UIAction(title: "跨页选择", image: UIImage(systemName: "text.cursor")) { _ in
                    self.parent.beginCrossPageSelection(range)
                    textView.selectedRange = NSRange(location: 0, length: 0)
                    textView.resignFirstResponder()
                }
            ]
            if parent.canSplit {
                actions.append(UIAction(title: "在此分章") { _ in
                    self.parent.onSplit(range.location)
                    textView.selectedRange = NSRange(location: 0, length: 0)
                })
            }
            return UIMenu(children: actions + suggestedActions)
        }
    }
}
