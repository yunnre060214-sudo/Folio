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
    func testOpaqueSystemActionsDeliverOnlyActualUIKitChoicesToTheLiveResponder() throws {
        let (window, view) = systemSelectionHost()
        let bridge = ReaderSelectionActionBridge()
        let context = ReaderSelectionActionBridge.Context(layout: UUID(), page: 2, epoch: 1)
        var controlInvocations = 0
        let action = UIAction(title: "真实系统项") { _ in controlInvocations += 1 }
        let hidden = UIAction(title: "隐藏", attributes: .hidden) { _ in XCTFail("Hidden action must not execute.") }
        let disabled = UIAction(title: "禁用", attributes: .disabled) { _ in XCTFail("Disabled action must not execute.") }
        let command = UICommand(title: "真实响应链", action: #selector(SystemSelectionProbe.selectionCommand(_:)))
        let deferred = UIDeferredMenuElement({ _ in XCTFail("Opaque toolbar must not resolve private UIKit providers.") })
        bridge.record([UIMenu(title: "建议", children: [action, hidden, command, disabled, deferred])],
                      from: view, range: view.selectedRange, context: context)
        let menu = try XCTUnwrap(bridge.snapshot(for: view, range: view.selectedRange, context: context,
                                                 currentContext: { context }, isActive: { true }))
        XCTAssertEqual(menu.items.map(\.title), ["真实系统项", "真实响应链"])
        XCTAssertEqual(controlInvocations, 0)
        XCTAssertEqual(view.commandInvocations, 0)
        XCTAssertTrue(menu.perform(menu.items[0].id))
        XCTAssertTrue(menu.perform(menu.items[1].id))
        XCTAssertEqual(controlInvocations, 1)
        XCTAssertEqual(view.commandInvocations, 1)
        XCTAssertTrue(view.commandSenderWasUIKitCommand)
        action.attributes.insert(.disabled)
        view.commandAvailable = false
        XCTAssertFalse(menu.perform(menu.items[0].id))
        XCTAssertFalse(menu.perform(menu.items[1].id))
        XCTAssertEqual(controlInvocations, 1)
        XCTAssertEqual(view.commandInvocations, 1)
        withExtendedLifetime(window) {}
    }

    @MainActor
    func testOpaqueSystemActionsCannotReplayChangedSelectionPageEpochOrResponder() throws {
        let (window, view) = systemSelectionHost()
        let bridge = ReaderSelectionActionBridge()
        let layout = UUID()
        let recorded = ReaderSelectionActionBridge.Context(layout: layout, page: 3, epoch: 10)
        var context = recorded
        var active = true
        var executions = 0
        let action = UIAction(title: "只用于当前选区") { _ in executions += 1 }
        let selected = view.selectedRange
        bridge.record([action], from: view, range: selected, context: recorded)
        let menu = try XCTUnwrap(bridge.snapshot(for: view, range: selected, context: recorded,
                                                 currentContext: { context }, isActive: { active }))
        let id = try XCTUnwrap(menu.items.first?.id)

        view.selectedRange = NSRange(location: 2, length: 2)
        XCTAssertFalse(menu.perform(id))
        view.selectedRange = selected
        context = .init(layout: layout, page: 4, epoch: 10)
        XCTAssertFalse(menu.perform(id))
        context = .init(layout: layout, page: 3, epoch: 11)
        XCTAssertFalse(menu.perform(id))
        context = .init(layout: UUID(), page: 3, epoch: 10)
        XCTAssertFalse(menu.perform(id))
        context = recorded
        active = false
        XCTAssertFalse(menu.perform(id))
        active = true
        view.ownsTestSelection = false
        XCTAssertFalse(menu.perform(id))
        view.ownsTestSelection = true
        view.selectedRange = NSRange(location: 2, length: 2)
        bridge.selectionDidChange(in: view)
        view.selectedRange = selected
        XCTAssertFalse(menu.perform(id), "Returning to the same characters does not restore an invalidated menu.")
        bridge.record([action], from: view, range: selected, context: recorded)
        XCTAssertFalse(menu.perform(id), "Even a newly recorded menu at the same selection invalidates the prior identity.")
        bridge.clear()
        XCTAssertFalse(menu.perform(id))
        XCTAssertEqual(executions, 0)
        withExtendedLifetime(window) {}
    }

    @MainActor
    private func systemSelectionHost() -> (UIWindow, SystemSelectionProbe) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        let view = SystemSelectionProbe(frame: CGRect(x: 0, y: 0, width: 300, height: 120))
        view.text = "一段真正选中的文字。"
        view.selectedRange = NSRange(location: 0, length: 3)
        window.addSubview(view)
        return (window, view)
    }

    @MainActor
    private final class SystemSelectionProbe: UITextView {
        var ownsTestSelection = true
        var commandAvailable = true
        var commandInvocations = 0
        var commandSenderWasUIKitCommand = false

        override var isFirstResponder: Bool { ownsTestSelection }

        override func target(forAction action: Selector, withSender sender: Any?) -> Any? {
            if action == #selector(selectionCommand(_:)) { return commandAvailable ? self : nil }
            return super.target(forAction: action, withSender: sender)
        }

        @objc func selectionCommand(_ sender: Any?) {
            commandInvocations += 1
            commandSenderWasUIKitCommand = sender is UICommand
        }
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
