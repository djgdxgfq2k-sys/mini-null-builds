import XCTest
import PencilKit
import UIKit
@testable import NullMini

/// Quick strokes are smoothed when a page loads and in the sharp tiles, never on the live canvas.
@MainActor final class InkSmoothingTests: XCTestCase {
    private func stroke(_ points: [CGPoint]) -> PKStroke {
        let controls = points.enumerated().map { i, p in PKStrokePoint(location: p, timeOffset: Double(i) / 60, size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2) }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: controls, creationDate: Date()))
    }
    private let sparse = [CGPoint(x: 50, y: 200), CGPoint(x: 100, y: 120), CGPoint(x: 160, y: 100), CGPoint(x: 220, y: 140), CGPoint(x: 260, y: 220)]

    func testSparseStrokeBecomesDenseAndKeepsItsLook() throws {
        let original = stroke(sparse)
        let result = try XCTUnwrap(InkSmoothing.smoothed(PKDrawing(strokes: [original])).strokes.first)
        XCTAssertGreaterThan(result.path.count, 50)
        XCTAssertEqual(result.ink.inkType, original.ink.inkType)
        XCTAssertEqual(result.path.map(\.size.width).max() ?? 0, 2, accuracy: 0.05)
        XCTAssertEqual(result.path.map(\.size.width).min() ?? 0, 2, accuracy: 0.05)
        XCTAssertEqual(result.renderBounds.minX, original.renderBounds.minX, accuracy: 2)
        XCTAssertEqual(result.renderBounds.minY, original.renderBounds.minY, accuracy: 2)
        XCTAssertEqual(result.renderBounds.maxX, original.renderBounds.maxX, accuracy: 2)
        XCTAssertEqual(result.renderBounds.maxY, original.renderBounds.maxY, accuracy: 2)
    }

    func testDenseStrokeAndArrowheadStayUntouched() {
        let dense = stroke((0...60).map { CGPoint(x: 50 + CGFloat($0), y: 100) })
        let arrow = stroke(GeometricInk.arrowhead([CGPoint(x: 40, y: 100), CGPoint(x: 100, y: 100)], width: 2))
        let result = InkSmoothing.smoothed(PKDrawing(strokes: [dense, arrow])).strokes
        XCTAssertEqual(result[0].path.count, dense.path.count)
        XCTAssertEqual(result[1].path.count, 3)
    }

    func testLoadingSmoothsWithoutAnUndoStepOrASave() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let page = NotebookPage(), commands = CanvasCommands()
        try DrawingDisk.save(PKDrawing(strokes: [stroke(sparse)]), directory: root, page: page.id)
        let before = try Data(contentsOf: DrawingDisk.url(root, page.id))
        let coordinator = CanvasSurface.Coordinator(page: page, directory: root, commands: commands)
        let view = PageViewport(page: page, directory: root); coordinator.attach(view)
        XCTAssertGreaterThan(view.canvas.drawing.strokes.first?.path.count ?? 0, 50)
        XCTAssertFalse(view.canvas.undoManager?.canUndo ?? true)
        XCTAssertTrue(coordinator.persist(force: false))
        XCTAssertEqual(try Data(contentsOf: DrawingDisk.url(root, page.id)), before)
    }
}
