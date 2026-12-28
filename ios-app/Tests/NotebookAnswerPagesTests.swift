import XCTest
@testable import NullMini

final class NotebookAnswerPagesTests: XCTestCase {
    let announcement: [String: Any] = ["type": "notebook_page", "job_id": "job",
                                       "page_index": 1, "paper": "grid"]
    let ink: [String: Any] = ["type": "ink_strokes", "job_id": "job",
                              "page_index": 1, "notebook_page": true]

    func testReplayAndPageReordering() throws {
        var targets = NotebookAnswerPages()
        var pages = [NotebookPage(), NotebookPage()]
        let append: (String) -> String? = { paper in
            let page = NotebookPage(paper: paper)
            pages.append(page)
            return page.id
        }
        XCTAssertTrue(targets.register(announcement, append: append))
        XCTAssertTrue(targets.register(announcement, append: append))
        XCTAssertEqual(pages.count, 3)
        XCTAssertEqual(pages[2].paper, "grid5mm")
        let routed = try XCTUnwrap(targets.resolve(ink, pages: pages))
        XCTAssertEqual(routed["page_index"] as? Int, 2)
        XCTAssertEqual(routed["target_page_id"] as? String, pages[2].id)
        pages.swapAt(0, 2)
        XCTAssertEqual(targets.resolve(ink, pages: pages)?["page_index"] as? Int, 0)
        pages.removeFirst()
        XCTAssertNil(targets.resolve(ink, pages: pages))
    }

    func testMissingTargetNeverOverwritesAnExistingPage() {
        var targets = NotebookAnswerPages()
        let pages = [NotebookPage(), NotebookPage()]
        XCTAssertFalse(targets.register(announcement) { _ in nil })
        XCTAssertNil(targets.resolve(ink, pages: pages))
        XCTAssertTrue(targets.register(announcement) { _ in pages[1].id })
        targets.finish("job")
        XCTAssertNil(targets.resolve(ink, pages: pages))
        let plain: [String: Any] = ["job_id": "job", "page_index": 1]
        XCTAssertEqual(targets.resolve(plain, pages: pages)?["page_index"] as? Int, 1)
    }
}
