import XCTest
import UIKit
@testable import NullMini

final class ZoomAndShapeCleanupTests: XCTestCase {
    func testFitWidthUsesWidthOnlyAndClamps() {
        XCTAssertEqual(DefaultZoom.fitWidth(boundsWidth: 1000, contentWidth: 952), 1, accuracy: 0.0001)
        XCTAssertEqual(DefaultZoom.fitWidth(boundsWidth: 548, contentWidth: 500), 1, accuracy: 0.0001)
        XCTAssertEqual(DefaultZoom.fitWidth(boundsWidth: 10_000, contentWidth: 100), DefaultZoom.openingMaximum)
        XCTAssertEqual(DefaultZoom.fitWidth(boundsWidth: 30, contentWidth: 600), DefaultZoom.absoluteMinimum)
        XCTAssertEqual(DefaultZoom.fitWidth(boundsWidth: 0, contentWidth: 600), 1)
        XCTAssertEqual(DefaultZoom.fitWidth(boundsWidth: 800, contentWidth: 0), 1)
    }

    func testMinimumZoomIsTheFitAndFitDetection() {
        XCTAssertEqual(DefaultZoom.minimumZoom(fit: 1.3), 1.3, accuracy: 0.0001)
        XCTAssertEqual(DefaultZoom.minimumZoom(fit: 0.01), DefaultZoom.absoluteMinimum)
        XCTAssertTrue(DefaultZoom.isAtFit(1.001, fit: 1))
        XCTAssertFalse(DefaultZoom.isAtFit(1.5, fit: 1))
    }

    func testNearlyHorizontalLineSnapsFlat() throws {
        let tilted = (0...40).map { i in CGPoint(x: 400 + CGFloat(i) * 10, y: 742 + CGFloat(i) * 5 / 40) }
        let line = try XCTUnwrap(ShapeRecognition.recognize(tilted))
        XCTAssertFalse(line.closed)
        XCTAssertEqual(line.points.count, 2)
        XCTAssertEqual(line.points[0].y, line.points[1].y, accuracy: 0.001)
        XCTAssertEqual(hypot(line.points[1].x - line.points[0].x, 0), 400, accuracy: 1)
    }

    func testClearlyDiagonalLineIsNotSnapped() throws {
        let diagonal = (0...40).map { i in CGPoint(x: 100 + CGFloat(i) * 5, y: 100 + CGFloat(i) * 3) }
        let line = try XCTUnwrap(ShapeRecognition.recognize(diagonal))
        XCTAssertNotEqual(line.points[0].y, line.points[1].y, accuracy: 1)
        XCTAssertNotEqual(line.points[0].x, line.points[1].x, accuracy: 1)
    }

    func testRoughCircleBecomesCircle() throws {
        let rough = (0..<48).map { i -> CGPoint in
            let t = CGFloat(i) / 48 * 2 * .pi
            return CGPoint(x: 300 + 43 * cos(t), y: 400 + 40 * sin(t))
        } + [CGPoint(x: 343, y: 400)]
        let shape = try XCTUnwrap(ShapeRecognition.recognize(rough))
        XCTAssertTrue(shape.closed)
        let xs = shape.points.map(\.x), ys = shape.points.map(\.y)
        let width = xs.max()! - xs.min()!, height = ys.max()! - ys.min()!
        XCTAssertEqual(width, height, accuracy: 1.5)
    }

    func testRoughRectangleBecomesAxisAligned() throws {
        let corners = [CGPoint(x: 560, y: 580), CGPoint(x: 700, y: 584), CGPoint(x: 697, y: 700), CGPoint(x: 562, y: 697), CGPoint(x: 560, y: 580)]
        var pts: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for step in 0..<20 { let t = CGFloat(step) / 20; pts.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)) }
        }
        pts.append(corners[4])
        let box = try XCTUnwrap(ShapeRecognition.recognize(pts))
        XCTAssertTrue(box.closed)
        XCTAssertEqual(box.points.count, 5)
        XCTAssertEqual(box.points[0].y, box.points[1].y, accuracy: 0.001)
        XCTAssertEqual(box.points[1].x, box.points[2].x, accuracy: 0.001)
        XCTAssertEqual(box.points[2].y, box.points[3].y, accuracy: 0.001)
        XCTAssertEqual(box.points[3].x, box.points[0].x, accuracy: 0.001)
    }

    func testRotatedRectangleKeepsItsAngle() {
        let a = CGFloat.pi / 5
        func rot(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * cos(a) - p.y * sin(a), y: p.x * sin(a) + p.y * cos(a)) }
        let base = [CGPoint(x: 0, y: 0), CGPoint(x: 120, y: 0), CGPoint(x: 120, y: 70), CGPoint(x: 0, y: 70), CGPoint(x: 0, y: 0)].map(rot)
        let shape = RecognizedShape(points: base, closed: true)
        XCTAssertEqual(ShapeCleanup.axisAlignedRectangle(shape).points, base)
    }
}
