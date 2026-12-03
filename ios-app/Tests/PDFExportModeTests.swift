import XCTest
import PencilKit
import PDFKit
@testable import NullMini

@MainActor final class PDFExportModeTests: XCTestCase {
    func testRotatedPagesAreAlwaysFlattened() {
        XCTAssertTrue(PDFExportSupport.usesAnnotations(mode: .editable, quarterTurns: 0))
        XCTAssertFalse(PDFExportSupport.usesAnnotations(mode: .editable, quarterTurns: 1))
        XCTAssertFalse(PDFExportSupport.usesAnnotations(mode: .flattened, quarterTurns: 0))
    }
    func testSearchableBoxesDropEmptyText() {
        let boxes = [TextBox(text: "Hallo", x: 0, y: 0, width: 10, height: 10), TextBox(text: "  \n", x: 0, y: 0, width: 10, height: 10)]
        XCTAssertEqual(PDFExportSupport.searchableBoxes(boxes).count, 1)
    }
    func testPdfRectFlipsVertically() {
        XCTAssertEqual(PDFExportSupport.pdfRect(CGRect(x: 10, y: 20, width: 30, height: 40), pageHeight: 100), CGRect(x: 10, y: 40, width: 30, height: 40))
    }
    func testSinglePointStrokeAndScaledWidthKeepInkSpec() {
        let dot = StrokeFactory.stroke(points: [CGPoint(x: 50, y: 50)], color: .black, width: 4)
        XCTAssertEqual(PDFExportSupport.inkSpecs(for: PKDrawing(strokes: [dot]), pageHeight: 600).count, 1)
        var scaled = StrokeFactory.stroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 90, y: 10)], color: .black, width: 4)
        let base = PDFExportSupport.inkSpecs(for: PKDrawing(strokes: [scaled]), pageHeight: 600)[0].lineWidth
        scaled.transform = CGAffineTransform(scaleX: 2, y: 2)
        let big = PDFExportSupport.inkSpecs(for: PKDrawing(strokes: [scaled]), pageHeight: 600)[0].lineWidth
        XCTAssertEqual(big, base * 2, accuracy: 0.01)
    }
    func testSinglePointFallbackKeepsFirstPointWhenInterpolationIsEmpty() {
        XCTAssertEqual(PDFExportSupport.strokeLocations(interpolated: [], first: CGPoint(x: 5, y: 6)), [CGPoint(x: 5, y: 6)])
        XCTAssertEqual(PDFExportSupport.strokeLocations(interpolated: [CGPoint(x: 1, y: 1), CGPoint(x: 2, y: 2)], first: CGPoint(x: 9, y: 9)).count, 2)
        XCTAssertTrue(PDFExportSupport.strokeLocations(interpolated: [], first: nil).isEmpty)
        let spec = InkAnnotationSpec(bounds: CGRect(x: 0, y: 0, width: 10, height: 10), points: [CGPoint(x: 5, y: 5)], color: .black, lineWidth: 3)
        XCTAssertTrue(PDFExportSupport.annotation(from: spec).shouldPrint)
    }
    func testPresentationIndexClamps() {
        XCTAssertEqual(PDFExportSupport.presentationIndex(current: 0, delta: -1, count: 3), 0)
        XCTAssertEqual(PDFExportSupport.presentationIndex(current: 2, delta: 1, count: 3), 2)
        XCTAssertEqual(PDFExportSupport.presentationIndex(current: 1, delta: 1, count: 3), 2)
        XCTAssertEqual(PDFExportSupport.presentationIndex(current: 0, delta: 1, count: 0), 0)
    }
    func testEditableExportKeepsInkAsAnnotationAndTextSearchable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Export"))
        book.pages[0].width = 400; book.pages[0].height = 600; book.pages[0].paper = "blank"; store.update(book)
        let page = book.pages[0], directory = store.directory(book.id)
        try DrawingDisk.save(PKDrawing(strokes: [StrokeFactory.stroke(points: [CGPoint(x: 40, y: 60), CGPoint(x: 120, y: 60)], color: .red, width: 6)]), directory: directory, page: page.id)
        try JSONEncoder().encode([TextBox(text: "Durchsuchbar", x: 10, y: 100, width: 200, height: 40)]).write(to: directory.appendingPathComponent(page.id + ".texts.json"))
        let item = try XCTUnwrap(store.item(book.id))
        let editable = directory.appendingPathComponent("editable.pdf"), flat = directory.appendingPathComponent("flat.pdf")
        try NotebookArchive.exportPDF(item: item, directory: directory, to: editable, mode: .editable)
        try NotebookArchive.exportPDF(item: item, directory: directory, to: flat, mode: .flattened)
        let e = try XCTUnwrap(PDFDocument(url: editable)?.page(at: 0)), f = try XCTUnwrap(PDFDocument(url: flat)?.page(at: 0))
        XCTAssertTrue(e.annotations.contains { $0.type == "Ink" })
        let inks = e.annotations.filter { $0.type == "Ink" }
        XCTAssertTrue(inks.allSatisfy { $0.shouldPrint })
        XCTAssertEqual(inks[0].border?.lineWidth ?? 0, 6, accuracy: 0.5)
        XCTAssertTrue(inks.contains { $0.bounds.insetBy(dx: -2, dy: -2).contains(CGPoint(x: 40, y: 540)) && $0.bounds.insetBy(dx: -2, dy: -2).contains(CGPoint(x: 120, y: 540)) })
        XCTAssertFalse(f.annotations.contains { $0.type == "Ink" })
        XCTAssertTrue((e.string ?? "").contains("Durchsuchbar"))
        XCTAssertTrue((f.string ?? "").contains("Durchsuchbar"))
    }
}
