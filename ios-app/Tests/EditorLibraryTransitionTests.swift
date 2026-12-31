import XCTest
import UIKit
@testable import NullMini

@MainActor final class EditorLibraryTransitionTests: XCTestCase {
    func testLatestPopoverWinsAndCancellationDiscardsWaitingPresentation() async throws {
        let queue = EditorPresentationQueue()
        var log: [String] = []
        queue.replace(busy: { true }) { log.append("old") }
        queue.replace(busy: { false }) { log.append("new") }
        queue.replace(busy: { true }) { log.append("cancelled") }
        queue.cancel()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(log, ["new"])
    }

    func testCloseUsesLatestVisibleFrameAndDoesNotClearNewerCover() throws {
        let state = LibraryOpening()
        let visible = CGRect(x: 0, y: 0, width: 800, height: 600)
        let rect = CGRect(x: 80, y: 110, width: 38, height: 50)
        state.record("row/a", rect)
        XCTAssertTrue(state.begin(itemID: "a", sourceKey: "row/a", image: UIImage(), visible: visible))
        let first = try XCTUnwrap(state.cover)
        state.end(first.id)
        state.record("row/a", rect.offsetBy(dx: 20, dy: 0))
        state.close("a", visible: visible)
        state.end(first.id)
        XCTAssertTrue(state.cover?.closing == true)
        XCTAssertEqual(state.cover?.source, rect.offsetBy(dx: 20, dy: 0))
        state.close("b", visible: visible)
        XCTAssertNil(state.cover)
    }

    func testLocalDragRejectsForeignAndEmptyTokens() {
        let a = LibraryOpening(), b = LibraryOpening()
        XCTAssertEqual(a.draggedID(a.dragToken("book")), "book")
        XCTAssertNil(a.draggedID(b.dragToken("book")))
        XCTAssertNil(a.draggedID(a.dragToken("")))
    }
}
