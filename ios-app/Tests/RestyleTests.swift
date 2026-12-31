import XCTest
import PencilKit
@testable import NullMini

/// Strokes PencilKit writes are rebuilt by the pen engine once the Pencil lifts.
@MainActor final class RestyleTests: XCTestCase {
    func testSpectrumClampsDragsAndChecksHexInput() {
        XCTAssertEqual(InkSpectrum.index(at: CGPoint(x: -9, y: -7)), 0)
        XCTAssertEqual(InkSpectrum.index(at: CGPoint(x: 500, y: 500)), InkSpectrum.colors.count - 1)
        XCTAssertEqual(InkSpectrum.hex(" #09faBe "), "#09FABE")
        XCTAssertNil(InkSpectrum.hex("#12345678"))
        XCTAssertNil(InkSpectrum.hex("xy0000"))
    }

    func testCustomPenStabilizationUsesLivePreviewOnlyWhenWriting() {
        var settings = ToolSettings()
        settings.tool = .pen
        settings.appleInk = false
        settings.stabilization = PenWidthModel.defaultStabilization + 0.1
        XCTAssertTrue(InkBuilder.showsFinalLookLive(settings))
        XCTAssertFalse(PenPreviewInk.strokes(settings).isEmpty)
        settings.readOnly = true
        XCTAssertFalse(InkBuilder.showsFinalLookLive(settings))
    }

    private func setUp(_ settings: ToolSettings) throws -> (CanvasSurface.Coordinator, PageViewport, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let page = NotebookPage(), commands = CanvasCommands(), coordinator = CanvasSurface.Coordinator(page: page, directory: root, commands: commands)
        let view = PageViewport(page: page, directory: root); coordinator.attach(view)
        coordinator.configure(settings)
        return (coordinator, view, root)
    }
    private func native(_ points: [CGPoint], created: Date, duration: TimeInterval) -> PKStroke {
        let controls = points.enumerated().map { i, p in PKStrokePoint(location: p, timeOffset: duration * Double(i) / Double(max(1, points.count - 1)), size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2) }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: controls, creationDate: created))
    }
    /// Plays the callbacks PencilKit sends for one stroke, in the order seen on the device.
    private func write(_ stroke: PKStroke, coordinator: CanvasSurface.Coordinator, view: PageViewport) async throws {
        coordinator.canvasViewDidBeginUsingTool(view.canvas)
        coordinator.canvasViewDidEndUsingTool(view.canvas)
        view.canvas.drawing = PKDrawing(strokes: view.canvas.drawing.strokes + [stroke])
        coordinator.canvasViewDrawingDidChange(view.canvas)
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    func testDashedPatternAppliesToPencilKitStrokes() async throws {
        var settings = ToolSettings(); settings.tool = .pen; settings.strokePattern = .dashed; settings.width = 2
        let (coordinator, view, root) = try setUp(settings); defer { try? FileManager.default.removeItem(at: root) }
        let line = (0 ... 40).map { CGPoint(x: 50 + CGFloat($0) * 5, y: 100) }
        try await write(native(line, created: Date(), duration: 0.4), coordinator: coordinator, view: view)
        XCTAssertGreaterThan(coordinator.drawing.strokes.count, 3, "a dashed line is several pieces")
    }

    func testHoldingAfterACircleTurnsItIntoAShape() async throws {
        var settings = ToolSettings(); settings.tool = .pen; settings.drawAndHold = true
        let (coordinator, view, root) = try setUp(settings); defer { try? FileManager.default.removeItem(at: root) }
        let wobbly = (0 ... 60).map { i -> CGPoint in let a = CGFloat(i) / 60 * 2 * .pi; let r: CGFloat = 60 + (i % 3 == 0 ? 5 : -5); return CGPoint(x: 200 + cos(a) * r, y: 200 + sin(a) * r) }
        // Drawn in 0.6 s, then the Pencil rested a second before lifting.
        try await write(native(wobbly, created: Date().addingTimeInterval(-1.6), duration: 0.6), coordinator: coordinator, view: view)
        let shape = try XCTUnwrap(view.pageShapes.last)
        XCTAssertTrue(coordinator.drawing.strokes.isEmpty, "no ink underneath the editable outline")
        XCTAssertEqual(shape.kind, .ellipse)
        let distances = shape.renderPoints.map { hypot($0.x - 200, $0.y - 200) }
        XCTAssertLessThan((distances.max() ?? 0) - (distances.min() ?? 0), 4, "the held circle is a clean circle")
    }

    func testUnchangedBallpointStrokeIsNotRewritten() async throws {
        var settings = ToolSettings(); settings.tool = .pen; settings.penStyle = .ballpoint; settings.width = 2
        let (coordinator, view, root) = try setUp(settings); defer { try? FileManager.default.removeItem(at: root) }
        let sparse = [CGPoint(x: 50, y: 200), CGPoint(x: 100, y: 120), CGPoint(x: 160, y: 100), CGPoint(x: 220, y: 140), CGPoint(x: 260, y: 220)]
        try await write(native(sparse, created: Date(), duration: 0.2), coordinator: coordinator, view: view)
        let stroke = try XCTUnwrap(coordinator.drawing.strokes.last)
        XCTAssertEqual(coordinator.drawing.strokes.count, 1, "one stroke in, one stroke out")
        XCTAssertEqual(stroke.path.count, sparse.count, "what PencilKit showed while writing stays as it is")
        XCTAssertEqual(stroke.path.map(\.size.width).max() ?? 0, 2, accuracy: 0.01)
        XCTAssertFalse(view.canvas.undoManager?.canUndo ?? true, "nothing was taken back or registered again")
    }

    func testRebuiltStrokeNeverGoesMissingAndIsOneUndoStep() async throws {
        var settings = ToolSettings(); settings.tool = .pen; settings.strokePattern = .dashed; settings.width = 2
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage(), commands = CanvasCommands(), coordinator = CanvasSurface.Coordinator(page: page, directory: root, commands: commands)
        let view = PageViewport(page: page, directory: root); coordinator.attach(view); coordinator.configure(settings)
        var counts: [Int] = []
        commands.onDrawingChanged = { [weak coordinator] in counts.append(coordinator?.drawing.strokes.count ?? 0) }
        let line = (0 ... 40).map { CGPoint(x: 50 + CGFloat($0) * 5, y: 100) }
        let manager = try XCTUnwrap(view.canvas.undoManager)
        coordinator.canvasViewDidBeginUsingTool(view.canvas)
        coordinator.canvasViewDidEndUsingTool(view.canvas)
        // PencilKit registers its own undo step for the stroke it adds.
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: view.canvas) { $0.drawing = PKDrawing() }
        manager.endUndoGrouping()
        view.canvas.drawing = PKDrawing(strokes: [native(line, created: Date(), duration: 0.4)])
        coordinator.canvasViewDrawingDidChange(view.canvas)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertGreaterThan(coordinator.drawing.strokes.count, 3)
        XCTAssertFalse(counts.isEmpty)
        XCTAssertFalse(counts.contains(0), "the drawing never reports a state without the stroke")
        XCTAssertEqual(commands.canvasUndoDepth, 1)
        manager.undo()
        XCTAssertTrue(coordinator.drawing.strokes.isEmpty, "one undo removes the whole stroke")
        XCTAssertFalse(manager.canUndo)
    }

    /// The live pen is never thinner than PencilKit can draw, and what it drew is not rewritten.
    func testThinnestPenStaysVisibleAfterLifting() async throws {
        var settings = ToolSettings(); settings.tool = .pen; settings.penStyle = .ballpoint; settings.width = 0.1417322856119756
        let (coordinator, view, root) = try setUp(settings); defer { try? FileManager.default.removeItem(at: root) }
        let tool = try XCTUnwrap(view.canvas.tool as? PKInkingTool)
        XCTAssertGreaterThanOrEqual(tool.width, InkBuilder.minimumWidth(tool.inkType) - 0.001)
        let controls = (0 ... 30).map { i in PKStrokePoint(location: CGPoint(x: 50 + CGFloat(i) * 4, y: 120), timeOffset: Double(i) / 100, size: CGSize(width: 0.3, height: 0.3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2) }
        try await write(PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: controls, creationDate: Date())), coordinator: coordinator, view: view)
        let stroke = try XCTUnwrap(coordinator.drawing.strokes.last)
        XCTAssertEqual(stroke.path.count, controls.count)
        XCTAssertEqual(stroke.path.map(\.size.width).min() ?? 0, 0.3, accuracy: 0.01, "a visible stroke is never clamped after the lift")
    }
}
