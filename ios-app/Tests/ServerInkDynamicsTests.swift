import XCTest
import PencilKit
@testable import NullMini

final class ServerInkDynamicsTests: XCTestCase {
    private func parse(_ extras: [String: Any]) throws -> ServerInkFrame {
        let points: [[Double]] = [[12, 31, 0, 0.26, 1], [16, 29, 0.018, 0.7, 1.25], [19, 30, 0.044, 0.33, 1]]
        var stroke = extras
        stroke["pts"] = points
        let payload: [String: Any] = ["type": "ink_strokes", "target_page_id": "page-a", "strokes": [stroke]]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(ServerInkDecoder.parse(json))
    }

    func testPencilTiltPressureAndVelocity() throws {
        let frame = try parse(["altitude": [0.97, 1.03, 1.09], "azimuth": [0.78, 0.81, 0.84],
                               "velocity": [175.0, 241.0, 92.0]])
        XCTAssertEqual(frame.targetPageID, "page-a")
        XCTAssertEqual(frame.strokes[0].points[1].velocity, 241)
        let stroke = try XCTUnwrap(ServerInkDecoder.strokes(from: frame).first)
        let point = try XCTUnwrap(stroke.path.first)
        XCTAssertEqual(point.force, 0.26, accuracy: 0.01)
        XCTAssertEqual(point.altitude, 0.97, accuracy: 0.01)
        XCTAssertEqual(point.azimuth, 0.78, accuracy: 0.01)
        XCTAssertEqual(stroke.path.last?.timeOffset ?? 0, 0.044, accuracy: 0.002)
    }

    func testIncompletePencilArraysPreserveLegacyPoints() throws {
        let frame = try parse(["altitude": [0.9], "velocity": [0, -1, 0]])
        XCTAssertEqual(frame.strokes.first?.points.count, 3)
        let point = frame.strokes[0].points[1]
        XCTAssertNil(point.velocity)
        XCTAssertEqual(point.azimuth, 0)
        XCTAssertEqual(point.altitude, .pi / 2)
    }

    func testRotatedPageAzimuthTracksDisplayTransform() throws {
        let frame = try parse(["azimuth": [0.7, 0.7, 0.7], "altitude": [1.0, 1.0, 1.0]])
        let transform = ServerInkDecoder.displayToNative(quarterTurns: 1, nativeSize: CGSize(width: 595, height: 842))
        let strokes = ServerInkDecoder.strokes(from: frame, pageTransform: transform)
        let point = try XCTUnwrap(strokes.first?.path.first)
        // PencilKit can return the equivalent signed angle after quantization.
        let expected = 0.7 - CGFloat.pi / 2
        let delta = point.azimuth - expected
        XCTAssertEqual(atan2(sin(delta), cos(delta)), 0, accuracy: 0.01)
    }
}
