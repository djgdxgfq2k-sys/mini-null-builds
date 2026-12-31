import XCTest
import PencilKit
@testable import NullMini

final class MathInkTests: XCTestCase {
    func testFormulaNormalizationKeepsGrouping() {
        XCTAssertEqual(FormulaRecognition.normalize("（x²−1）÷（a₁×2）"), "(x^2-1)/(a_1*2)")
        XCTAssertEqual(FormulaRecognition.normalize("½"), "\\frac{1}{2}")
    }

    func testFractionScriptsAndEditableStrokes() throws {
        let layout = try MathInk.parse("\\frac{x^{12}+1}{a_2}")
        let strokes = try layout.strokes(anchor: CGPoint(x: 24, y: 40), height: 16, page: CGSize(width: 595, height: 842), color: .black)
        XCTAssertGreaterThan(strokes.count, 5)
        let reopened = try PKDrawing(data: PKDrawing(strokes: strokes).dataRepresentation())
        XCTAssertEqual(reopened.strokes.count, strokes.count)
        XCTAssertGreaterThan(reopened.bounds.height, 32)
        XCTAssertThrowsError(try MathInk.parse("\\frac{x}{"))
        XCTAssertThrowsError(try layout.strokes(anchor: .zero, height: 16, page: CGSize(width: 10, height: 10), color: .black))
    }
}
