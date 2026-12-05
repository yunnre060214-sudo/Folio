import XCTest
@testable import Folio

final class ShelfContinuityTests: XCTestCase {
    func testRestoresVisibleAnchorEvenWhenRecentSortMovesOpenedBookToTop() {
        let books = [book("opened"), book("record"), book("anchor"), book("next")]
        let location = ShelfReturnLocation(anchorID: "anchor", openedBookID: "opened")
        XCTAssertEqual(location.target(in: books), "anchor")
    }

    func testFallsBackToOpenedBookOnlyWhenOriginalAnchorIsMissing() {
        let location = ShelfReturnLocation(anchorID: "filtered", openedBookID: "opened")
        XCTAssertEqual(location.target(in: [book("unrelated"), book("opened")]), "opened")
        XCTAssertNil(location.target(in: [book("unrelated")]))
        XCTAssertNil(location.target(in: []))
    }

    private func book(_ id: String) -> Book {
        Book(id: id, title: id, author: "", format: .txt, length: 30)
    }
}
