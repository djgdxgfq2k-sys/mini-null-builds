import XCTest
import PencilKit
import UIKit
@testable import NullMini

@MainActor final class SchoolUseP0Tests: XCTestCase {
    func testPerToolColorAndWidthMemorySurvivesToolSwitches() {
        var settings = ToolSettings()
        settings.tool = .pen
        settings.color = "display-p3:#E04E47"
        settings.width = 2.5

        settings.tool = .marker
        XCTAssertEqual(settings.color, "display-p3:#EFCB4A")
        settings.color = "display-p3:#6FC35D"
        settings.width = 4.0

        settings.tool = .eraser
        settings.tool = .pen
        XCTAssertEqual(settings.color, "display-p3:#E04E47")
        XCTAssertEqual(settings.width, 2.5, accuracy: 0.001)

        settings.tool = .marker
        XCTAssertEqual(settings.color, "display-p3:#6FC35D")
        XCTAssertEqual(settings.width, 4.0, accuracy: 0.001)
    }

    func testPageImagePersistenceCropAndUndo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let sample = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 80)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
        }
        let page = NotebookPage()
        let view = PageViewport(page: page, directory: root)
        view.insertImage(sample)
        XCTAssertEqual(view.pageImages.count, 1)
        let loaded = try PageImageDisk.load(root, page.id)
        XCTAssertEqual(loaded.count, 1)

        var cropped = loaded[0]
        let originalWidth = cropped.width
        cropped.applySubCrop(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))
        XCTAssertEqual(cropped.width, originalWidth * 0.5, accuracy: 0.5)
        XCTAssertTrue(cropped.isCropped)

        view.canvas.undoManager?.undo()
        XCTAssertTrue(view.pageImages.isEmpty)
        view.canvas.undoManager?.redo()
        XCTAssertEqual(view.pageImages.count, 1)
    }

    func testLassoScaleRotateAndCrossPagePaste() {
        let stroke = StrokeFactory.stroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 50, y: 10)], color: .black, width: 2)
        let drawing = PKDrawing(strokes: [stroke])
        let center = CGPoint(x: 30, y: 10)
        let scaled = LassoSelection.scaledAndRotated(drawing, IndexSet([0]), around: center, scale: 2.0, angle: 0)
        XCTAssertEqual(scaled.strokes[0].renderBounds.width, drawing.strokes[0].renderBounds.width * 2, accuracy: 2.0)

        let rotated = LassoSelection.scaledAndRotated(drawing, IndexSet([0]), around: center, scale: 1.0, angle: .pi / 2)
        XCTAssertGreaterThan(rotated.strokes[0].renderBounds.height, rotated.strokes[0].renderBounds.width)

        let (targetDrawing, pastedIndices) = LassoSelection.pasted(drawing, into: PKDrawing(), centeredAt: CGPoint(x: 200, y: 300))
        XCTAssertEqual(pastedIndices, IndexSet([0]))
        XCTAssertEqual(targetDrawing.strokes[0].renderBounds.midX, 200, accuracy: 2.0)
        XCTAssertEqual(targetDrawing.strokes[0].renderBounds.midY, 300, accuracy: 2.0)
    }

    func testTextBoxContrastStylingAndUndo() throws {
        let darkPaperBox = TextBox(text: "Notiz", x: 10, y: 10, width: 120, height: 40)
        XCTAssertTrue(darkPaperBox.resolvedTextColor(paperColor: "#1B1C1C").isLight)
        XCTAssertFalse(darkPaperBox.resolvedTextColor(paperColor: "#FFFFFF").isLight)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage()
        let view = PageViewport(page: page, directory: root)
        view.addStickyNote()
        XCTAssertEqual(view.snapshotTexts().count, 1)
        view.canvas.undoManager?.undo()
        XCTAssertEqual(view.snapshotTexts().count, 0)
        view.canvas.undoManager?.redo()
        XCTAssertEqual(view.snapshotTexts().count, 1)
    }

    func testPortableStrokesDecodeIntoEditableDrawing() throws {
        let json = """
        {"version":1,"coordinateSpace":"pdf_pt","strokes":[{"tool":"highlighter","color":"#F7CA1D","width":12,"opacity":0.5,"points":[{"x":10,"y":20},{"x":80,"y":20}]}]}
        """
        let drawing = try PortableStrokes.decode(Data(json.utf8))
        XCTAssertEqual(drawing.strokes.count, 1)
        XCTAssertEqual(drawing.strokes[0].ink.inkType, .marker)
    }
}
