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
