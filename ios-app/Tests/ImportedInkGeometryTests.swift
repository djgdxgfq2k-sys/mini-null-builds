import XCTest
import UIKit
@testable import NullMini

final class ImportedInkGeometryTests: XCTestCase {
    func testWidthInterpolationAndScale() throws {
        let line = OriginalInk.densified([.init(point: .zero, radius: 1), .init(point: CGPoint(x: 4, y: 0), radius: 3)])
        XCTAssertEqual(line[1].radius, 2)
        let stroke = try XCTUnwrap(OriginalInk.editableStroke(line, offset: CGAffineTransform(scaleX: 2, y: 2), color: .yellow, marker: true, variable: false, date: Date()))
        XCTAssertEqual(stroke.path[1].size.width, 8)
        XCTAssertLessThan(stroke.ink.color.cgColor.alpha, 1)
    }
}
