import XCTest
import PDFKit
import PencilKit
import UIKit
@testable import NullMini

/// Bounded, synthetic regression cases; real Pencil latency, RSS and battery need an iPad.
@MainActor final class ExtendedReleaseTests: XCTestCase {
    private func workspace() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testLargeSelectionAndRepeatedEraseSurviveSaving() throws {
        let root = try workspace()
        let page = NotebookPage()
        let count = 120
        func lines(_ x: CGFloat, _ color: UIColor) -> [PKStroke] {
            (0..<count).map { row in
                let y = CGFloat(20 + row * 6)
                return StrokeFactory.stroke(points: [CGPoint(x: x, y: y), CGPoint(x: x + 120, y: y)], color: color, width: 2)
            }
        }
        let original = PKDrawing(strokes: lines(20, .black) + lines(300, .blue))
        let polygon = LassoSelection.rectangle(from: CGPoint(x: 0, y: 0), to: CGPoint(x: 180, y: 760))
        let selected = LassoSelection.indices(in: original, polygon: polygon, rectangular: true)
        XCTAssertEqual(selected, IndexSet(integersIn: 0..<count))
        let (duplicated, copies) = LassoSelection.duplicated(original, selected, offset: CGPoint(x: 20, y: 20))
        XCTAssertEqual(duplicated.strokes.count, 3 * count)
        var edited = LassoSelection.removing(duplicated, copies)
        XCTAssertEqual(edited.strokes.count, 2 * count)
        for group in 0..<12 {
            let y = CGFloat(20 + group * 60)
            let path = [CGPoint(x: 80, y: y - 2), CGPoint(x: 80, y: y + 56)]
            edited = try XCTUnwrap(FilteredEraser.erase(edited, points: path, diameter: 2, style: .stroke, filters: EraserFilters()))
            XCTAssertEqual(edited.strokes.count, 2 * count - 10 * (group + 1))
            // Reopen persisted state after every erase batch, not just after the last one.
            try DrawingDisk.save(edited, directory: root, page: page.id)
            edited = try DrawingDisk.load(root, page.id)
        }
        XCTAssertEqual(edited.strokes.count, count)
        XCTAssertEqual(edited.strokes.map(\.renderBounds), Array(original.strokes.suffix(count)).map(\.renderBounds))
    }

    func testLargeSteppedExportPreservesPageOrderAndSource() async throws {
        let root = try workspace()
        let store = LibraryStore(root: root)
        var item = try XCTUnwrap(store.add(title: "Release fixture"))
        item.pages = (0..<60).map { index in
            NotebookPage(width: 120 + Double(index), height: 180, paper: "grid")
        }
        let directory = store.directory(item.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let page = item.pages[29]
        let drawing = PKDrawing(strokes: [StrokeFactory.stroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 70, y: 30)], color: .black, width: 2)])
        try DrawingDisk.save(drawing, directory: directory, page: page.id)
        let before = try DrawingDisk.load(directory, page.id).dataRepresentation()
        let sourceFiles = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        var progress: [Double] = []
        let outputs = try await ExportRenderer.renderInSteps(item: item, directory: directory, options: ExportOptions(), stripMetadata: true) { progress.append($0) }
        defer { outputs.forEach(ExportFiles.remove) }
        let pdf = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(outputs.first)))
        XCTAssertEqual(pdf.pageCount, 60)
        for index in 0..<60 {
            let bounds = try XCTUnwrap(pdf.page(at: index)).bounds(for: .mediaBox)
            XCTAssertEqual(bounds.width, 120 + CGFloat(index), accuracy: 0.01)
            XCTAssertEqual(bounds.height, 180, accuracy: 0.01)
        }
        XCTAssertEqual(progress, progress.sorted())
        XCTAssertEqual(progress.last, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), sourceFiles)
        XCTAssertEqual(try DrawingDisk.load(directory, page.id).dataRepresentation(), before)
    }
}
