import XCTest
@testable import NullMini

final class DrawingLayersTests: XCTestCase {
    func testDefaultAndLockedStorage() throws {
        var page = NotebookPage()
        XCTAssertEqual(page.drawingKey, page.id)
        let id = UUID()
        page.layers = [DrawingLayer(id: id, locked: true), DrawingLayer()]
        page.activeLayer = id
        XCTAssertFalse(page.canDraw)
        XCTAssertEqual(page.extraPages.first?.id, page.drawingKey)
        let copy = try JSONDecoder().decode(NotebookPage.self, from: JSONEncoder().encode(page))
        XCTAssertEqual(copy, page)
        page.layers?[0].visible = false
        XCTAssertNotEqual(page.drawingKey, copy.drawingKey)
        XCTAssertFalse(page.canDraw)
    }
    func testMissingAndRepeatedBase() {
        var page = NotebookPage()
        page.layers = [DrawingLayer(), DrawingLayer()]
        XCTAssertEqual(page.stackLayers.count, 1)
        page.layers = []
        XCTAssertEqual(page.stackLayers.count, 1)
    }
}
