import XCTest
import PencilKit
@testable import NullMini

@MainActor final class ShapeTransformTests: XCTestCase {
    private func triangleStroke() -> PKStroke {
        let points = GeometricShape.triangle.points(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 180, y: 140), samples: [])
        return StrokeFactory.stroke(points: points, color: .red, width: 3)
    }

    func testRotationAndNumericSizingKeepSharedEndpointsAndStyles() throws {
        let a = CGPoint(x: 20, y: 20), b = CGPoint(x: 120, y: 20), c = CGPoint(x: 120, y: 70)
        func edge(_ p: CGPoint, _ q: CGPoint, color: String) -> PageShape {
            PageShape(kind: .freehand, vertices: [PageShapePoint(p), PageShapePoint(q)], closed: false,
                      strokeColor: color, strokeWidth: 3)
        }
        let first = edge(a, b, color: "#FF0000"), second = edge(b, c, color: "#0000FF")
        let page = [first, second]
        let selection = ShapeConnections(page, selecting: first.id)
        let center = selection.transformCenter
        let rotated = selection.dragged(from: CGPoint(x: center.x + 30, y: center.y),
                                         to: CGPoint(x: center.x, y: center.y + 30), rotating: true)
        XCTAssertEqual(rotated.members[0].cgPoints[0].x, rotated.members[0].cgPoints[1].x, accuracy: 0.001)
        let resized = rotated.setting(.side(0), to: 62.5, on: first.id).applying(to: page)
        XCTAssertEqual(resized[0].vertices.last, resized[1].vertices.first)
        XCTAssertEqual(try XCTUnwrap(ShapeMeasure.side(0).value(in: resized[0])), 62.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(ShapeMeasure.side(0).value(in: resized[1])), 31.25, accuracy: 0.001)
        XCTAssertEqual(resized.map(\.strokeColor), page.map(\.strokeColor))
        XCTAssertEqual(resized.map(\.strokeWidth), page.map(\.strokeWidth))
        XCTAssertEqual(resized.map(\.id), page.map(\.id))
    }

    func testDragScalesProportionallyAndRoundedRectangleRotatesWithItsCorners() throws {
        let shape = try XCTUnwrap(PageShape.fromGeometric(kind: .roundedRectangle, start: CGPoint(x: 100, y: 100),
                                                           end: CGPoint(x: 200, y: 140), samples: [], settings: ToolSettings()))
        let selected = ShapeConnections([shape], selecting: shape.id)
        let rotated = selected.setting(.angle, to: 90, on: shape.id)
        let center = rotated.transformCenter
        let doubled = rotated.dragged(from: CGPoint(x: center.x, y: center.y - 20),
                                      to: CGPoint(x: center.x, y: center.y - 40), rotating: false)
        let result = try XCTUnwrap(doubled.members.first)
        XCTAssertEqual(try XCTUnwrap(ShapeMeasure.width.value(in: result)), PenWidthModel.mm(points: 80), accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(ShapeMeasure.height.value(in: result)), PenWidthModel.mm(points: 200), accuracy: 0.001)
        XCTAssertNil(ShapeMeasure.side(0).value(in: result))
    }

    func testDimensionsAcceptGermanDecimalAndRejectDegenerateValues() {
        XCTAssertEqual(ShapeMeasure.width.parse(" 42,75 "), 42.75)
        XCTAssertEqual(ShapeMeasure.angle.parse("-90"), -90)
        for invalid in ["", "-1", "0", "nan", "inf", "42,5,8", "3001"] {
            XCTAssertNil(ShapeMeasure.width.parse(invalid))
        }
        XCTAssertNil(ShapeMeasure.angle.parse("361"))
    }

    func testPreviewOnlyConsumesRecognizedInkAndRejectsChangedSource() throws {
        var triangle = triangleStroke()
        triangle.transform = CGAffineTransform(translationX: 100, y: 60)
        let dot = StrokeFactory.stroke(points: [.zero, CGPoint(x: 1, y: 1)], color: .black, width: 1)
        let drawing = PKDrawing(strokes: [dot, triangle])
        let preview = try XCTUnwrap(ShapeConversion(drawing: drawing, selection: IndexSet(integersIn: 0..<2)))
        XCTAssertEqual(preview.skipped, 1)
        XCTAssertEqual(preview.shapes.count, 1)
        XCTAssertEqual(preview.shapes.first?.kind, .triangle)
        XCTAssertGreaterThan(try XCTUnwrap(preview.shapes.first?.bounds.minX), 90)
        XCTAssertEqual(drawing.strokes.count, 2)
        XCTAssertEqual(preview.removingSource(from: drawing)?.strokes.count, 1)
        XCTAssertNil(preview.removingSource(from: PKDrawing(strokes: [triangle, dot])))
        XCTAssertNil(ShapeConversion(drawing: drawing, selection: IndexSet(integer: 0)))
    }

    func testConversionAndDimensionChangesUndoBackToInk() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = NotebookPage()
        let drawing = PKDrawing(strokes: [triangleStroke()])
        try DrawingDisk.save(drawing, directory: directory, page: page.id)
        let commands = CanvasCommands()
        let coordinator = CanvasSurface.Coordinator(page: page, directory: directory, commands: commands)
        let view = PageViewport(page: page, directory: directory)
        let manager = try XCTUnwrap(view.canvas.undoManager)
        // Use explicit transactions in this synchronous test. Do not close Foundation's
        // run-loop-managed groups manually, which leaves an outstanding automatic close.
        manager.groupsByEvent = false
        coordinator.attach(view)
        var tools = ToolSettings()
        tools.tool = .lasso
        coordinator.configure(tools)
        let original = commands.snapshot()
        let proposal = try XCTUnwrap(ShapeConversion(drawing: original, selection: IndexSet(integer: 0)))
        XCTAssertEqual(view.lasso.convertGeometry?(proposal), true)
        XCTAssertEqual(commands.canvasUndoDepth, 1)
        XCTAssertTrue(commands.snapshot().strokes.isEmpty)
        let shape = try XCTUnwrap(view.pageShapes.first)
        XCTAssertEqual(view.shapeOverlay.selectedID, shape.id)
        XCTAssertEqual(manager.groupingLevel, 0)
        manager.beginUndoGrouping()
        view.shapeOverlay.applyDimension(.angle, value: 30)
        manager.endUndoGrouping()
        manager.beginUndoGrouping()
        view.shapeOverlay.applyDimension(.side(0), value: 50)
        manager.endUndoGrouping()
        XCTAssertEqual(try XCTUnwrap(ShapeMeasure.side(0).value(in: view.pageShapes[0])), 50, accuracy: 0.001)
        commands.undo()
        commands.undo()
        XCTAssertEqual(view.pageShapes, [shape])
        commands.undo()
        XCTAssertTrue(view.pageShapes.isEmpty)
        XCTAssertEqual(commands.snapshot().dataRepresentation(), original.dataRepresentation())
        commands.redo()
        XCTAssertTrue(commands.snapshot().strokes.isEmpty)
        XCTAssertEqual(view.pageShapes, [shape])
    }
}
