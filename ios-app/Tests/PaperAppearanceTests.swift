import XCTest
import UIKit
@testable import NullMini

final class PaperAppearanceTests: XCTestCase {
    func testPaperConversionOnlyWhenNeeded() {
        XCTAssertFalse(PaperAppearance.original.inverted(source: .white, systemDark: true))
        XCTAssertTrue(PaperAppearance.automatic.inverted(source: .white, systemDark: true))
        XCTAssertFalse(PaperAppearance.automatic.inverted(source: .black, systemDark: true))
        XCTAssertTrue(PaperAppearance.light.inverted(source: .black, systemDark: true))
        XCTAssertTrue(PaperAppearance.dark.inverted(source: .white, systemDark: false))
        XCTAssertNotEqual(PaperAppearance.key("a"), PaperAppearance.key("b"))
    }
}
