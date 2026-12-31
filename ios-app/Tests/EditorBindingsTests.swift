import XCTest
@testable import NullMini

final class EditorBindingsTests: XCTestCase {
    func testConflictAndRecovery() {
        var c = EditorBindings()
        XCTAssertFalse(c.assign("P", to: .eraser))
        XCTAssertTrue(c.assign("", to: .pen))
        XCTAssertTrue(c.assign("P", to: .eraser))
        c.order = ["laser", "laser", "unknown"]
        XCTAssertEqual(c.slots.first, .laser)
        XCTAssertEqual(c.slots.count, ToolStripItem.allCases.count)
        XCTAssertEqual(EditorBindings.read(Data()).keys["pen"], "p")
    }
}
