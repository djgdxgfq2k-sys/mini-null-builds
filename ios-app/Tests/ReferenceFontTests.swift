import XCTest
import SwiftUI
import UIKit
@testable import NullMini

final class ReferenceFontTests: XCTestCase {
    func testFallsBackToTheSystemFontWithoutTheFiles() {
        XCTAssertFalse(ReferenceFont.register(in: Bundle(for: ReferenceFontTests.self)))
        let font: UIFont = ReferenceFont.uiFont(size: 15, weight: .medium, available: false)
        XCTAssertEqual(font.pointSize, 15)
        XCTAssertEqual(font.fontName, UIFont.systemFont(ofSize: 15, weight: .medium).fontName)
        XCTAssertNotEqual(ReferenceFont.tracking(for: 15, available: false), 0)
        XCTAssertEqual(ReferenceFont.tracking(for: 15, available: true), 0)
    }

    func testWeightsMapToTheThreeShippedFaces() {
        XCTAssertEqual(ReferenceFont.postScriptName(for: .regular), "Roobert-Regular")
        XCTAssertEqual(ReferenceFont.postScriptName(for: .medium), "Roobert-Medium")
        XCTAssertEqual(ReferenceFont.postScriptName(for: .semibold), "Roobert-SemiBold")
        XCTAssertEqual(ReferenceFont.postScriptName(for: .bold), "Roobert-SemiBold")
        XCTAssertEqual(ReferenceFont.uiWeight(Font.Weight.medium), UIFont.Weight.medium)
        XCTAssertEqual(ReferenceFont.uiWeight(Font.Weight.light), UIFont.Weight.regular)
    }

    func testBundledFontsResolveByPostScriptName() throws {
        // Never crashes with or without the local-only files.
        let font: UIFont = UIFont.reference(17, .semibold)
        XCTAssertEqual(font.pointSize, 17)
        try XCTSkipIf(!ReferenceFont.isAvailable, "Roobert is kept on the local PC only")
        XCTAssertEqual(font.fontName, "Roobert-SemiBold")
        XCTAssertEqual(UIFont.reference(15).fontName, "Roobert-Regular")
        XCTAssertEqual(UIFont.reference(32, .medium).fontName, "Roobert-Medium")
    }
}
