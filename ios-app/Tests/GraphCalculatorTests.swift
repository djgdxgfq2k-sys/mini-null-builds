import XCTest
@testable import NullMini

final class GraphCalculatorTests: XCTestCase {
    func testPolynomialValuesGridAndReopen() throws {
        let line = GraphDefinition.Equation(a: 0, b: -2, c: 1)
        let parabola = GraphDefinition.Equation(a: 1, b: 0, c: 0)
        XCTAssertEqual(line.evaluate(2), -3)
        XCTAssertEqual(parabola.evaluate(-2), 4)
        let plot = GraphDefinition(equations: [line, parabola], xLimit: 5, yLimit: 6)
        let shape = plot.shape(page: CGSize(width: 595, height: 842), paper: "grid5mm")
        let origin = shape.cgPoints[0]
        XCTAssertEqual(shape.cgPoints[1].x - origin.x, 72 * 5 / 25.4, accuracy: 0.001)
        let moved = shape.movingVertex(at: 2, to: CGPoint(x: 150, y: 120))
        XCTAssertEqual(moved.cgPoints[0], CGPoint(x: 150, y: 120))
        let restored = try JSONDecoder().decode(PageShape.self, from: JSONEncoder().encode(moved))
        XCTAssertEqual(restored.graph, plot)
        XCTAssertEqual(restored.renderPoints, moved.renderPoints)
    }
}
