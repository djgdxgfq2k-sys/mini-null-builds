import XCTest
import PencilKit
import PDFKit
@testable import NullMini

@MainActor final class LibraryOperationsTests: XCTestCase {
    func testCopyTitleIncrementsCleanlyWithoutStackingSuffixes() {
        XCTAssertEqual(LibraryOperations.copyTitle(for: "Mathe", existingTitles: []), "Mathe Kopie")
        XCTAssertEqual(LibraryOperations.copyTitle(for: "Mathe", existingTitles: ["Mathe Kopie"]), "Mathe Kopie 2")
        XCTAssertEqual(LibraryOperations.copyTitle(for: "Mathe", existingTitles: ["Mathe Kopie", "Mathe Kopie 2"]), "Mathe Kopie 3")
        XCTAssertEqual(LibraryOperations.copyTitle(for: "Mathe Kopie", existingTitles: ["Mathe Kopie"]), "Mathe Kopie 2")
        XCTAssertEqual(LibraryOperations.copyTitle(for: "Mathe Kopie 2", existingTitles: ["Mathe Kopie", "Mathe Kopie 2"]), "Mathe Kopie 3")
        XCTAssertEqual(LibraryOperations.copyTitle(for: "   ", existingTitles: []), "Unbenannt Kopie")
    }

    func testValidMoveDestinationsExcludeCyclesAndTrash() {
        let school = LibraryItem(id: "f-school", title: "Schule", folder: true)
        let math = LibraryItem(id: "f-math", parent: "f-school", title: "Mathe", folder: true)
        let algebra = LibraryItem(id: "f-alg", parent: "f-math", title: "Algebra", folder: true)
        let bio = LibraryItem(id: "f-bio", title: "Bio", folder: true)
        let trashed = LibraryItem(id: "f-old", title: "Alt", folder: true, trashed: true)
        let book = LibraryItem(id: "b-1", parent: "f-math", title: "Heft", folder: false, pages: [NotebookPage()])
        let all = [school, math, algebra, bio, trashed, book]
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Moving `f-math` + `b-1`: cannot move into `f-math` or its descendant `f-alg`, nor trashed `f-old`.
        let destinations = LibraryOperations.validMoveDestinations(
            for: Set(["f-math", "b-1"]),
            in: all,
            isTrashed: { byID[$0]?.trashed == true }
        )
        XCTAssertEqual(destinations.map(\.id), ["f-bio", "f-school"])
        XCTAssertEqual(LibraryOperations.folderPathLabel(for: "f-alg", lookup: { byID[$0] }), "Schule / Mathe / Algebra")
    }

    func testBatchDuplicateNotebooksCopiesAllAssetsAndSkipsFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let folder = try XCTUnwrap(store.add(title: "Physik", folder: true))
        let bookA = try XCTUnwrap(store.add(title: "Mechanik", parent: folder.id))
        let bookB = try XCTUnwrap(store.add(title: "Optik", parent: folder.id))
        let dirA = store.directory(bookA.id)
        let pageA = bookA.pages[0]

        let drawing = PKDrawing(strokes: [StrokeFactory.stroke(points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 40)], color: .black, width: 2)])
        try DrawingDisk.save(drawing, directory: dirA, page: pageA.id)
        let texts = [TextBox(text: "Kraft = Masse * Beschleunigung", x: 10, y: 20, width: 200, height: 40)]
        try JSONEncoder().encode(texts).write(to: dirA.appendingPathComponent(pageA.id + ".texts.json"), options: .atomic)
        try Data("orphan".utf8).write(to: dirA.appendingPathComponent(UUID().uuidString + ".drawing"), options: .atomic)
        if let cover = NotebookCover.make(color: "#2E4A7D") {
            try cover.write(to: NotebookCover.url(dirA), options: .atomic)
        }

        let copies = store.duplicateNotebooks([folder.id, bookA.id, bookB.id])
        XCTAssertEqual(copies.count, 2)
        let copyA = try XCTUnwrap(copies.first(where: { $0.title == "Mechanik Kopie" }))
        let copyB = try XCTUnwrap(copies.first(where: { $0.title == "Optik Kopie" }))
        XCTAssertEqual(copyA.parent, folder.id)
        XCTAssertEqual(copyB.parent, folder.id)
        XCTAssertNotEqual(copyA.id, bookA.id)

        let copyDirA = store.directory(copyA.id)
        XCTAssertEqual(try DrawingDisk.load(copyDirA, pageA.id).strokes.count, 1)
        XCTAssertEqual(NotebookTextSearch.textBoxContents(for: pageA.id, in: copyDirA), ["Kraft = Masse * Beschleunigung"])
        XCTAssertTrue(NotebookCover.exists(copyDirA))
        XCTAssertTrue(PageEditing.orphanedFiles(for: copyA, in: copyDirA).isEmpty)
    }

    func testBatchMoveMovesMultipleItemsAndPreventsCycles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let srcFolder = try XCTUnwrap(store.add(title: "Quelle", folder: true))
        let dstFolder = try XCTUnwrap(store.add(title: "Ziel", folder: true))
        let childFolder = try XCTUnwrap(store.add(title: "Unterordner", parent: srcFolder.id, folder: true))
        let book1 = try XCTUnwrap(store.add(title: "Heft 1", parent: srcFolder.id))
        let book2 = try XCTUnwrap(store.add(title: "Heft 2", parent: nil))

        store.move([book1.id, book2.id], into: dstFolder.id)
        XCTAssertEqual(store.item(book1.id)?.parent, dstFolder.id)
        XCTAssertEqual(store.item(book2.id)?.parent, dstFolder.id)

        // Attempting to move srcFolder into its own child must be ignored.
        store.move([srcFolder.id], into: childFolder.id)
        XCTAssertNil(store.item(srcFolder.id)?.parent)
    }

    func testLibraryAndDocumentSearchMatchTextBoxesOutlinesAndFolderPaths() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let bio = try XCTUnwrap(store.add(title: "Biologie", folder: true))
        var book = try XCTUnwrap(store.add(title: "Mitschriften", parent: bio.id))
        book.pages[0].outlineTitle = "Zellatmung Grundlagen"
        store.update(book)

        let dir = store.directory(book.id)
        let boxes = [
            TextBox(text: "ATP-Synthese in den Mitochondrien", x: 10, y: 10, width: 220, height: 40),
            TextBox(text: "Haftnotiz: Klausur am Freitag", x: 20, y: 80, width: 140, height: 140, color: "#FFE36E")
        ]
        try JSONEncoder().encode(boxes).write(to: dir.appendingPathComponent(book.pages[0].id + ".texts.json"), options: .atomic)

        XCTAssertTrue(LibraryOperations.matchesMetadata(item: book, query: "Biologie", folderPath: "Biologie"))
        XCTAssertTrue(LibraryOperations.matchesMetadata(item: book, query: "Zellatmung", folderPath: "Biologie"))
        XCTAssertFalse(LibraryOperations.matchesMetadata(item: book, query: "Mitochondrien", folderPath: "Biologie"))

        let libraryHits = await LibraryOperations.searchNotebookContent(items: store.items, root: store.root, query: "Mitochondrien")
        XCTAssertNotNil(libraryHits[book.id])
        XCTAssertTrue(libraryHits[book.id]?.contains("Mitochondrien") == true)

        let stickyHits = await NotebookTextSearch.search(pages: book.pages, directory: dir, query: "Klausur", outlines: false, includeHandwriting: false)
        XCTAssertEqual(stickyHits.map(\.0), [0])
        XCTAssertTrue(stickyHits[0].1.contains("Klausur"))

        let outlineHits = await NotebookTextSearch.search(pages: book.pages, directory: dir, query: "Zellatmung", outlines: true, includeHandwriting: false)
        XCTAssertEqual(outlineHits.map(\.0), [0])
    }

    func testPurgeDeletedPagesAndOrphanPruningCleanDiskWithoutTouchingLiveAssets() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.add(title: "Cleanup"))
        let dir = store.directory(book.id)
        let livePage = book.pages[0]

        let stroke = StrokeFactory.stroke(points: [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 50)], color: .black, width: 2)
        try DrawingDisk.save(PKDrawing(strokes: [stroke]), directory: dir, page: livePage.id)
        try JSONEncoder().encode([TextBox(text: "Keep me", x: 0, y: 0, width: 100, height: 30)]).write(
            to: dir.appendingPathComponent(livePage.id + ".texts.json"), options: .atomic
        )
        if let cover = NotebookCover.make(color: "#2F7D4A") {
            try cover.write(to: NotebookCover.url(dir), options: .atomic)
        }
        // Unrelated custom note file must never be deleted by orphan pruning.
        let customFile = dir.appendingPathComponent("notes.custom")
        try Data("safe".utf8).write(to: customFile, options: .atomic)

        // Stray orphaned files from a vanished page.
        let orphanDrawing = dir.appendingPathComponent(UUID().uuidString + ".drawing")
        let orphanImage = dir.appendingPathComponent("img-" + UUID().uuidString + ".png")
        try Data("old".utf8).write(to: orphanDrawing, options: .atomic)
        try Data("img".utf8).write(to: orphanImage, options: .atomic)

        // Clear the live page -> original page moves into `deletedPages`, so its files are NOT orphans yet.
        _ = try PageEditing.remove(livePage.id, clearOnly: true, bookID: book.id, store: store)
        let updated = try XCTUnwrap(store.item(book.id))
        let prunedBeforePurge = PageEditing.pruneOrphanedFiles(for: updated, in: dir)
        XCTAssertEqual(prunedBeforePurge, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanDrawing.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphanImage.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: DrawingDisk.url(dir, livePage.id).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: customFile.path))
        XCTAssertTrue(NotebookCover.exists(dir))

        // Purging deletedPages removes the cleared page's sidecars on disk.
        let prunedAfterPurge = try PageEditing.purgeDeletedPages(bookID: book.id, store: store)
        XCTAssertEqual(prunedAfterPurge, 2)
        XCTAssertNil(store.item(book.id)?.deletedPages)
        XCTAssertFalse(FileManager.default.fileExists(atPath: DrawingDisk.url(dir, livePage.id).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(livePage.id + ".texts.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: customFile.path))
        XCTAssertTrue(NotebookCover.exists(dir))
    }

    private func makeStore() -> (LibraryStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (LibraryStore(root: root), root)
    }

    func testPruneKeepsOriginalArchiveOfConvertedImportAndItsDuplicate() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var book = try XCTUnwrap(store.add(title: "Import"))
        book.originalName = "Import.goodnotes"
        for i in book.pages.indices { book.pages[i].sourceNotes = nil }
        store.update(book)
        let dir = store.directory(book.id)
        let original = dir.appendingPathComponent("original.goodnotes")
        let attachment = dir.appendingPathComponent("attachment-1.bin")
        try Data("zip".utf8).write(to: original)
        try Data("att".utf8).write(to: attachment)
        XCTAssertEqual(PageEditing.pruneOrphanedFiles(for: book, in: dir), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: attachment.path))
        let copy = try XCTUnwrap(store.duplicateNotebooks([book.id]).first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.directory(copy.id).appendingPathComponent("original.goodnotes").path))
    }

    func testTemplateChangeKeepsPDFSoUndoStillWorks() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var book = try XCTUnwrap(store.add(title: "PDF"))
        let dir = store.directory(book.id)
        book.pages[0].pdf = "background.pdf"
        store.update(book)
        let pdf = dir.appendingPathComponent("background.pdf")
        try Data("%PDF".utf8).write(to: pdf)
        let before = try XCTUnwrap(store.item(book.id))
        try PageEditing.updateTemplate(book.pages[0].id, paper: "lined", paperColor: nil, size: nil, customTemplatePDF: nil, bookID: book.id, store: store)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdf.path))
        store.update(before)
        XCTAssertEqual(store.item(book.id)?.pages[0].pdf, "background.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdf.path))
    }

    func testUnreadableImageSidecarNeverMakesImagesOrphans() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try XCTUnwrap(store.add(title: "Images"))
        let dir = store.directory(book.id)
        let image = dir.appendingPathComponent("img-keep.png")
        try Data("png".utf8).write(to: image)
        try Data("not json".utf8).write(to: PageImageDisk.url(dir, book.pages[0].id))
        XCTAssertEqual(PageEditing.pruneOrphanedFiles(for: book, in: dir), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
    }

    func testPaperSelectionCreatesAndOpensTheChosenNotebook() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let preset = try XCTUnwrap(BuiltinPaperPreset.all.first { $0.width > $0.height })
        let previousCount = store.items.count
        XCTAssertTrue(preset.createNotebook(in: store))
        try store.save()
        XCTAssertEqual(store.items.count, previousCount + 1)
        let book = try XCTUnwrap(store.item(store.active))
        XCTAssertEqual(book.title, preset.title)
        let page = try XCTUnwrap(book.pages.first)
        XCTAssertEqual(page.paper, preset.paper)
        XCTAssertEqual(page.paperColor, preset.paperColor)
        XCTAssertEqual(page.width, preset.width)
        XCTAssertEqual(page.height, preset.height)
    }

    func testBuiltinPaperPresetsHaveUniqueIDsAndPositiveSizes() {
        let presets = BuiltinPaperPreset.all
        XCTAssertEqual(Set(presets.map(\.id)).count, presets.count)
        for preset in presets {
            XCTAssertGreaterThan(preset.width, 100)
            XCTAssertGreaterThan(preset.height, 100)
        }
    }
}
