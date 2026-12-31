import XCTest
@testable import NullMini

final class ExportSupportTests: XCTestCase {
    func testSanitizeKeepsPlainTitlesAndReplacesForbiddenCharacters() {
        XCTAssertEqual(ExportNaming.sanitize("AGENT_TEST_Share"), "AGENT_TEST_Share")
        XCTAssertEqual(ExportNaming.sanitize("Mathe: a/b\\c*?"), "Mathe- a-b-c--")
        XCTAssertEqual(ExportNaming.sanitize("  Bio \n  Heft  "), "Bio Heft")
        XCTAssertEqual(ExportNaming.sanitize("..hidden."), "hidden")
        XCTAssertEqual(ExportNaming.sanitize(""), "Export")
        XCTAssertEqual(ExportNaming.sanitize("///"), "---")
        XCTAssertEqual(ExportNaming.sanitize("   "), "Export")
        XCTAssertEqual(ExportNaming.sanitize(String(repeating: "a", count: 300)).count, 100)
    }

    func testPageAndDefaultNamesHaveNoRandomSuffixOrUUID() {
        XCTAssertEqual(ExportNaming.pageName(title: "Physik", page: 3), "Physik - Seite 3")
        XCTAssertEqual(ExportNaming.defaultName(title: "Physik", pageIndices: [2], totalPages: 10), "Physik - Seite 3")
        XCTAssertEqual(ExportNaming.defaultName(title: "Physik", pageIndices: [2], totalPages: 1), "Physik")
        XCTAssertEqual(ExportNaming.defaultName(title: "Physik", pageIndices: [0, 1], totalPages: 10), "Physik")
        XCTAssertEqual(ExportNaming.defaultName(title: "Physik", pageIndices: nil, totalPages: 10), "Physik")
        XCTAssertEqual(ExportNaming.stripExtension("Heft.PDF", ext: "pdf"), "Heft")
        XCTAssertEqual(ExportNaming.stripExtension("Heft", ext: "pdf"), "Heft")
    }

    func testExportFileURLUsesCleanNameInUniqueDirectory() throws {
        let first = try ExportFiles.url(name: "Heft/1", ext: "pdf")
        let second = try ExportFiles.url(name: "Heft/1", ext: "pdf")
        defer { ExportFiles.remove(first); ExportFiles.remove(second) }
        XCTAssertEqual(first.lastPathComponent, "Heft-1.pdf")
        XCTAssertEqual(second.lastPathComponent, "Heft-1.pdf")
        XCTAssertNotEqual(first.deletingLastPathComponent(), second.deletingLastPathComponent())
    }

    func testRangeParsing() {
        XCTAssertEqual(ExportRange.parse("1-3, 5, 8", pageCount: 10), [0, 1, 2, 4, 7])
        XCTAssertEqual(ExportRange.parse("3-", pageCount: 5), [2, 3, 4])
        XCTAssertEqual(ExportRange.parse("-2", pageCount: 5), [0, 1])
        XCTAssertEqual(ExportRange.parse("4–2", pageCount: 5), [1, 2, 3])
        XCTAssertEqual(ExportRange.parse("0, 99, x, 2;3", pageCount: 5), [1, 2])
        XCTAssertEqual(ExportRange.parse("-", pageCount: 5), [])
        XCTAssertEqual(ExportRange.parse("1-9", pageCount: 3), [0, 1, 2])
        XCTAssertEqual(ExportRange.parse("1", pageCount: 0), [])
    }

    func testScopePageSelection() {
        XCTAssertEqual(ExportScope.pageIndices(scope: .all, pageCount: 3, currentIndex: 1, selection: []), [0, 1, 2])
        XCTAssertEqual(ExportScope.pageIndices(scope: .currentPage, pageCount: 3, currentIndex: 1, selection: []), [1])
        XCTAssertEqual(ExportScope.pageIndices(scope: .currentPage, pageCount: 3, currentIndex: 9, selection: []), [2])
        XCTAssertEqual(ExportScope.pageIndices(scope: .selection, pageCount: 3, currentIndex: 0, selection: [2, 0, 7, -1]), [0, 2])
        XCTAssertEqual(ExportScope.pageIndices(scope: .all, pageCount: 0, currentIndex: 0, selection: []), [])
    }

    func testTargetsExpandFoldersAndSkipTrash() {
        var folder = LibraryItem(title: "Ordner"); folder.folder = true
        var inside = LibraryItem(title: "Drin"); inside.parent = folder.id; inside.pages = [NotebookPage()]
        var trashed = LibraryItem(title: "Weg"); trashed.parent = folder.id; trashed.pages = [NotebookPage()]; trashed.trashed = true
        var empty = LibraryItem(title: "Leer"); empty.parent = folder.id
        var loose = LibraryItem(title: "Lose"); loose.pages = [NotebookPage()]
        let items = [folder, inside, trashed, empty, loose]
        XCTAssertEqual(ExportTargets.notebooks(ids: [folder.id, loose.id, loose.id], items: items).map(\.title), ["Drin", "Lose"])
    }

    func testReadOnlyPageMenuPreservesSharingButExcludesEdits() {
        XCTAssertEqual(PageMenuAction.allCases.filter(\.availableWhenReading), [.copy, .export, .window])
    }

    func testInkBoxUsesTheCroppedPageOriginAndFlipsVisionCoordinates() {
        let crop = CGRect(x: 50, y: 120, width: 400, height: 200)
        let box = CGRect(x: 0.25, y: 0.5, width: 0.5, height: 0.25)
        XCTAssertEqual(PDFInkText.pageRect(box, in: crop), CGRect(x: 150, y: 170, width: 200, height: 50))
    }

    @MainActor func testExportRendersPDFAndPNGWithCleanNames() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Export Heft"))
        book.pages.append(NotebookPage()); store.update(book)
        let item = try XCTUnwrap(store.item(book.id))
        let directory = store.directory(book.id)

        let all = try ExportRenderer.render(item: item, directory: directory, options: ExportOptions())
        defer { all.forEach { ExportFiles.remove($0) } }
        XCTAssertEqual(all.map(\.lastPathComponent), ["Export Heft.pdf"])

        let one = try ExportRenderer.render(item: item, directory: directory, options: ExportOptions(pageIndices: [1]))
        defer { one.forEach { ExportFiles.remove($0) } }
        XCTAssertEqual(one.map(\.lastPathComponent), ["Export Heft - Seite 2.pdf"])

        let images = try ExportRenderer.render(item: item, directory: directory, options: ExportOptions(format: .image, includeAnnotations: false))
        defer { images.forEach { ExportFiles.remove($0) } }
        XCTAssertEqual(images.map(\.lastPathComponent), ["Export Heft - Seite 1.png", "Export Heft - Seite 2.png"])

        let zipped = try ExportRenderer.render(item: item, directory: directory, options: ExportOptions(format: .image, zipImages: true))
        defer { zipped.forEach { ExportFiles.remove($0) } }
        XCTAssertEqual(zipped.map(\.lastPathComponent), ["Export Heft.zip"])

        let singleZip = try ExportRenderer.render(item: item, directory: directory,
                                                  options: ExportOptions(format: .image, pageIndices: [1], zipImages: true))
        defer { singleZip.forEach { ExportFiles.remove($0) } }
        XCTAssertEqual(singleZip.map(\.lastPathComponent), ["Export Heft - Seite 2.zip"])

        XCTAssertThrowsError(try ExportRenderer.render(item: item, directory: directory, options: ExportOptions(pageIndices: [42])))
    }
}
