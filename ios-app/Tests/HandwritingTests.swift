import XCTest
import PencilKit
@testable import NullMini

@MainActor final class HandwritingTests:XCTestCase {
    func testRefinementIsReversibleAndFitsRuling() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = HandwritingLibrary(directory: root)
        for width: CGFloat in [10, 15] {
            try library.train("a", drawing: PKDrawing(strokes: [StrokeFactory.stroke(points: [.zero, CGPoint(x: width, y: 20)], color: .black, width: 2)]))
        }
        XCTAssertEqual(library.previous?.glyphs["a"]?.count, 1)
        try library.revert()
        XCTAssertEqual(library.profile.glyphs["a"]?.count, 1)
        try library.revert()
        XCTAssertEqual(library.profile.glyphs["a"]?.count, 2)
        for paper in ["lined", "grid5mm"] {
            let ruling = WritingRuling(paper: paper, requested: 28, spacing: 16)
            let pitch = try XCTUnwrap(ruling.pitch)
            let row = (ruling.top(margin: 48) + ruling.height - ruling.origin) / pitch
            XCTAssertEqual(row, row.rounded(), accuracy: 0.001)
        }
    }

    func testMissingGlyphFailsBeforeWritingAnything() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = HandwritingLibrary(directory:directory)
        let drawing = PKDrawing(strokes:[StrokeFactory.stroke(points:[CGPoint(x:10,y:20),CGPoint(x:18,y:40)],color:.black,width:2)])
        try library.train("a",drawing:drawing)
        XCTAssertThrowsError(try library.synthesize("ab",page:CGSize(width:595,height:842)))
        let strokes = try library.synthesize("a a",page:CGSize(width:595,height:842))
        XCTAssertEqual(strokes.count,2)
        XCTAssertGreaterThanOrEqual(strokes[0].renderBounds.minX,47)
    }
    func testCorruptProfileIsNotOverwritten() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let url = directory.appendingPathComponent("handwriting-profile.json"), original = Data("broken-profile".utf8)
        try original.write(to:url)
        let library = HandwritingLibrary(directory:directory)
        XCTAssertThrowsError(try library.save())
        XCTAssertEqual(try Data(contentsOf:url),original)
    }
}
