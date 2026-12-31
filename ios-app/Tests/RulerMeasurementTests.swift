import XCTest
import PencilKit
@testable import NullMini

@MainActor final class RulerMeasurementTests: XCTestCase {
    func testSetSquareAndAngleDetents() {
        let ruler = RulerState()
        ruler.triangle = true
        ruler.angle = 0.41
        XCTAssertEqual(ruler.edges.count, 3)
        let a = ruler.edges[1].1, b = ruler.edges[2].1
        XCTAssertEqual(a.dx * b.dx + a.dy * b.dy, 0, accuracy: 0.0001)
        XCTAssertEqual(RulerState.settled(.pi / 6 + 0.01, step: 30), .pi / 6, accuracy: 0.001)
    }

    func testLengthAtDifferentZoom() throws {
        for zoom: CGFloat in [1, 3] {
            let ruler = RulerState()
            ruler.visible = true
            ruler.center = CGPoint(x: 100, y: 100 * zoom - RulerState.height / 2)
            let raw = StrokeFactory.stroke(points: [CGPoint(x: 10, y: 99), CGPoint(x: 110, y: 101)], color: .black, width: 2)
            let stroke = try XCTUnwrap(ruler.snapped(raw, toWindow: { CGPoint(x: $0.x * zoom, y: $0.y * zoom) },
                fromWindow: { CGPoint(x: $0.x / zoom, y: $0.y / zoom) }))
            let a = try XCTUnwrap(stroke.path.first).location
            let b = try XCTUnwrap(stroke.path.last).location
            XCTAssertEqual(b.x - a.x, 100, accuracy: 0.001)
            XCTAssertEqual(a.y, 100, accuracy: 0.001)
            XCTAssertEqual(b.y, 100, accuracy: 0.001)
        }
    }
}
