import XCTest
import PencilKit
@testable import NullMini

@MainActor final class ShapeConnectionTests: XCTestCase {
    private let a = CGPoint(x: 80, y: 80)
    private let b = CGPoint(x: 160, y: 220)
    private let c = CGPoint(x: 240, y: 80)

    private func line(_ p: CGPoint, _ q: CGPoint) -> PageShape {
        PageShape(kind: .freehand, vertices: [PageShapePoint(p), PageShapePoint(q)],
                  closed: false, strokeColor: "#184FA6", strokeWidth: 2)
    }

    func testHeldPenLinesJoinThroughThePreviewAndStaySelectableWithLaser() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage(), commands = CanvasCommands()
        let coordinator = CanvasSurface.Coordinator(page: page, directory: root, commands: commands)
        let view = PageViewport(page: page, directory: root)
        coordinator.attach(view)
        var settings = ToolSettings()
        settings.tool = .pen
        settings.drawAndHold = true
        settings.roundedShapes = true
        coordinator.configure(settings)
        let snap = try XCTUnwrap(view.holdPreview.snapShape)
        let edges = [(a, b), (CGPoint(x: 163, y: 218), c),
                     (CGPoint(x: 241, y: 81), CGPoint(x: 78, y: 81))]
        for (start, end) in edges {
            coordinator.canvasViewDidBeginUsingTool(view.canvas)
            XCTAssertTrue(coordinator.takeOverStrokeForHeldShape())
            coordinator.canvasViewDidEndUsingTool(view.canvas)
            coordinator.commitHeldShape(snap(RecognizedShape(points: [start, end], closed: false, kind: .line)))
            XCTAssertNil(view.shapeOverlay.selectedID)
        }
        XCTAssertEqual(view.pageShapes.count, 3)
        XCTAssertTrue(coordinator.drawing.strokes.isEmpty)
        settings.tool = .laser
        view.setTool(settings, writable: true)
        XCTAssertTrue(view.shapeOverlay.selectShape(at: CGPoint(x: 160, y: 80)))
        XCTAssertEqual(view.shapeOverlay.selectedIDs.count, 3)
        XCTAssertEqual(ShapeConnections(view.pageShapes, selecting: view.shapeOverlay.selectedID).handles.count, 3)
    }

    func testClosingThreeSeparateLinesAndMovingOneSharedCorner() throws {
        let loose = CGPoint(x: 80, y: 74)
        let page = [line(a, b), line(c, b), line(c, loose)]
        let group = ShapeConnections(page, selecting: page[1].id)
        XCTAssertEqual(group.handles.count, 4)
        let aligned = group.moving(loose, to: CGPoint(x: 82, y: 81),
                                   targets: page.flatMap(\.snapCorners), tolerance: 10)
        XCTAssertEqual(aligned.handles.count, 3)
        let next = CGPoint(x: 58, y: 70)
        let edited = aligned.moving(a, to: next, targets: [], tolerance: 0).applying(to: page)
        XCTAssertEqual(edited[0].cgPoints, [next, b])
        XCTAssertEqual(edited[1], page[1])
        XCTAssertEqual(edited[2].cgPoints, [c, next])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try PageShapeDisk.save(edited, directory: root, pageID: "test")
        let loaded = try PageShapeDisk.load(root, "test")
        XCTAssertEqual(loaded, edited)
        XCTAssertEqual(ShapeConnections(loaded, selecting: loaded[2].id).handles.count, 3)
    }

    func testCrossingsAndNearMissesRemainIndependent() {
        let crossing = line(CGPoint(x: 120, y: 40), CGPoint(x: 120, y: 250))
        let miss = line(CGPoint(x: 81, y: 80), b)
        let page = [line(a, c), crossing, miss]
        let group = ShapeConnections(page, selecting: page[0].id)
        XCTAssertEqual(group.members, [page[0]])
        let off = group.moving(a, to: CGPoint(x: 82, y: 80), targets: miss.cgPoints, tolerance: 0)
        XCTAssertEqual(off.members[0].cgPoints[0].x, 82)
    }

    func testStackOrderAndPasteStylePreserveAllJoinedEdges() {
        let overlay = PageShapeOverlayView(frame: CGRect(x: 0, y: 0, width: 900, height: 900))
        let left = line(a, b), right = line(b, c)
        let other = line(CGPoint(x: 300, y: 400), CGPoint(x: 500, y: 500))
        var page = [left, other, right]
        overlay.itemsProvider = { page }
        overlay.onCommit = { _, next in page = next }
        overlay.select(left.id)
        overlay.reorder(front: true)
        XCTAssertEqual(page, [other, left, right])
        overlay.select(right.id)
        overlay.reorder(front: false)
        XCTAssertEqual(page, [left, right, other])
        overlay.select(other.id)
        var style = other
        style.strokeColor = "#99CC88"
        style.strokeWidth = 5
        overlay.insertCopies([left, right], matching: style)
        XCTAssertEqual(page.count, 5)
        XCTAssertEqual(Set(page.map(\.id)).count, 5)
        XCTAssertEqual(overlay.selectedIDs.count, 2)
        XCTAssertTrue(page.suffix(2).allSatisfy { $0.strokeWidth == 5 && $0.strokeColor == style.strokeColor })
    }

    func testTapSelectsButAStrokeStartingOnAnEndpointDoesNot() {
        let overlay = PageShapeOverlayView(frame: CGRect(x: 0, y: 0, width: 900, height: 900))
        let edge = line(a, c)
        overlay.itemsProvider = { [edge] }
        let dot = StrokeFactory.stroke(points: [a, CGPoint(x: 81, y: 80)], color: .blue, width: 2)
        let next = StrokeFactory.stroke(points: [a, b], color: .blue, width: 2)
        XCTAssertFalse(overlay.selectPenTap(next, lifted: next.path.creationDate.addingTimeInterval(0.1)))
        XCTAssertNil(overlay.selectedID)
        XCTAssertTrue(overlay.selectPenTap(dot, lifted: dot.path.creationDate.addingTimeInterval(0.1)))
        XCTAssertEqual(overlay.selectedID, edge.id)
    }

    func testJunctionAcrossThreeBranchesAndDifferentColors() {
        var third = line(b, CGPoint(x: 160, y: 330))
        third.strokeColor = "#00AA00"
        let page = [line(a, b), third, line(b, c)]
        let group = ShapeConnections(page, selecting: third.id)
        let next = CGPoint(x: 145, y: 200)
        let moved = group.moving(b, to: next, targets: [], tolerance: 0)
        XCTAssertEqual(moved.members.count, 3)
        XCTAssertTrue(moved.members.allSatisfy { $0.cgPoints.contains(next) })
        XCTAssertEqual(moved.members.map(\.strokeColor), page.map(\.strokeColor))
    }

    func testAxisCleanupDoesNotPullALongLineAwayFromItsJunctions() {
        let end = CGPoint(x: 880, y: 120)
        let cleaned = ShapeCleanup.snappedLine(RecognizedShape(points: [a, end], closed: false, kind: .line))
        XCTAssertEqual(cleaned.points[0].y, cleaned.points[1].y, accuracy: 0.001)
        XCTAssertEqual(cleaned.snapped(to: [a, end], tolerance: 4).points, [a, end])
        let adjusted = cleaned.adjusted(from: end, to: CGPoint(x: 450, y: 340))
        XCTAssertNil(adjusted.originalLineEnds)
    }

    func testLinePrefersRealCornerAndNeverCollapsesToOnePoint() {
        let start = CGPoint(x: 80.125, y: 80.25)
        let short = RecognizedShape(points: [start, CGPoint(x: 89, y: 80)], closed: false, kind: .line)
        let snap = short.snapped(to: [a], strokeEnds: [start], tolerance: 12)
        XCTAssertEqual(snap.points, [a, CGPoint(x: 89, y: 80)])
    }

    func testEllipseResizesAroundItsCenterOnItsOwnAxes() throws {
        let oval = try XCTUnwrap(PageShape.fromGeometric(kind: .ellipse, start: a, end: CGPoint(x: 240, y: 180),
                                                         samples: [], settings: ToolSettings()))
        let rotated = oval.transformed(CGAffineTransform(rotationAngle: 0.27))
        let handles = rotated.editableVertexHandles
        XCTAssertEqual(handles.count, 4)
        let center = try XCTUnwrap(rotated.snapCentre)
        let target = CGPoint(x: 2 * handles[0].x - center.x, y: 2 * handles[0].y - center.y)
        let changed = rotated.movingVertex(at: 0, to: target)
        let result = changed.editableVertexHandles
        XCTAssertEqual(result[0].x, target.x, accuracy: 0.001)
        XCTAssertEqual(result[0].y, target.y, accuracy: 0.001)
        XCTAssertEqual(result[1].x, handles[1].x, accuracy: 0.001)
        XCTAssertEqual(result[1].y, handles[1].y, accuracy: 0.001)
    }

    func testParabolaHandleLiesOnInkAndFollowsThePencil() throws {
        let parabola = RecognizedShape(points: [a, b, c], closed: false, kind: .parabola)
        let curve = try XCTUnwrap(PageShape.fromRecognized(parabola, settings: ToolSettings()))
        XCTAssertEqual(curve.editableVertexHandles, [a, b, c])
        let target = CGPoint(x: 176, y: 170)
        let moved = curve.movingVertex(at: 1, to: target)
        XCTAssertEqual(moved.renderPoints[24], target)
        XCTAssertEqual(moved.editableVertexHandles, [a, target, c])
    }

    func testSweptEraserCutsEditableLinesAndKeepsTheOriginalStyle() throws {
        let shape = line(a, c)
        let sweep = [CGPoint(x: 160, y: 30), CGPoint(x: 160, y: 130)]
        let standard = FilteredEraser.eraseShapes([shape], points: sweep, diameter: 10, style: .standard)
        let precise = FilteredEraser.eraseShapes([shape], points: sweep, diameter: 10, style: .precision)
        XCTAssertEqual(standard.count, 2)
        XCTAssertEqual(precise.count, 2)
        XCTAssertEqual(Set(standard.map(\.id)).count, 2)
        XCTAssertTrue(standard.allSatisfy { $0.strokeColor == shape.strokeColor && $0.cgPoints.count == 2 })
        let standardEdge = try XCTUnwrap(standard.first?.cgPoints.last)
        let precisionEdge = try XCTUnwrap(precise.first?.cgPoints.last)
        XCTAssertLessThan(standardEdge.x, precisionEdge.x)
        XCTAssertTrue(FilteredEraser.eraseShapes([shape], points: sweep, diameter: 10, style: .stroke).isEmpty)
    }

    func testCutEllipseHasOneContinuousRemainingArc() throws {
        var settings = ToolSettings()
        settings.fillShapes = false
        let oval = try XCTUnwrap(PageShape.fromGeometric(kind: .ellipse, start: a, end: CGPoint(x: 240, y: 180),
                                                         samples: [], settings: settings))
        let cut = FilteredEraser.eraseShapes([oval], points: [CGPoint(x: 160, y: 80)], diameter: 12, style: .precision)
        XCTAssertEqual(cut.count, 1)
        let arc = try XCTUnwrap(cut.first)
        XCTAssertEqual(arc.kind, .freehand)
        XCTAssertFalse(arc.closed)
        XCTAssertEqual(arc.editableVertexHandles.count, 2)
        XCTAssertFalse(arc.contains(point: CGPoint(x: 160, y: 80), tolerance: 1))
    }

    func testLassoTapSelectsConnectedLinesAndUndoRestoresTheWholeJunction() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let view = PageViewport(page: NotebookPage(), directory: root)
        let page = [line(a, b), line(c, b)]
        view.replaceShapesDirectly(page)
        var settings = ToolSettings()
        settings.tool = .lasso
        settings.selectShapes = true
        view.setTool(settings, writable: true)
        XCTAssertEqual(view.lasso.onShapeTap?(CGPoint(x: 120, y: 150)), true)
        XCTAssertEqual(view.shapeOverlay.selectedIDs, Set(page.map(\.id)))
        XCTAssertTrue(view.shapeLayer.shapeLayers.isEmpty)
        let group = ShapeConnections(page, selecting: page[0].id)
        let moved = group.moving(b, to: CGPoint(x: 160, y: 250), targets: [], tolerance: 0)
        view.shapeOverlay.onCommit?(page, moved.members)
        XCTAssertEqual(view.pageShapes, moved.members)
        view.canvas.undoManager?.undo()
        XCTAssertEqual(view.pageShapes, page)
        view.setTool(settings, writable: false)
        XCTAssertFalse(view.shapeOverlay.selectShape(at: a))
    }
}
