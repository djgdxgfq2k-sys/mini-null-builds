import XCTest
import PencilKit
@testable import NullMini

final class HandwritingRecognitionTests: XCTestCase {
    func testGermanRowsAndSearch() {
        let lines = HandwritingRecognition.lines([
            .init(text: "Straße", box: CGRect(x: 52, y: 80, width: 40, height: 10)),
            .init(text: "Übung", box: CGRect(x: 2, y: 45, width: 30, height: 10)),
            .init(text: "Größe", box: CGRect(x: 2, y: 81, width: 40, height: 10))
        ])
        XCTAssertEqual(lines, ["Größe Straße", "Übung"])
        XCTAssertEqual(HandwritingRecognition.searchKey(lines.joined(separator: "\n")), "groesse strasse uebung")
    }

    func testCleanupPreservesUnselectedStrokeAndTiming() throws {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 1), CGPoint(x: 40, y: 0)]
        let stroke = StrokeFactory.stroke(points: points, color: .black, width: 2)
        let drawing = PKDrawing(strokes: [stroke, stroke])
        let cleaned = InkCleanup.clean(drawing, selection: IndexSet(integer: 0))
        XCTAssertEqual(cleaned.strokes[0].path[1].location.y, 0, accuracy: 0.001)
        XCTAssertEqual(cleaned.strokes[0].path[1].timeOffset, stroke.path[1].timeOffset)
        XCTAssertEqual(cleaned.strokes[1].path[1].location, stroke.path[1].location)
    }
}
