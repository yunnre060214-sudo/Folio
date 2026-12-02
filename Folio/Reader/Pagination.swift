import SwiftUI
import UIKit

struct PageGeometry: Hashable {
    var width: CGFloat
    var height: CGFloat
    var topInset: CGFloat
    var bottomInset: CGFloat
    var settings: ReadingSettings
    var footerSpace: CGFloat = 37

    var margin: CGFloat { min(CGFloat(settings.margin), width / 5) }
    var bodyWidth: CGFloat { max(1, width - 2 * margin) }
    var fullHeight: CGFloat { height + topInset + bottomInset }
    var headerTop: CGFloat { max(24, fullHeight * 0.133 - topInset) }
    var normalBodyTop: CGFloat { max(53, 82 - topInset) }
    var bodyBottom: CGFloat { max(normalBodyTop + 40, height - footerSpace) }
    var numberFont: UIFont { settings.font(size: min(31, max(23, settings.size * 1.12)), heading: true) }
    var titleFont: UIFont { settings.font(size: min(36, max(27, settings.size * 1.35)), heading: true) }
    var font: UIFont { settings.font(size: settings.size) }

    func bodyTop(for chapter: Chapter, opening: Bool) -> CGFloat {
        guard opening, chapter.opensPage else { return normalBodyTop }
        let titleHeight = min(titleFont.lineHeight * 4 + 11, ceil((chapter.title as NSString).boundingRect(
            with: CGSize(width: bodyWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: titleFont], context: nil
        ).height) + 16)
        let numberHeight = chapter.number.isEmpty ? 0 : numberFont.lineHeight + (chapter.title.isEmpty ? 0 : 21)
        let clearance = headerTop + numberHeight + (chapter.title.isEmpty ? 0 : titleHeight) + 20
        let midpoint = fullHeight / 2 - topInset - (font.lineHeight - font.ascender) / 2
        return min(bodyBottom - font.lineHeight - 8, max(midpoint, clearance))
    }

    func style(continuing: Bool = false) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = settings.lineSpacing
        style.paragraphSpacing = settings.paragraphSpacing
        style.firstLineHeadIndent = continuing ? 0 : settings.indent.count * settings.size
        style.lineBreakMode = .byWordWrapping
        style.lineBreakStrategy = .hangulWordPriority
        return style
    }

    var attributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: settings.paper.ink, .paragraphStyle: style()]
    }
}

struct Pagination {
    let chapter: Chapter
    let sourceStart: Int
    let text: NSAttributedString
    let pages: [NSRange]
    let geometry: PageGeometry

    @MainActor
    init(chapter original: Chapter, bodyRange: NSRange, source: NSString, geometry: PageGeometry,
         previewAt offset: Int? = nil) {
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
        self.sourceStart = range.location
        self.geometry = geometry
        let input = source.substring(with: range)
        let text = NSMutableAttributedString(string: input, attributes: geometry.attributes)
        // Hide indentation already present in imported prose while retaining its character offsets.
        let string = input as NSString
        var cursor = 0
        while cursor < string.length {
            var lineEnd = 0
            var contentsEnd = 0
            string.getLineStart(nil, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: cursor, length: 0))
            var end = cursor
            while end < contentsEnd && [32, 9, 0x3000].contains(string.character(at: end)) { end += 1 }
            if end > cursor, end < contentsEnd {
                let leading = NSRange(location: cursor, length: end - cursor)
                text.addAttribute(.font, value: UIFont.systemFont(ofSize: 0.1), range: leading)
            }
            cursor = lineEnd
        }
        if range.location > bodyRange.location, source.character(at: range.location - 1) != 10 {
            var firstEnd = 0
            string.getLineStart(nil, end: &firstEnd, contentsEnd: nil, for: NSRange(location: 0, length: 0))
            text.addAttribute(.paragraphStyle, value: geometry.style(continuing: true),
                              range: NSRange(location: 0, length: firstEnd))
        }
        self.text = text
        guard text.length > 0 else {
            pages = [NSRange(location: 0, length: 0)]
            return
        }
        let measuringPage = ReadingPageView()
        var ranges: [NSRange] = []
        var covered = 0
        while covered < text.length {
            let top = geometry.bodyTop(for: chapter, opening: ranges.isEmpty)
            let size = CGSize(width: geometry.bodyWidth, height: geometry.bodyBottom - top)
            measuringPage.setPageSize(size)
            let minimum = string.rangeOfComposedCharacterSequence(at: covered).length
            var length = min(text.length - covered, 1_024)
            length = NSMaxRange(string.rangeOfComposedCharacterSequence(at: covered + length - 1)) - covered
            while true {
                let probe = NSRange(location: covered, length: length)
                let content = Self.slice(text, in: probe, geometry: geometry)
                let fits = measuringPage.visibleLength(of: content, height: size.height)
                if fits < length {
                    // Check the exact slice again, since ending a paragraph at a page break can move its last line.
                    length = max(fits, minimum)
                    while length > minimum {
                        let page = Self.slice(text, in: NSRange(location: covered, length: length), geometry: geometry)
                        let visible = measuringPage.visibleLength(of: page, height: size.height)
                        guard visible < length else { break }
                        length = max(visible, minimum)
                    }
                    break
                }
                if covered + length == text.length { break }
                length = min(text.length - covered, length * 2)
                length = NSMaxRange(string.rangeOfComposedCharacterSequence(at: covered + length - 1)) - covered
            }
            ranges.append(NSRange(location: covered, length: length))
            if offset != nil { break }
            covered += length
        }
        pages = ranges
    }

    func page(containing offset: Int) -> Int {
        let local = max(0, offset - sourceStart)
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
        page == 0 ? chapter.start : sourceStart + pages[page].location
    }

    func attributedPage(_ index: Int, marks: [ReadingMark]) -> NSAttributedString {
        let range = pages[index]
        let result = Self.slice(text, in: range, geometry: geometry)
        let absolute = NSRange(location: sourceStart + range.location, length: range.length)
        for mark in marks where mark.kind != .bookmark {
            let overlap = NSIntersectionRange(absolute, NSRange(location: mark.offset, length: mark.length))
            if overlap.length > 0 {
                let local = NSRange(location: overlap.location - absolute.location, length: overlap.length)
                result.addAttribute(.backgroundColor, value: geometry.settings.paper.selection, range: local)
                if mark.kind == .note {
                    result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: local)
                }
            }
        }
        return result
    }

    private static func slice(_ text: NSAttributedString, in range: NSRange,
                              geometry: PageGeometry) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        let source = text.string as NSString
        if range.location > 0, range.length > 0, source.character(at: range.location - 1) != 10 {
            var firstEnd = 0
            (result.string as NSString).getLineStart(nil, end: &firstEnd, contentsEnd: nil, for: NSRange(location: 0, length: 0))
            result.addAttribute(.paragraphStyle, value: geometry.style(continuing: true),
                                range: NSRange(location: 0, length: firstEnd))
        }
        return result
    }
}

final class ReadingPageView: UIView {
    let textView = UITextView(usingTextLayoutManager: false)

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
        // Use the pagination width even if SwiftUI measures the host before assigning its final frame.
        // Give TextKit room to lay out a trailing blank line without changing the visible viewport.
        let containerSize = CGSize(width: size.width, height: 100_000)
        if textView.textContainer.size != containerSize {
            textView.textContainer.size = containerSize
        }
        let frame = CGRect(origin: .zero, size: size)
        if textView.frame != frame { textView.frame = frame }
    }

    func visibleLength(of text: NSAttributedString, height: CGFloat) -> Int {
        textView.attributedText = text
        textView.layoutIfNeeded()
        let layout = textView.layoutManager
        let container = textView.textContainer
        layout.ensureLayout(for: container)
        let glyphs = layout.glyphRange(for: container)
        var end = 0
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, line, stop in
            guard used.maxY <= height + 0.25 else {
                stop.pointee = true
                return
            }
            end = NSMaxRange(layout.characterRange(forGlyphRange: line, actualGlyphRange: nil))
        }
        if end > 0, end < text.length {
            return (text.string as NSString).rangeOfComposedCharacterSequence(at: end).location
        }
        return end
    }
}

struct PageText: UIViewRepresentable {
    let content: NSAttributedString
    let size: CGSize
    let ink: UIColor
    let canSplit: Bool
    var onMark: (ReadingMark.Kind, NSRange) -> Void
    var onSplit: (Int) -> Void
    var selectionChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> ReadingPageView {
        let view = ReadingPageView()
        view.textView.delegate = context.coordinator
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReadingPageView, context: Context) -> CGSize? {
        size
    }

    func updateUIView(_ view: ReadingPageView, context: Context) {
        context.coordinator.parent = self
        view.setPageSize(size)
        let textView = view.textView
        textView.tintColor = ink
        if textView.attributedText?.isEqual(to: content) != true {
            textView.attributedText = content
            textView.selectedRange = NSRange(location: 0, length: 0)
            textView.setContentOffset(.zero, animated: false)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: PageText
        init(parent: PageText) { self.parent = parent }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let selected = textView.selectedRange.length > 0
            DispatchQueue.main.async { self.parent.selectionChanged(selected) }
        }

        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            menu(for: range, in: textView, suggestedActions: suggestedActions)
        }

        @available(iOS 26.0, *)
        func textView(_ textView: UITextView, editMenuForTextInRanges ranges: [NSValue],
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let range = ranges.first?.rangeValue else { return nil }
            return menu(for: range, in: textView, suggestedActions: suggestedActions)
        }

        private func menu(for range: NSRange, in textView: UITextView,
                          suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard range.length > 0, range.location != NSNotFound else { return nil }
            var actions: [UIMenuElement] = [
                UIAction(title: "划线") { _ in
                    self.parent.onMark(.highlight, range)
                    textView.selectedRange = NSRange(location: 0, length: 0)
                },
                UIAction(title: "写笔记") { _ in
                    self.parent.onMark(.note, range)
                    textView.selectedRange = NSRange(location: 0, length: 0)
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
