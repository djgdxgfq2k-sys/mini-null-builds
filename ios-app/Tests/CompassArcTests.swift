import XCTest
@testable import NullMini

final class CompassArcTests: XCTestCase {
    func testMovingPivotRetainsRadiusAcrossReopen() throws {
        let arc = CompassArc(pivot: CGPoint(x: 80, y: 120), radius: 48, start: 0, sweep: 2 * .pi)
        let circle = arc.shape(settings: ToolSettings())
        let moved = circle.movingVertex(at: 0, to: CGPoint(x: 200, y: 300))
        let restored = try JSONDecoder().decode(PageShape.self, from: JSONEncoder().encode(moved))
        XCTAssertEqual(restored.compass?.radius, 48)
        XCTAssertEqual(restored.editableVertexHandles, [CGPoint(x: 200, y: 300), CGPoint(x: 248, y: 300)])
        XCTAssertEqual(restored.movingVertex(at: 1, to: CGPoint(x: 200, y: 310)).compass?.radius, 10)
        XCTAssertEqual(circle.compass?.pivot, arc.pivot)
    }

    func testIndependentArcEndsAndTransform() throws {
        let arc = CompassArc(pivot: .zero, radius: 30, start: 0, sweep: .pi)
        let edited = arc.moving(3, to: CGPoint(x: 0, y: 90))
        XCTAssertEqual(edited.sweep, .pi / 2, accuracy: 0.0001)
        XCTAssertEqual(edited.radius, 30)
        let turned = try XCTUnwrap(edited.transformed(CGAffineTransform(scaleX: 2, y: 2).rotated(by: .pi / 2)))
        XCTAssertEqual(turned.radius, 60, accuracy: 0.001)
        XCTAssertEqual(turned.point(at: 1).x, -60, accuracy: 0.001)
    }
}
