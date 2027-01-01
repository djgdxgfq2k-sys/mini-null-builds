import XCTest
import PencilKit
@testable import NullMini

@MainActor final class ShapeJunctionTests: XCTestCase {
    private func line(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat) -> PageShape {
        PageShape(kind: .freehand, vertices: [PageShapePoint(CGPoint(x: x, y: y)), PageShapePoint(CGPoint(x: u, y: v))],
                  closed: false, strokeColor: "#2345FA", strokeWidth: 2)
    }

    private func reopened(_ page: [PageShape]) throws -> [PageShape] {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try PageShapeDisk.save(page, directory: root, pageID: "junction")
        return try PageShapeDisk.load(root, "junction")
    }

    func testTeeSharesOneHandleAndMovesWithBothColors() throws {
        let bar = line(20, 100, 220, 100)
        var branch = line(100, 30, 100, 100)
        branch.strokeColor = "#AA0000"
        let page = [bar, branch]
        let selection = ShapeConnections(page, selecting: branch.id)
        XCTAssertEqual(selection.ids, [bar.id, branch.id])
        XCTAssertEqual(selection.handles.count, 4)
        let changed = CGPoint(x: 125, y: 120)
        let moved = selection.moving(CGPoint(x: 100, y: 100), to: changed, targets: [], tolerance: 0).applying(to: page)
        XCTAssertEqual(moved[0].cgPoints, [bar.cgPoints[0], changed, bar.cgPoints[1]])
        XCTAssertEqual(moved[1].cgPoints.last, changed)
        XCTAssertEqual(moved.map(\.strokeColor), page.map(\.strokeColor))
        XCTAssertEqual(try reopened(moved), moved)
    }

    func testEndpointSnapsOnlyInsideToleranceAndSkipsRoundControlBoxes() {
        let bar = line(20, 100, 220, 100), branch = line(100, 35, 100, 70)
        let page = [bar, branch]
        let group = ShapeConnections(page, selecting: branch.id)
        let proposed = CGPoint(x: 100, y: 97), end = branch.cgPoints[1]
        let off = group.moving(end, to: proposed, targets: [], tolerance: 0).applying(to: page)
        XCTAssertEqual(off[0], bar)
        XCTAssertEqual(off[1].cgPoints.last, proposed)
        let joined = group.moving(end, to: proposed, targets: [], tolerance: 5).applying(to: page)
        XCTAssertEqual(joined[1].cgPoints.last, CGPoint(x: 100, y: 100))
        XCTAssertEqual(joined[0].vertices.count, 3)
        var oval = bar
        oval.kind = .ellipse
        XCTAssertNil(ShapeJunctions.nearest(proposed, in: [oval], tolerance: 5))
    }

    func testErasedGapsRejectSnappingBranchesAndCrossings() throws {
        var shaft = line(20, 100, 220, 100)
        shaft.hasArrowhead = true
        let box = try XCTUnwrap(PageShape.fromGeometric(kind: .rectangle, start: CGPoint(x: 20, y: 100),
                                                       end: CGPoint(x: 220, y: 200), samples: [], settings: ToolSettings()))
        let gap = CGPoint(x: 100, y: 100)
        let cut = ShapeCut(points: [PageShapePoint(gap)], diameter: 20)
        let branch = line(100, 30, 100, 100)
        let crossing = line(100, 30, 100, 140)
        for original in [shaft, box] {
            let shape = try XCTUnwrap(original.erasing(cut, whole: false).first)
            XCTAssertNil(ShapeJunctions.nearest(CGPoint(x: 100, y: 97), in: [shape], tolerance: 5))
            XCTAssertEqual(ShapeJunctions.nearest(CGPoint(x: 60, y: 97), in: [shape], tolerance: 5), CGPoint(x: 60, y: 100))
            XCTAssertEqual(ShapeJunctions.insertingBranches(in: [shape, branch]), [shape, branch])
            XCTAssertTrue(ShapeJunctions.crossings(of: crossing, in: [shape, crossing]).isEmpty)
            XCTAssertTrue(ShapeJunctions.crossings(of: shape, in: [shape, crossing]).isEmpty)
            let moved = shape.translated(by: CGPoint(x: 15, y: 25))
            XCTAssertNil(ShapeJunctions.nearest(CGPoint(x: 115, y: 125), in: [moved], tolerance: 5))
        }
        let cutBranch = try XCTUnwrap(branch.erasing(cut, whole: false).first)
        XCTAssertFalse(cutBranch.visibleSnapCorners.contains(gap))
        XCTAssertEqual(ShapeJunctions.insertingBranches(in: [shaft, cutBranch]), [shaft, cutBranch])
    }

    func testCrossingIsExplicitAndSingleVertexDetachSurvivesDisk() throws {
        let a = line(20, 120, 220, 120), b = line(90, 30, 90, 180)
        let page = [a, b]
        XCTAssertEqual(ShapeConnections(page, selecting: a.id).members, [a])
        let crossing = try XCTUnwrap(ShapeJunctions.crossings(of: a, in: page).first)
        let joined = crossing.joining(in: page)
        XCTAssertEqual(joined[0].cgPoints[1], CGPoint(x: 90, y: 120))
        XCTAssertEqual(ShapeConnections(joined, selecting: a.id).members.count, 2)
        var next = joined
        let editor = PageShapeOverlayView(frame: .zero)
        editor.itemsProvider = { next }
        editor.onCommit = { previous, edited in
            XCTAssertEqual(previous, joined)
            next = edited
        }
        editor.select(a.id)
        editor.disconnectVertex(at: 1)
        let loaded = try reopened(next)
        XCTAssertEqual(ShapeConnections(loaded, selecting: b.id).ids, [b.id])
        XCTAssertEqual(loaded[0].vertices, joined[0].vertices)
        XCTAssertEqual(loaded[1], joined[1])
    }

    func testMultipleBranchesKeepTheirOrderAndArrowIndices() {
        var axis = line(20, 100, 220, 100)
        axis.arrowTips = [1]
        var branches: [PageShape] = []
        for index in (1...8).reversed() {
            let x: CGFloat = CGFloat(index * 20 + 20)
            branches.append(line(x, 100, x, 150))
        }
        let joined: [PageShape] = ShapeJunctions.insertingBranches(in: [axis] + branches)
        XCTAssertEqual(joined[0].arrowTips, [9])
        XCTAssertEqual(joined[0].editableVertexHandles.count, 10)
        let xPositions: [CGFloat] = joined[0].cgPoints.map { $0.x }
        XCTAssertEqual(xPositions, xPositions.sorted())
        XCTAssertEqual(ShapeJunctions.insertingBranches(in: joined), joined)
    }

    func testConnectorTracksOnlyMovedObjectAndCanDropOnePin() throws {
        let a = line(20, 20, 20, 100), b = line(200, 20, 200, 100)
        var page = [a, b]
        let editor = PageShapeOverlayView(frame: CGRect(x: 0, y: 0, width: 400, height: 500))
        editor.itemsProvider = { page }
        editor.onCommit = { _, next in page = next }
        editor.select(a.id)
        editor.beginConnector()
        editor.finishConnector(at: CGPoint(x: 200, y: 60))
        XCTAssertEqual(page.count, 3)
        guard page.count == 3 else { return }
        let original = try reopened(page)
        var selection = ShapeConnections(original, selecting: a.id)
        XCTAssertEqual(selection.ids, [a.id])
        XCTAssertEqual(selection.previewIDs, [a.id, original[2].id])
        selection.members[0] = a.translated(by: CGPoint(x: 25, y: 15))
        let moved = selection.applying(to: original)
        XCTAssertEqual(moved[2].cgPoints, [CGPoint(x: 45, y: 75), CGPoint(x: 200, y: 60)])
        XCTAssertEqual(selection.preview.last, moved[2])
        XCTAssertEqual(moved[1], b)
        let copied = ShapeCopies.make(moved, offset: CGPoint(x: 50, y: 50))
        XCTAssertEqual(copied[2].connectorAnchors?.map(\.targetID), [copied[0].id, copied[1].id])
        var detached = moved
        detached[2].detach(at: 0)
        detached[0] = a
        detached[1] = b.translated(by: CGPoint(x: 20, y: 0))
        let followed = ShapeConnectorAnchor.resolving(try reopened(detached))
        XCTAssertEqual(followed[2].cgPoints, [CGPoint(x: 45, y: 75), CGPoint(x: 220, y: 60)])
    }

    func testUndoRestoresTheUnsplitSegmentAndRemovesItsBranch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage()
        let bar = line(20, 100, 220, 100)
        try PageShapeDisk.save([bar], directory: root, pageID: page.id)
        let view = PageViewport(page: page, directory: root)
        view.addShape(line(100, 30, 100, 100), select: false)
        XCTAssertEqual(view.pageShapes.first?.vertices.count, 3)
        try XCTUnwrap(view.canvas.undoManager).undo()
        XCTAssertEqual(view.pageShapes, [bar])
        XCTAssertEqual(try PageShapeDisk.load(root, page.id), [bar])
    }
}
