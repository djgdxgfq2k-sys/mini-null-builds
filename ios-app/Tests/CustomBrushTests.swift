import XCTest
import PencilKit
@testable import NullMini

final class CustomBrushTests: XCTestCase {
    func testBrushRoundTripChangesNewSamplesOnly() throws {
        var settings = ToolSettings()
        settings.penStyle = .brush
        let old = PenPreviewInk.strokes(settings)
        let previous = old.flatMap { $0.path.map(\.opacity) }
        let style = PenQuickStyle(color: "#000000", width: 3, style: .brush, name: "Kreide", exponent: 2, grain: 1)
        let copy = try JSONDecoder().decode(PenQuickStyle.self, from: JSONEncoder().encode(style))
        copy.apply(to: &settings)
        XCTAssertTrue(settings.customNib)
        XCTAssertTrue(PenPreviewInk.strokes(settings).flatMap { $0.path.map(\.opacity) }.contains { $0 < 0.9 })
        XCTAssertEqual(old.flatMap { $0.path.map(\.opacity) }, previous)
    }
}
