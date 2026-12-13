import UIKit
import XCTest
@testable import Folio

final class ReaderSelectionBridgeTests: XCTestCase {
    @MainActor
    func testNativeSelectionPublishesOnceWithoutALongPressAndCaretClears() async throws {
        let (layout, view) = try state()
        var observations: [NSRange?] = []
        let coordinator = PageText.Coordinator(parent: page(layout) { observations.append($0) })

        let selected = NSRange(location: 2, length: 3)
        view.selectedRange = selected
        coordinator.textViewDidChangeSelection(view)
        coordinator.textViewDidChangeSelection(view)
        await settle()
        XCTAssertEqual(observations, [selected])

        view.selectedRange = NSRange(location: 2, length: 0)
        coordinator.textViewDidChangeSelection(view)
        await settle()
        XCTAssertEqual(observations, [selected, nil])
    }

    @MainActor
    func testNativeMenuOnlyRangeReachesOpaqueFolioActionsButRejectsInvalidOffsets() async throws {
        let (layout, view) = try state()
        var observations: [NSRange?] = []
        let coordinator = PageText.Coordinator(parent: page(layout) { observations.append($0) })
        view.selectedRange = NSRange(location: 0, length: 0)

        let invalid = NSRange(location: view.attributedText.length, length: 1)
        let invalidMenu = coordinator.textView(view, editMenuForTextIn: invalid, suggestedActions: [])
        XCTAssertEqual(invalidMenu?.children.count, 0)
        await settle()
        XCTAssertTrue(observations.isEmpty)

        let selected = NSRange(location: 3, length: 2)
        let suggested = UIAction(title: "Suggested system command") { _ in }
        let menu = coordinator.textView(view, editMenuForTextIn: selected, suggestedActions: [suggested])
        XCTAssertEqual(menu?.children.count, 0, "Folio's opaque strip replaces the system edit menu.")
        await settle()
        XCTAssertEqual(observations, [selected])
    }

    @MainActor
    func testStaleSelectionCannotReopenStripAfterEscapeOrEnterCrossPageMode() async throws {
        let (layout, view) = try state()
        var observations: [NSRange?] = []
        let coordinator = PageText.Coordinator(parent: page(layout) { observations.append($0) })

        view.selectedRange = NSRange(location: 1, length: 4)
        coordinator.textViewDidChangeSelection(view)
        coordinator.parent = page(layout, epoch: 1) { observations.append($0) }
        await settle()
        XCTAssertTrue(observations.isEmpty)

        coordinator.textViewDidChangeSelection(view)
        coordinator.parent = page(layout, epoch: 1, crossPage: true) { observations.append($0) }
        await settle()
        XCTAssertTrue(observations.isEmpty)
    }

    #if DEBUG && targetEnvironment(simulator)
    @MainActor
    func testVisualBookmarkFixtureHasTwoGenuineMarksOnDisplayedPageAcrossPhoneSizes() async throws {
        try await checkVisualPageFixture("D5") { book, source, layout, current in
            let range = layout.sourceRange(of: current)
            let onPage = book.marks.filter {
                $0.kind == .bookmark && $0.matches(source) && NSLocationInRange($0.offset, range)
            }
            XCTAssertEqual(onPage.count, 2)
            XCTAssertEqual(Set(onPage.map(\.offset)).count, 2)
        }
    }

    @MainActor
    func testVisualExcerptFixtureCanTurnToANonemptyRealNextPageAcrossPhoneSizes() async throws {
        try await checkVisualPageFixture("L5") { _, source, layout, current in
            guard layout.pages.indices.contains(current + 1) else {
                return XCTFail("An excerpt needs a genuine next TextKit page.")
            }
            let actual = layout.sourceRange(of: current)
            let next = layout.sourceRange(of: current + 1)
            XCTAssertGreaterThan(next.length, 0)
            XCTAssertGreaterThan(next.location, actual.location)
            XCTAssertLessThanOrEqual(NSMaxRange(next), source.length)
        }
    }

    @MainActor
    private func checkVisualPageFixture(_ board: String,
                                        check: (Book, NSString, Pagination, Int) -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try FolioReviewFixtures.make(in: root, board: board)
        let id = FolioReviewFixtures.primaryBookID
        let book = try XCTUnwrap(library.book(id))
        let (content, _) = try await library.readingContent(id)
        let document = content.document
        let chapter = document.index(containing: book.position)
        let dimensions: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (320, 568, 20, 0), (375, 667, 20, 0), (402, 874, 62, 34), (440, 956, 62, 34),
        ]
        for (width, fullHeight, top, bottom) in dimensions {
            let geometry = PageGeometry(width: width, height: fullHeight - top - bottom, topInset: top, bottomInset: bottom,
                                        settings: library.readingSettings(for: id), footerSpace: 55,
                                        editorialFaces: library.editorialFaces, folioChrome: true)
            let layout = try Pagination(chapter: document.chapters[chapter],
                                        bodyRange: document.bodyRange(at: chapter, in: content.source),
                                        source: content.source, geometry: geometry)
            check(book, content.source, layout, layout.page(containing: book.position))
        }
    }
    #endif

    @MainActor
    private func state() throws -> (Pagination, UITextView) {
        let source: NSString = "风掠过堤岸，船慢慢靠近渡口。"
        let chapter = Chapter(start: 0, bodyStart: 0, number: "", title: "示例", opensPage: false)
        let geometry = PageGeometry(width: 402, height: 778, topInset: 62, bottomInset: 34,
                                    settings: ReadingSettings(), folioChrome: true)
        let pagination = try Pagination(chapter: chapter, bodyRange: NSRange(location: 0, length: source.length),
                                        source: source, geometry: geometry)
        let view = UITextView(frame: CGRect(x: 0, y: 0, width: 300, height: 120))
        view.isEditable = false
        view.isSelectable = true
        view.attributedText = pagination.attributedPage(0, marks: [])
        return (pagination, view)
    }

    @MainActor
    private func page(_ layout: Pagination, epoch: Int = 0, crossPage: Bool = false,
                      selection: @escaping (NSRange?) -> Void) -> PageText {
        PageText(pagination: layout, index: 0, marks: [], size: CGSize(width: 300, height: 120),
                 paper: .white, searchMatch: nil, canSplit: true, selectingAcrossPages: crossPage,
                 selectionEpoch: epoch, selectedRange: nil, onMark: { _, _ in }, onSplit: { _ in },
                 beginCrossPageSelection: { _ in }, selectEndpoint: { _ in },
                 selectionChanged: { range, _ in selection(range) })
    }

    @MainActor
    private func settle() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { done.resume() }
        }
    }
}
