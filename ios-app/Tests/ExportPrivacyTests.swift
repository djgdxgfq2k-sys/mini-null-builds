import XCTest
import PDFKit
import UIKit
import PencilKit
@testable import NullMini

@MainActor final class ExportPrivacyTests: XCTestCase {
    func testPrivateImageZIPUsesAnonymousEntryAndPreservesSourcePDF() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Private-Name"))
        let directory = store.directory(book.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("background.pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextAuthor as String: "FixtureAuthor"]
        let original = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100), format: format)
            .pdfData { $0.beginPage() }
        try original.write(to: url)
        book.pages[0].pdf = url.lastPathComponent
        book.pages[0].width = 100
        book.pages[0].height = 100
        for enabled in [false, true] {
            let options = ExportOptions(format: .image, zipImages: true)
            let urls = try ExportRenderer.render(item: book, directory: directory, options: options, stripMetadata: enabled)
            defer { urls.forEach(ExportFiles.remove) }
            let archive = try XCTUnwrap(urls.first)
            let name = enabled ? "Dokument" : book.title
            XCTAssertEqual(archive.lastPathComponent, name + ".zip")
            let png = try NotebookArchive.entry(name + ".png", in: archive)
            XCTAssertNotNil(UIImage(data: png))
            XCTAssertNil(png.range(of: Data("FixtureAuthor".utf8)))
        }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testPrivateSharingRemovesOutlineAndAutomaticNameButKeepsEditableInk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Private-Name"))
        book.pages[0].outlineTitle = "Private-Bookmark"
        let directory = store.directory(book.id)
        let stroke = StrokeFactory.stroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 30, y: 30)], color: .black, width: 3)
        try DrawingDisk.save(PKDrawing(strokes: [stroke]), directory: directory, page: book.pages[0].id)
        for enabled in [false, true] {
            let options = ExportOptions(format: .pdf, pdfMode: .editable)
            let urls = try ExportRenderer.render(item: book, directory: directory, options: options, stripMetadata: enabled)
            defer { urls.forEach(ExportFiles.remove) }
            let url = try XCTUnwrap(urls.first)
            XCTAssertEqual(url.lastPathComponent, enabled ? "Dokument.pdf" : "Private-Name.pdf")
            let pdf = try XCTUnwrap(PDFDocument(url: url))
            XCTAssertEqual(pdf.pageCount, 1)
            XCTAssertEqual(pdf.page(at: 0)?.annotations.count, 1)
            if enabled {
                XCTAssertEqual(pdf.outlineRoot?.numberOfChildren ?? 0, 0)
                XCTAssertNil(pdf.documentAttributes?[PDFDocumentAttribute.authorAttribute])
                XCTAssertNil(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute])
                XCTAssertNil(pdf.page(at: 0)?.annotations.first?.userName)
            } else {
                XCTAssertEqual(pdf.outlineRoot?.child(at: 0)?.label, "Private-Bookmark")
            }
        }
        XCTAssertEqual(book.pages.first?.outlineTitle, "Private-Bookmark")
        XCTAssertThrowsError(try ExportRenderer.render(item: book, directory: directory, options: ExportOptions(format: .native), stripMetadata: true))
        XCTAssertNoThrow(try ExportRenderer.checkArchiveSharing(stripMetadata: false))
    }
}
