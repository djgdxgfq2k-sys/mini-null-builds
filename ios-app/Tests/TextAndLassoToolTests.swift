import XCTest
import PencilKit
import UIKit
@testable import NullMini

@MainActor final class TextAndLassoToolTests: XCTestCase {
    private func box() -> TextBox { TextBox(text: "Hallo", x: 10, y: 10, width: 120, height: 60) }

    // MARK: Text format bar

    func testBoldItalicUnderlineToggleAndStayNilWhenOff() {
        var b = TextFormatting.apply(.toggleBold, to: box())
        XCTAssertEqual(b.bold, true)
        b = TextFormatting.apply(.toggleUnderline, to: b); XCTAssertEqual(b.underline, true)
        b = TextFormatting.apply(.toggleItalic, to: b); XCTAssertEqual(b.italic, true)
        b = TextFormatting.apply(.toggleBold, to: b); XCTAssertNil(b.bold, "off is stored as nil like the rest of the model")
        XCTAssertEqual(TextFormatState(box: b), TextFormatState(fontFamily: nil, fontSize: 20, bold: false, italic: true, underline: true, textColor: nil, alignment: .left, isSticky: false))
    }
    func testFormatBarFallsBackToDefaultsWhenOwnerIsGone() {
        let center = TextFormatCenter.shared
        var performed = 0
        autoreleasepool {
            let owner = NSObject()
            center.activate(owner: owner, state: TextFormatState(box: box()), perform: { _ in performed += 1 })
            XCTAssertTrue(center.hasActiveBox)
        }
        center.send(.toggleBold)
        XCTAssertEqual(performed, 0, "stale perform must not swallow actions")
        XCTAssertFalse(center.hasActiveBox)
        XCTAssertEqual(center.defaults.bold, true)
        center.send(.toggleBold)
    }
    func testSecondPageTakingOverResignsTheFirst() {
        let center = TextFormatCenter.shared
        let first = NSObject(), second = NSObject()
        var resigned = false
        center.activate(owner: first, state: TextFormatState(box: box()), perform: { _ in }, resign: { resigned = true })
        center.activate(owner: second, state: TextFormatState(box: box()), perform: { _ in })
        XCTAssertTrue(resigned)
        center.deactivate(owner: first)
        XCTAssertTrue(center.hasActiveBox, "the first page must not clear the second page's state")
        center.deactivate(owner: second)
        XCTAssertFalse(center.hasActiveBox)
    }
    func testEraserAutoDeselectReturnsToPreviousNonEraserTool() {
        var history = PencilToolHistory()
        history.record(from: .pen, to: .marker)
        history.record(from: .marker, to: .eraser)
        XCTAssertEqual(history.lastNonEraser, .marker)
        XCTAssertEqual(EraserAutoDeselect.next(autoDeselect: true, current: .eraser, history: history), .marker)
        XCTAssertNil(EraserAutoDeselect.next(autoDeselect: false, current: .eraser, history: history))
        XCTAssertNil(EraserAutoDeselect.next(autoDeselect: true, current: .pen, history: history))
        XCTAssertEqual(EraserAutoDeselect.next(autoDeselect: true, current: .eraser, history: PencilToolHistory()), .pen)
    }
    func testSizeStepsClampBetweenTenAndSeventyTwo() {
        var b = box()
        b = TextFormatting.apply(.sizeStep(2), to: b); XCTAssertEqual(b.fontSize, 22)
        b = TextFormatting.apply(.setSize(500), to: b); XCTAssertEqual(b.fontSize, TextFormatting.maxSize)
        b = TextFormatting.apply(.sizeStep(-1000), to: b); XCTAssertEqual(b.fontSize, TextFormatting.minSize)
    }
    func testFontColourAndAlignment() {
        var b = TextFormatting.apply(.fontFamily("serif"), to: box()); XCTAssertEqual(b.fontName, "serif")
        b = TextFormatting.apply(.textColor("#FF0000"), to: b); XCTAssertEqual(b.textColor, "#FF0000")
        b = TextFormatting.apply(.alignment(.center), to: b); XCTAssertEqual(b.alignment, .center)
        b = TextFormatting.apply(.alignment(.left), to: b); XCTAssertNil(b.alignment)
        XCTAssertEqual(TextFormatting.familyTitle("mono"), "Monospace")
        XCTAssertEqual(TextFormatting.nextAlignment(after: .right), .left)
    }
    func testDefaultsAreAppliedToNewBoxesButNotToStickyNotes() {
        var state = TextFormatState(); state.bold = true; state.fontSize = 30; state.alignment = .right; state.textColor = "#112233"
        var fresh = box(); TextFormatting.applyDefaults(state, to: &fresh)
        XCTAssertEqual(fresh.bold, true); XCTAssertEqual(fresh.fontSize, 30); XCTAssertEqual(fresh.alignment, .right); XCTAssertEqual(fresh.textColor, "#112233")
        var sticky = TextBox(text: "", x: 0, y: 0, width: 100, height: 100, color: "#FFE36E"); TextFormatting.applyDefaults(state, to: &sticky)
        XCTAssertNil(sticky.bold)
    }
    func testCentreSendsToTheActiveBoxElseEditsDefaults() {
        let center = TextFormatCenter()
        center.send(.toggleUnderline)
        XCTAssertTrue(center.defaults.underline); XCTAssertFalse(center.hasActiveBox)
        let owner = NSObject(); var received: [TextFormatAction] = []
        center.activate(owner: owner, state: TextFormatState(bold: true), perform: { received.append($0) })
        XCTAssertTrue(center.hasActiveBox); XCTAssertTrue(center.shown.bold)
        center.send(.toggleItalic)
        XCTAssertEqual(received, [.toggleItalic]); XCTAssertFalse(center.defaults.italic)
        center.deactivate(owner: NSObject()); XCTAssertTrue(center.hasActiveBox, "another owner cannot clear it")
        center.deactivate(owner: owner); XCTAssertFalse(center.hasActiveBox)
    }

    // MARK: Eraser and palette defaults

    func testGoodnotesEraserAndPaletteDefaults() {
        let settings = ToolSettings()
        XCTAssertTrue(settings.eraserFilters.pen); XCTAssertTrue(settings.eraserFilters.pencil); XCTAssertTrue(settings.eraserFilters.tape)
        XCTAssertFalse(settings.eraserFilters.marker, "the highlighter is not erased by default")
        XCTAssertTrue(settings.eraserAutoDeselect)
        XCTAssertEqual(Theme.inks.count, 7)
        XCTAssertEqual(Set(Theme.inks).count, 7)
        XCTAssertEqual(Theme.inks[3], "#FEFDFE", "existing slot positions stay put")
    }

    // MARK: Lasso with a finger and share

    func testTouchDownIsRecoveredFromThePanThreshold() {
        let down = LassoSelection.touchDown(location: CGPoint(x: 110, y: 58), translation: CGPoint(x: 10, y: -2))
        XCTAssertEqual(down, CGPoint(x: 100, y: 60))
    }
    func testRectangleFromTouchDownSelectsAStrokeThatStartsAtTheCorner() {
        let stroke = StrokeFactory.stroke(points: [CGPoint(x: 100, y: 100), CGPoint(x: 140, y: 100)], color: .black, width: 2)
        let drawing = PKDrawing(strokes: [stroke])
        // The pan only began 10 pt after the touch; starting the rectangle there would cut the stroke's first quarter.
        let late = LassoSelection.rectangle(from: CGPoint(x: 110, y: 90), to: CGPoint(x: 150, y: 110))
        let down = LassoSelection.rectangle(from: LassoSelection.touchDown(location: CGPoint(x: 110, y: 90), translation: CGPoint(x: 10, y: 0)), to: CGPoint(x: 150, y: 110))
        XCTAssertEqual(LassoSelection.indices(in: drawing, polygon: down, rectangular: true), IndexSet([0]))
        XCTAssertNotEqual(LassoSelection.polygonPath(late).boundingBoxOfPath, LassoSelection.polygonPath(down).boundingBoxOfPath)
    }
    func testSharedSelectionIsWrittenAsPNGFile() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { ctx in UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        let url = try XCTUnwrap(LassoSelection.writePNG(image))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(url.pathExtension, "png")
        let data = try Data(contentsOf: url)
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "PNG signature")
    }
}
