import XCTest
import PencilKit
import UIKit
@testable import NullMini

/// Draw and hold returns ideal standard shapes. The wobble is deterministic.
@MainActor final class ShapeSnappingTests: XCTestCase {
    /// Walks the outline with a smooth wobble of `amount` points.
    private func drawn(_ corners: [CGPoint], wobble amount: CGFloat = 3, turn: CGFloat = 0, keep: Double = 1) -> [CGPoint] {
        var result: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for step in 0..<30 {
                let t = CGFloat(step) / 30
                result.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        if let last = corners.last { result.append(last) }
        let used = Int(Double(result.count) * keep)
        return result.prefix(used).enumerated().map { i, p -> CGPoint in
            let x = p.x + amount * sin(CGFloat(i) * 0.35), y = p.y + amount * cos(CGFloat(i) * 0.27)
            return CGPoint(x: 300 + x * cos(turn) - y * sin(turn), y: 300 + x * sin(turn) + y * cos(turn))
        }
    }
    private func ring(_ sides: Int, radius: CGFloat, phase: CGFloat) -> [CGPoint] {
        (0...sides).map { i in
            let a = phase + CGFloat(i % sides) * 2 * .pi / CGFloat(sides)
            return CGPoint(x: radius * cos(a), y: radius * sin(a))
        }
    }
    private func sides(_ shape: RecognizedShape) -> [CGFloat] {
        zip(shape.points, shape.points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
    }
    private let square = [CGPoint(x: -80, y: -80), CGPoint(x: 80, y: -78), CGPoint(x: 78, y: 82), CGPoint(x: -82, y: 80), CGPoint(x: -80, y: -80)]

    private func assertRegular(_ input: [CGPoint], _ kind: RecognizedShape.Kind, corners: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let shape = try XCTUnwrap(ShapeRecognition.recognize(input), file: file, line: line)
        XCTAssertEqual(shape.kind, kind, file: file, line: line)
        XCTAssertEqual(shape.points.count, corners + 1, file: file, line: line)
        let lengths = sides(shape)
        XCTAssertEqual(lengths.min() ?? 0, lengths.max() ?? 1, accuracy: 0.5, file: file, line: line)
    }

    func testWobblyRotatedAndUnclosedPolygonsBecomeRegular() throws {
        try assertRegular(drawn(square), .square, corners: 4)
        try assertRegular(drawn(square, turn: 0.2), .square, corners: 4)
        try assertRegular(drawn(square, keep: 0.93), .square, corners: 4)
        try assertRegular(drawn(ring(3, radius: 110, phase: -.pi / 2)), .triangle, corners: 3)
        try assertRegular(drawn(ring(5, radius: 110, phase: -.pi / 2 + 0.1)), .pentagon, corners: 5)
        try assertRegular(drawn(ring(6, radius: 110, phase: 0.08)), .hexagon, corners: 6)
        let upright = try XCTUnwrap(ShapeRecognition.recognize(drawn(square, turn: 0.2)))
        XCTAssertEqual(upright.points[0].y, upright.points[1].y, accuracy: 0.001, "a slight tilt is levelled")
        let diamond = try XCTUnwrap(ShapeRecognition.recognize(drawn(square, turn: .pi / 4)))
        XCTAssertEqual(diamond.points[0].x, diamond.points[2].x, accuracy: 0.5, "a square on its corner stays on its corner")
    }

    func testWobblyUnclosedCircleBecomesACircle() throws {
        let circle = drawn(ring(60, radius: 90, phase: 0.4), keep: 0.94)
        let shape = try XCTUnwrap(ShapeRecognition.recognize(circle))
        XCTAssertEqual(shape.kind, .circle)
        let xs = shape.points.map(\.x), ys = shape.points.map(\.y)
        XCTAssertEqual(xs.max()! - xs.min()!, ys.max()! - ys.min()!, accuracy: 0.5)
        XCTAssertEqual(xs.max()! - xs.min()!, 180, accuracy: 12)
    }

    func testParabolasOpenInAllFourDirections() throws {
        for (horizontal, sign) in [(false, CGFloat(1)), (false, CGFloat(-1)), (true, CGFloat(1)), (true, CGFloat(-1))] {
            let input = (0...60).map { i -> CGPoint in
                let u = CGFloat(i - 30) * 3
                let v = sign * u * u / 70 + 2 * sin(CGFloat(i) * 0.4)
                return horizontal ? CGPoint(x: 300 + v, y: 300 + u) : CGPoint(x: 300 + u, y: 300 + v)
            }
            let shape = try XCTUnwrap(ShapeRecognition.recognize(input))
            XCTAssertEqual(shape.kind, .parabola)
            let start = shape.points[0], end = shape.points[shape.points.count - 1], vertex = shape.points[shape.points.count / 2]
            if horizontal {
                XCTAssertEqual(start.x, end.x, accuracy: 0.001)
                XCTAssertGreaterThan((start.x - vertex.x) * sign, 50)
            } else {
                XCTAssertEqual(start.y, end.y, accuracy: 0.001)
                XCTAssertGreaterThan((start.y - vertex.y) * sign, 50)
            }
            let page = try XCTUnwrap(PageShape.fromRecognized(shape, settings: ToolSettings()))
            XCTAssertEqual(page.kind, .curve)
        }
    }

    func testLStrokeBecomesAxesWithArrows() throws {
        let input = drawn([CGPoint(x: 0, y: -150), CGPoint(x: 4, y: 0), CGPoint(x: 160, y: 5)], wobble: 2)
        let shape = try XCTUnwrap(ShapeRecognition.recognize(input))
        XCTAssertEqual(shape.kind, .axes2D)
        XCTAssertEqual(shape.points[0].x, shape.points[1].x, accuracy: 0.001)
        XCTAssertEqual(shape.points[1].y, shape.points[2].y, accuracy: 0.001)
        let page = try XCTUnwrap(PageShape.fromRecognized(shape, settings: ToolSettings()))
        XCTAssertEqual(page.arrowheadPaths.count, 2)
    }

    func testRetracedStrokeBecomesSpatialAxesThatStayEditable() throws {
        let o = CGPoint.zero
        let input = drawn([CGPoint(x: 0, y: -150), o, CGPoint(x: 160, y: 3), CGPoint(x: 2, y: 2), CGPoint(x: -80, y: 82)], wobble: 2)
        let shape = try XCTUnwrap(ShapeRecognition.recognize(input))
        XCTAssertEqual(shape.kind, .axes3D)
        let origin = shape.points[1], z = shape.points[0], y = shape.points[2], x = shape.points[4]
        XCTAssertEqual(z.x, origin.x, accuracy: 0.001); XCTAssertLessThan(z.y, origin.y - 100)
        XCTAssertEqual(y.y, origin.y, accuracy: 0.001); XCTAssertGreaterThan(y.x, origin.x + 100)
        XCTAssertEqual(origin.x - x.x, x.y - origin.y, accuracy: 0.001)
        let page = try XCTUnwrap(PageShape.fromRecognized(shape, settings: ToolSettings()))
        XCTAssertEqual(page.arrowheadPaths.count, 3)
        XCTAssertEqual(page.editableVertexHandles.count, 4, "one handle for the shared origin")
        let moved = page.movingVertex(at: 1, to: CGPoint(x: 10, y: 10))
        XCTAssertEqual(moved.cgPoints[1], moved.cgPoints[3])
        let copy = try JSONDecoder().decode(PageShape.self, from: JSONEncoder().encode(page))
        XCTAssertEqual(copy, page)
    }

    func testHandwritingIsLeftAlone() {
        let wave = (0..<60).map { i in CGPoint(x: CGFloat(i) * 4, y: 20 * sin(CGFloat(i) * 0.9) + 10 * sin(CGFloat(i) * 0.37)) }
        XCTAssertNil(ShapeRecognition.recognize(wave))
        XCTAssertNil(ShapeRecognition.recognize(drawn([CGPoint(x: 0, y: 0), CGPoint(x: 60, y: 0), CGPoint(x: 0, y: 80), CGPoint(x: 60, y: 80)], wobble: 1)))
        XCTAssertNil(ShapeRecognition.recognize(drawn([CGPoint(x: 0, y: 80), CGPoint(x: 10, y: 0), CGPoint(x: 30, y: 50), CGPoint(x: 50, y: 0), CGPoint(x: 60, y: 80)], wobble: 1)))
    }

    func testShapesSavedBeforeAxesStillDecode() throws {
        let saved = ##"[{"id":"a","kind":"ellipse","vertices":[{"x":10,"y":20},{"x":110,"y":20},{"x":110,"y":80},{"x":10,"y":80}],"closed":true,"hasArrowhead":false,"strokeColor":"#000000","strokeWidth":2,"strokePattern":"Durchgehend","fillOpacity":0}]"##
        let shapes = try JSONDecoder().decode([PageShape].self, from: Data(saved.utf8))
        XCTAssertNil(shapes.first?.arrowTips); XCTAssertNil(shapes.first?.strokeOpacity)
        let outline = try XCTUnwrap(shapes.first?.renderPoints)
        XCTAssertEqual(outline[0].x, 110, accuracy: 0.001); XCTAssertEqual(outline[0].y, 50, accuracy: 0.001)
        XCTAssertEqual(outline[24].x, 60, accuracy: 0.001); XCTAssertEqual(outline[24].y, 80, accuracy: 0.001)
    }

    func testShapesAlignWithShapesAndNeverWithHandwriting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage(), commands = CanvasCommands(), coordinator = CanvasSurface.Coordinator(page: page, directory: root, commands: commands)
        let view = PageViewport(page: page, directory: root); coordinator.attach(view)
        var settings = ToolSettings(); settings.tool = .pen; settings.drawAndHold = true
        coordinator.configure(settings)
        coordinator.append([StrokeFactory.stroke(points: [CGPoint(x: 100, y: 203), CGPoint(x: 150, y: 203)], color: .black, width: 2)])
        let outline = (0...96).map { i -> CGPoint in
            let a = CGFloat(i) * .pi / 48
            return CGPoint(x: 200 + 50 * cos(a), y: 200 + 50 * sin(a))
        }
        let circle = RecognizedShape(points: outline, closed: true, kind: .circle)
        let snap = try XCTUnwrap(view.holdPreview.snapShape)
        XCTAssertEqual(snap(circle).points, outline, "a stroke end beside the circle does not move it")
        let line = RecognizedShape(points: [CGPoint(x: 152, y: 205), CGPoint(x: 152, y: 300)], closed: false, kind: .line)
        XCTAssertEqual(snap(line).points[0].x, 150, accuracy: 0.5, "a line still meets the stroke end")
        XCTAssertEqual(snap(line).points[0].y, 203, accuracy: 0.5)
        let box = [CGPoint(x: 255, y: 195), CGPoint(x: 355, y: 195), CGPoint(x: 355, y: 255), CGPoint(x: 255, y: 255), CGPoint(x: 255, y: 195)]
        view.addShape(try XCTUnwrap(PageShape.fromRecognized(RecognizedShape(points: box, closed: true, kind: .rectangle), settings: settings)), select: false)
        let moved = snap(circle)
        XCTAssertEqual(moved.points[0].x, 255, accuracy: 0.001, "the rightmost point meets the near corner")
        XCTAssertEqual(moved.points[0].y, 195, accuracy: 0.001)
        settings.roundedShapes = false
        coordinator.configure(settings)
        XCTAssertEqual(snap(circle).points, outline, "nothing moves with the option off")
    }

    func testHeldShapeReplacesTheLiveStrokeAsOneUndoStep() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage(), commands = CanvasCommands(), coordinator = CanvasSurface.Coordinator(page: page, directory: root, commands: commands)
        let view = PageViewport(page: page, directory: root); coordinator.attach(view)
        var settings = ToolSettings(); settings.tool = .pen; settings.drawAndHold = true
        coordinator.configure(settings)
        coordinator.canvasViewDidBeginUsingTool(view.canvas)
        XCTAssertTrue(coordinator.takeOverStrokeForHeldShape())
        XCTAssertTrue(view.canvas.drawingGestureRecognizer.isEnabled)
        coordinator.canvasViewDidEndUsingTool(view.canvas)
        coordinator.commitHeldShape(try XCTUnwrap(ShapeRecognition.recognize(drawn(square))))
        XCTAssertEqual(view.pageShapes.count, 1)
        XCTAssertTrue(coordinator.drawing.strokes.isEmpty)
        XCTAssertEqual(commands.canvasUndoDepth, 1)
        view.canvas.undoManager?.undo()
        XCTAssertTrue(view.pageShapes.isEmpty)
    }

    private func holdingPage(_ root: URL) throws -> (CanvasSurface.Coordinator, PageViewport, ToolSettings, RecognizedShape) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let page = NotebookPage(), commands = CanvasCommands(), coordinator = CanvasSurface.Coordinator(page: page, directory: root, commands: commands)
        let view = PageViewport(page: page, directory: root); coordinator.attach(view)
        var settings = ToolSettings(); settings.tool = .pen; settings.drawAndHold = true
        coordinator.configure(settings)
        coordinator.canvasViewDidBeginUsingTool(view.canvas)
        let shape = try XCTUnwrap(ShapeRecognition.recognize(drawn(square)))
        view.holdPreview.adoptSnappedShape(shape, handle: shape.points[0])
        XCTAssertTrue(coordinator.isHoldingShape)
        return (coordinator, view, settings, shape)
    }
    private func drained() async {
        let done = expectation(description: "main queue"); DispatchQueue.main.async { done.fulfill() }; await fulfillment(of: [done], timeout: 2)
    }

    func testToolChangeDuringAHoldKeepsTheShapeAndReleasesTheTool() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (coordinator, view, original, _) = try holdingPage(root)
        var settings = original; settings.tool = .eraser
        coordinator.configure(settings)
        await drained()
        XCTAssertFalse(coordinator.isHoldingShape); XCTAssertFalse(coordinator.usingTool)
        XCTAssertEqual(view.pageShapes.count, 1)
        XCTAssertTrue(view.canvas.tool is PKEraserTool, "the new tool applies after the shape")
    }

    func testCancelledHoldLeavesNothingAndReleasesTheTool() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let (coordinator, view, _, _) = try holdingPage(root)
        view.holdPreview.resetPreview()
        await drained()
        XCTAssertFalse(coordinator.isHoldingShape); XCTAssertFalse(coordinator.usingTool)
        XCTAssertTrue(view.pageShapes.isEmpty); XCTAssertTrue(coordinator.drawing.strokes.isEmpty)
    }
}
