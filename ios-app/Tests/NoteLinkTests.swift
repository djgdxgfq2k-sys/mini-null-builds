import XCTest
@testable import NullMini

final class NoteLinkTests: XCTestCase {
    func testReorderRenameDeleteAndTrash() {
        var book = LibraryItem(title: "A", pages: [NotebookPage(), NotebookPage()])
        let address = NoteAddress(book: book.id, page: book.pages[0].id)
        book.pages.reverse()
        book.title = "B"
        XCTAssertEqual(address.resolve(in: [book])?.1, 1)
        book.pages.removeLast()
        XCTAssertNil(address.resolve(in: [book]))
        let root = NoteAddress(book: book.id)
        XCTAssertEqual(root.resolve(in: [book])?.1, 0)
        book.trashed = true
        XCTAssertNil(root.resolve(in: [book]))
    }
}
