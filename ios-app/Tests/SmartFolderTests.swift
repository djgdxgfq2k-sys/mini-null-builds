import XCTest
@testable import NullMini

final class SmartFolderTests: XCTestCase {
    func testCombinedRulesReflectLiveMetadata() {
        var item = LibraryItem(title: "A", favorite: true, pages: [NotebookPage()])
        item.subject = "Physik"
        item.tags = ["Test"]
        let rule = SmartFolder(subject: "physik", tags: "Test, Kraft", since: item.modified, favorites: true)
        XCTAssertFalse(rule.matches(item))
        item.pages[0].tags = ["kraft"]
        XCTAssertTrue(rule.matches(item))
        item.modified = item.modified.addingTimeInterval(-1)
        XCTAssertFalse(rule.matches(item))
        XCTAssertEqual(SmartFolder.parse(" a, A, b, "), ["a", "b"])
    }
}
