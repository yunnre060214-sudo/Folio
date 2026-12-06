import Foundation
import XCTest
@testable import Folio

final class ReadingDurabilityTests: XCTestCase {
    // This v2.2-shaped index intentionally comes from literal bytes, not the current
    // Book encoder. The old format has neither coverage nor a remembered return point.
    private let oldIndex = """
    [{
      "id": "legacy-book", "title": "旧书", "author": "作者", "format": "txt",
      "length": 100, "position": 12, "opened": 1234, "pinned": true,
      "marks": [{
        "id": "B8000E0E-2E48-49DA-9DF5-5B9A61929667", "kind": "note",
        "offset": 8, "length": 2, "quote": "原文", "note": "保留"
      }]
    }]
    """
    private let id = "legacy-book"

    @MainActor
    func testLegacyIndexRoundTripsExcursionWithPendingProgressWithoutLosingNotes() async throws {
        let root = try makeLegacyLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        let legacy = try XCTUnwrap(library.book(id))
        XCTAssertEqual(legacy.position, 12)
        XCTAssertNil(legacy.returnPosition)
        XCTAssertEqual(legacy.marks.first?.note, "保留")

        let opened = Date(timeIntervalSinceReferenceDate: 5678)
        library.recordReading(id, position: 30, opened: opened)
        XCTAssertTrue(library.setReadingExcursion(id, position: 70, returnPosition: 30))
        XCTAssertEqual(library.book(id)?.position, 70, "A pending page turn must not replace an explicit jump")
        library.recordReading(id, position: 80)
        await flush(library)

        let reopened = Library(root: root)
        let active = try XCTUnwrap(reopened.book(id))
        XCTAssertEqual(active.position, 80)
        XCTAssertEqual(active.returnPosition, 30)
        XCTAssertEqual(active.opened, opened)
        XCTAssertEqual(active.readerOpened, true)
        XCTAssertEqual(active.marks, legacy.marks)
        XCTAssertEqual(active.pinned, legacy.pinned)
        XCTAssertTrue(reopened.setReadingExcursion(id, position: 30, returnPosition: nil))
        let returned = try XCTUnwrap(Library(root: root).book(id))
        XCTAssertEqual(returned.position, 30)
        XCTAssertNil(returned.returnPosition)
        XCTAssertEqual(returned.marks, legacy.marks)
    }

    @MainActor
    func testFailedExcursionLeavesPendingProgressAndPreviousReturnPositionIntact() async throws {
        let root = try makeLegacyLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        XCTAssertTrue(library.setReadingExcursion(id, position: 60, returnPosition: 12))
        let restore = try obstructPrimary(in: root)
        let previous = try savedBook(in: root, name: "library-recovery.json")
        library.recordReading(id, position: 68)
        XCTAssertFalse(library.setReadingExcursion(id, position: 12, returnPosition: nil))
        XCTAssertEqual(library.book(id)?.position, 68)
        XCTAssertEqual(library.book(id)?.returnPosition, 12)
        XCTAssertEqual(try savedBook(in: root, name: "library-recovery.json"), previous)

        try restore()
        await flush(library)
        let reopened = try XCTUnwrap(Library(root: root).book(id))
        XCTAssertEqual(reopened.position, 68)
        XCTAssertEqual(reopened.returnPosition, 12)
        XCTAssertEqual(reopened.marks, previous.marks)
        XCTAssertFalse(library.setReadingExcursion(id, position: -1, returnPosition: nil))
        XCTAssertFalse(library.setReadingExcursion(id, position: 68, returnPosition: 101))
    }

    @MainActor
    func testTransientWriteFailureRetriesWithoutAnotherPageTurn() async throws {
        let root = try makeLegacyLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = Library(root: root)
        let restore = try obstructPrimary(in: root)
        library.recordReading(id, position: 48)
        await flush(library)
        XCTAssertEqual(try savedBook(in: root, name: "library-recovery.json").position, 12)
        XCTAssertEqual(library.book(id)?.position, 48)
        XCTAssertNil(library.error, "Transient checkpoint errors should not interrupt reading")
        try restore()

        // Stand still on the current page: no new activity, no manual flush.
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(4)
        while clock.now < deadline {
            if try savedBook(in: root).position == 48 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(try savedBook(in: root).position, 48)
        XCTAssertEqual(Library(root: root).book(id)?.position, 48)
    }

    @MainActor
    func testDraftSurvivesFailedInventoryWriteAndRetriesOnSameUUID() throws {
        let root = try makeLegacyLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let lib = Library(root: root)
        let old = try XCTUnwrap(lib.book(id)?.marks.first)
        var draft = NoteDraft(old)
        draft.text = "重试时保留的草稿"
        let restore = try obstructPrimary(in: root)
        func write(_ mark: ReadingMark) -> Bool {
            lib.change(id) { b in b.marks = b.marks.map { $0.id == mark.id ? mark : $0 } }
        }
        XCTAssertFalse(draft.commit(write)); XCTAssertTrue(draft.failed)
        XCTAssertEqual(lib.book(id)?.marks, [old]); XCTAssertEqual(draft.text, "重试时保留的草稿")
        try restore(); XCTAssertTrue(draft.commit(write))
        let saved = try XCTUnwrap(Library(root: root).book(id)?.marks.first)
        XCTAssertEqual(saved.id, old.id); XCTAssertEqual(saved.offset, old.offset); XCTAssertEqual(saved.note, draft.text)
    }

    private func makeLegacyLibrary() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(oldIndex.utf8).write(to: root.appendingPathComponent("library.json"))
        return root
    }

    private func obstructPrimary(in root: URL) throws -> () throws -> Void {
        let files = FileManager.default
        let primary = root.appendingPathComponent("library.json")
        let parked = root.appendingPathComponent("parked-index.json")
        try files.moveItem(at: primary, to: parked)
        try files.createDirectory(at: primary, withIntermediateDirectories: false)
        try Data([1]).write(to: primary.appendingPathComponent("obstruction"))
        return {
            try files.removeItem(at: primary)
            try files.moveItem(at: parked, to: primary)
        }
    }

    private func savedBook(in root: URL, name: String = "library.json") throws -> Book {
        let saved = try JSONDecoder().decode([Book].self, from: Data(contentsOf: root.appendingPathComponent(name)))
        return try XCTUnwrap(saved.first(where: { $0.id == id }))
    }

    @MainActor
    private func flush(_ library: Library) async {
        await withCheckedContinuation { continuation in
            library.flushReadingActivity { continuation.resume() }
        }
    }
}
