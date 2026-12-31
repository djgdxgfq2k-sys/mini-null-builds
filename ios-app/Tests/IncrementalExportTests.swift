import XCTest
import PDFKit
@testable import NullMini

@MainActor final class IncrementalExportTests: XCTestCase {
    func testNativeRoundTripAndSteppedPDF() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var item = try XCTUnwrap(store.add(title: "Mixed"))
        item.pages = [NotebookPage(width: 120, height: 180, paper: "grid"), NotebookPage(width: 90, height: 140, rotation: 1)]
        let dir = store.directory(item.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let id = item.pages[0].id
        let line = PageShape(kind: .freehand, vertices: [.init(x: 4, y: 8), .init(x: 40, y: 42)], closed: false, strokeColor: "#234567", strokeWidth: 3)
        try PageShapeDisk.save([line], directory: dir, pageID: id)
        let boxes = [TextBox(text: "Probe", x: 8, y: 20, width: 90, height: 40)]
        try JSONEncoder().encode(boxes).write(to: dir.appendingPathComponent(id + ".texts.json"))
        let native = try await ExportRenderer.renderInSteps(item: item, directory: dir, options: ExportOptions(format: .native), stripMetadata: false) { _ in }
        defer { native.forEach(ExportFiles.remove) }
        let restored = try NotebookArchive.importFile(try XCTUnwrap(native.first), into: store, parent: nil)
        XCTAssertEqual(restored.pages, item.pages)
        XCTAssertEqual(try PageShapeDisk.load(store.directory(restored.id), id), [line])
        var progress: [Double] = []
        let files = try await ExportRenderer.renderInSteps(item: restored, directory: store.directory(restored.id), options: ExportOptions(), stripMetadata: false) { progress.append($0) }
        defer { files.forEach(ExportFiles.remove) }
        let doc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(files.first)))
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertEqual(doc.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 140, height: 90))
        XCTAssertEqual(progress, progress.sorted())
        XCTAssertEqual(progress.last, 1)
    }

    func testCancelAfterFirstPageLeavesSourceUntouched() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var item = try XCTUnwrap(store.add(title: "Cancel"))
        item.pages = (0..<30).map { _ in NotebookPage() }
        let directory = store.directory(item.id)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let before = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        let task = Task { @MainActor in
            try await ExportRenderer.renderInSteps(item: item, directory: directory, options: ExportOptions(), stripMetadata: true) { fraction in
                if fraction > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            let urls = try await task.value
            urls.forEach(ExportFiles.remove)
            XCTFail("Cancelled export was published")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), before)
    }
}
