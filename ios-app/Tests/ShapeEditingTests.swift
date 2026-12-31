import XCTest
import UIKit
@testable import NullMini

@MainActor final class ShapeEditingTests: XCTestCase {
    private func line(_ y: CGFloat = 50) -> PageShape {
        PageShape(kind: .freehand, vertices: [PageShapePoint(CGPoint(x: 10, y: y)), PageShapePoint(CGPoint(x: 110, y: y))],
                  closed: false, strokeColor: "#006699", strokeWidth: 3)
    }

    private func box() -> PageShape {
        PageShape(kind: .rectangle,
                  vertices: [CGPoint(x: 20, y: 20), CGPoint(x: 100, y: 20), CGPoint(x: 100, y: 100), CGPoint(x: 20, y: 100)].map(PageShapePoint.init),
                  closed: true, strokeColor: "#336699", strokeWidth: 2, fillColor: "#336699", fillOpacity: 0.6)
    }

    func testLegacyShapeDecodesWithoutNewEditingMetadata() throws {
        let original = line()
        var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        for key in ["groupID", "erasedAreas", "detachedVertices", "connectorAnchors", "junctionPolyline"] {
            payload.removeValue(forKey: key)
        }
        let legacy = try JSONDecoder().decode(PageShape.self, from: JSONSerialization.data(withJSONObject: payload))
        XCTAssertEqual(legacy, original)
        XCTAssertEqual(legacy.visibleSnapCorners, original.cgPoints)
    }

    func testOverlapCyclesWithoutChangingOrderAndPrioritizesActualHit() {
        let view = PageShapeOverlayView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        let page = [line(), box(), line(57)]
        view.itemsProvider = { page }
        let point = CGPoint(x: 60, y: 50)
        for i in [1, 0, 2, 1] {
            XCTAssertTrue(view.selectShape(at: point))
            XCTAssertEqual(view.selectedID, page[i].id)
        }
        XCTAssertEqual(view.itemsProvider?(), page)
    }

    func testManualGroupExpandsLassoAndUngroupKeepsNaturalJunctions() throws {
        var branch = line()
        branch.vertices[1] = PageShapePoint(x: 10, y: 10)
        let page = [line(), line(130), branch]
        let grouped = ShapeGroups.changing(page, indices: [0, 1], grouped: true)
        XCTAssertNotNil(grouped[0].groupID)
        XCTAssertEqual(grouped[0].groupID, grouped[1].groupID)
        let data = try JSONEncoder().encode(grouped)
        let reopened = try JSONDecoder().decode([PageShape].self, from: data)
        let polygon = [CGPoint(x: 5, y: 120), CGPoint(x: 120, y: 120), CGPoint(x: 120, y: 140), CGPoint(x: 5, y: 140)]
        XCTAssertEqual(LassoSelection.shapeIndices(in: reopened, polygon: polygon, filter: .all), IndexSet([0, 1]))
        XCTAssertEqual(ShapeConnections(reopened, selecting: page[1].id).members.count, 3)
        let ungrouped = ShapeGroups.changing(reopened, indices: [1], grouped: false)
        XCTAssertEqual(ungrouped, page)
        XCTAssertEqual(ShapeConnections(ungrouped, selecting: branch.id).ids, [branch.id, page[0].id])
    }

    func testLassoRotationMovesOnlySharedVerticesOutsideSelection() {
        let edge = line()
        let apex = PageShapePoint(x: 60, y: 130)
        var left = line(), right = line()
        left.vertices = [edge.vertices[0], apex]
        right.vertices = [edge.vertices[1], apex]
        var detached = line()
        detached.vertices[1] = PageShapePoint(x: 10, y: 160)
        detached.detach(at: 0)
        let page = [edge, left, right, detached]
        let loop = [CGPoint(x: 45, y: 40), CGPoint(x: 75, y: 40), CGPoint(x: 75, y: 60), CGPoint(x: 45, y: 60)]
        let selected = LassoSelection.shapeIndices(in: page, polygon: loop, filter: .all)
        XCTAssertEqual(selected, IndexSet(integer: 0))
        let rotation = CGAffineTransform(rotationAngle: .pi / 4)
        let moved = LassoSelection.transformedShapes(page, selected: selected, by: rotation)
        XCTAssertEqual(moved[0], edge.transformed(rotation))
        XCTAssertEqual(moved[1].vertices, [moved[0].vertices[0], apex])
        XCTAssertEqual(moved[2].vertices, [moved[0].vertices[1], apex])
        XCTAssertEqual(moved[3], detached)
        XCTAssertNil(moved[0].groupID)
    }

    func testLassoKeepsTJunctionWhenOnlyBranchIsMoved() {
        let edge = line()
        var branch = line()
        branch.vertices = [PageShapePoint(x: 55, y: 50), PageShapePoint(x: 55, y: 140)]
        let result = LassoSelection.transformedShapes([edge, branch], selected: [1],
                                                       by: CGAffineTransform(translationX: 10, y: 20))
        XCTAssertEqual(result[0].vertices, [edge.vertices[0], result[1].vertices[0], edge.vertices[1]])
        XCTAssertEqual(result[1].vertices[0], PageShapePoint(x: 65, y: 70))
    }

    func testPasteRemapsGroupAndConnectorIDsAndSurvivesDiskRoundTrip() throws {
        let page = [line(), line(130)]
        let connector = try XCTUnwrap(ShapeConnectorAnchor.connector(from: page[0], to: page[1]))
        let original = ShapeGroups.changing(page + [connector], indices: [0, 1, 2], grouped: true)
        let data = try JSONEncoder().encode(LassoClipboardBundle(shapes: original))
        let decoded = try JSONDecoder().decode(LassoClipboardBundle.self, from: data)
        let copies = ShapeCopies.make(decoded.shapes, offset: CGPoint(x: 25, y: 15))
        XCTAssertEqual(copies.count, 3)
        XCTAssertTrue(Set(copies.map(\.id)).isDisjoint(with: original.map(\.id)))
        XCTAssertNotEqual(copies[0].groupID, original[0].groupID)
        XCTAssertEqual(copies[0].groupID, copies[1].groupID)
        XCTAssertEqual(copies[2].connectorAnchors?.map(\.targetID), [copies[0].id, copies[1].id])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try PageShapeDisk.save(copies, directory: root, pageID: "target")
        var reloaded = try PageShapeDisk.load(root, "target")
        XCTAssertEqual(reloaded, copies)
        reloaded[0] = reloaded[0].movingVertex(at: 0, to: .zero)
        XCTAssertNotEqual(reloaded[0], copies[0])
        XCTAssertEqual(original[0], decoded.shapes[0])
        let lone = try XCTUnwrap(ShapeCopies.make([original[2]], offset: .zero).first)
        XCTAssertNil(lone.connectorAnchors)
        XCTAssertNil(lone.groupID)
    }

    func testFilledErasuresSurviveMoveReloadAndUndoWithoutTouchingNeighbour() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage()
        let view = PageViewport(page: page, directory: root)
        var tools = ToolSettings()
        tools.tool = .eraser
        view.setTool(tools, writable: true)
        let original = [box(), line(170)]
        view.replaceShapesDirectly(original)
        let center = CGPoint(x: 50, y: 50)
        XCTAssertTrue(view.eraseNonInk(points: [center], diameter: 20, style: .precision, filters: EraserFilters(), liveBatch: false))
        let saved = try PageShapeDisk.load(root, page.id)
        XCTAssertEqual(saved.count, 2)
        let cut = try XCTUnwrap(saved.first)
        XCTAssertEqual(saved.last, original.last)
        XCTAssertTrue(cut.closed)
        XCTAssertEqual(cut.id, original[0].id)
        XCTAssertFalse(cut.contains(point: center, tolerance: 0))
        XCTAssertTrue(cut.contains(point: CGPoint(x: 80, y: 60), tolerance: 0))
        let moved = cut.translated(by: CGPoint(x: 20, y: 10))
        XCTAssertFalse(moved.contains(point: CGPoint(x: 70, y: 60), tolerance: 0))
        XCTAssertTrue(moved.contains(point: center, tolerance: 0))
        view.canvas.undoManager?.undo()
        XCTAssertEqual(view.pageShapes, original)
        XCTAssertEqual(try PageShapeDisk.load(root, page.id), original)
    }

    func testArrowHeadAndShaftArePartiallyErasable() throws {
        var arrow = line()
        arrow.hasArrowhead = true
        arrow.strokeWidth = 5
        let wing = try XCTUnwrap(arrow.arrowheadPaths.first?.first)
        for style in [EraserStyle.standard, .precision] {
            let result = FilteredEraser.eraseShapes([arrow], points: [wing], diameter: 7, style: style)
            let cut = try XCTUnwrap(result.first)
            XCTAssertTrue(cut.hasArrowhead)
            XCTAssertFalse(cut.contains(point: wing, tolerance: 0))
            XCTAssertTrue(cut.contains(point: CGPoint(x: 60, y: 50), tolerance: 0))
            let sweep = [CGPoint(x: 60, y: 10), CGPoint(x: 60, y: 100)]
            let twice = try XCTUnwrap(FilteredEraser.eraseShapes(result, points: sweep, diameter: 12, style: style).first)
            XCTAssertFalse(twice.contains(point: CGPoint(x: 60, y: 50), tolerance: 0))
            XCTAssertTrue(twice.contains(point: CGPoint(x: 110, y: 50), tolerance: 0))
        }
        XCTAssertTrue(FilteredEraser.eraseShapes([arrow], points: [wing], diameter: 7, style: .stroke).isEmpty)
    }
}
