import XCTest
import PencilKit
@testable import NullMini

@MainActor final class SaveRecoveryTests: XCTestCase {
    private func ink(_ y: CGFloat) -> PKDrawing {
        PKDrawing(strokes: [StrokeFactory.stroke(points: [CGPoint(x: 10, y: y), CGPoint(x: 70, y: y)], color: .black, width: 3)])
    }

    func testInterruptedIndexAndInkReplayWithAttachmentsInOrderOnlyOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Test"))
        let oldPage = book.pages[0]
        let directory = store.directory(book.id)
        let added = NotebookPage(pdf: "added.pdf")
        let attachment = Data("attachment".utf8)
        try attachment.write(to: directory.appendingPathComponent("added.pdf"))
        book.pages.insert(added, at: 0)
        var next = store.items
        let position = try XCTUnwrap(next.firstIndex(where: { $0.id == book.id }))
        next[position] = book
        let old = try Data(contentsOf: root.appendingPathComponent("library.json"))
        let index = try SaveRecovery.Pending(book: nil, name: "library.json", base: SaveRecovery.digest(old),
                                             contents: JSONEncoder().encode(next)).stage(in: root)
        let pageFile = try SaveRecovery.Pending(book: book.id, name: added.id + ".drawing", base: nil,
                                                contents: ink(22).dataRepresentation()).stage(in: root)
        for _ in 0..<2 {
            let reopened = LibraryStore(root: root)
            XCTAssertNil(reopened.error)
            XCTAssertEqual(reopened.item(book.id)?.pages.map(\.id), [added.id, oldPage.id])
            XCTAssertEqual(try DrawingDisk.load(directory, added.id).strokes.count, 1)
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("added.pdf")), attachment)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pageFile.path))
    }

    func testStaleWindowCannotReplaceInkAndAlternativeCanBeRestored() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.add(title: "Windows"))
        let directory = store.directory(book.id)
        let page = book.pages[0]
        let url = DrawingDisk.url(directory, page.id)
        let first = PageFileWriter(url), stale = PageFileWriter(url)
        let newest = ink(33).dataRepresentation(), other = ink(88).dataRepresentation()
        try first.write(newest)
        XCTAssertThrowsError(try stale.write(other)) { XCTAssertTrue($0 is PreservedEdit) }
        XCTAssertThrowsError(try stale.write(other))
        XCTAssertEqual(try Data(contentsOf: url), newest)
        let alternatives = try NotebookHistory.versions(book.id, root: root)
        XCTAssertEqual(alternatives.count, 1)
        let copy = try XCTUnwrap(alternatives.first)
        XCTAssertEqual(copy.reason, .recovery)
        try NotebookHistory.restore(copy, pageID: page.id, store: store)
        XCTAssertEqual(try Data(contentsOf: url), other)
    }

    func testInterruptedCompetingWritesPreserveLiveFileAndOnlyValidAlternative() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.add(title: "Conflict"))
        let name = book.pages[0].id + ".texts.json"
        let file = store.directory(book.id).appendingPathComponent(name)
        let valid = try JSONEncoder().encode([TextBox(text: "Alternative", x: 1, y: 1, width: 100, height: 50)])
        let live = Data("[]".utf8)
        try live.write(to: file)
        _ = try SaveRecovery.Pending(book: book.id, name: name, base: nil, contents: valid).stage(in: root)
        let invalid = try SaveRecovery.Pending(book: book.id, name: name, base: SaveRecovery.digest(live),
                                               contents: Data("{}".utf8)).stage(in: root)
        XCTAssertNotNil(LibraryStore(root: root).error)
        XCTAssertEqual(try Data(contentsOf: file), live)
        let alternatives = try NotebookHistory.versions(book.id, root: root)
        XCTAssertEqual(alternatives.count, 1)
        let copy = try XCTUnwrap(alternatives.first)
        XCTAssertEqual(try Data(contentsOf: NotebookHistory.files(copy, root: root).appendingPathComponent(name)), valid)
        XCTAssertTrue(FileManager.default.fileExists(atPath: invalid.path))
    }

    func testCheckpointFlushesUnscheduledInkAndDeferredLibraryEdits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Before"))
        let directory = store.directory(book.id), page = book.pages[0]
        let commands = CanvasCommands()
        let coordinator = CanvasSurface.Coordinator(page: page, directory: directory, commands: commands)
        let view = PageViewport(page: page, directory: directory)
        coordinator.attach(view)
        view.canvas.drawing = ink(40)
        coordinator.canvasViewDrawingDidChange(view.canvas)
        book.title = "After"
        store.update(book, deferred: true)
        store.checkpoint()
        XCTAssertNil(store.error)
        XCTAssertEqual(try DrawingDisk.load(directory, page.id).strokes.count, 1)
        XCTAssertEqual(LibraryStore(root: root).item(book.id)?.title, "After")
    }

    func testOnlyVerifiedPendingIndexCanRecoverCorruptionAndOriginalIsKept() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.add(title: "Recover"))
        let index = root.appendingPathComponent("library.json")
        let data = try Data(contentsOf: index)
        let journal = try SaveRecovery.Pending(book: nil, name: "library.json", base: nil, contents: data).stage(in: root)
        let damaged = Data("damaged".utf8)
        try damaged.write(to: index)
        let reopened = LibraryStore(root: root)
        XCTAssertNotNil(reopened.error)
        XCTAssertEqual(reopened.item(book.id), book)
        XCTAssertEqual(try Data(contentsOf: journal.appendingPathExtension("damaged")), damaged)
        XCTAssertEqual(try Data(contentsOf: index), data)
    }

    func testConflictingIndexMakesAnOrphanedNotebookAccessible() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.add(title: "Live"))
        let orphan = LibraryItem(title: "Orphan", pages: [NotebookPage()])
        try FileManager.default.createDirectory(at: store.directory(orphan.id), withIntermediateDirectories: false)
        try DrawingDisk.save(ink(16), directory: store.directory(orphan.id), page: orphan.pages[0].id)
        _ = try SaveRecovery.Pending(book: nil, name: "library.json", base: nil,
                                     contents: JSONEncoder().encode([orphan])).stage(in: root)
        let reopened = LibraryStore(root: root)
        XCTAssertEqual(reopened.item(book.id), book)
        XCTAssertTrue(reopened.item(orphan.id)?.title.contains("Wiederherstellungskopie") == true)
        XCTAssertEqual(try DrawingDisk.load(reopened.directory(orphan.id), orphan.pages[0].id).strokes.count, 1)
        XCTAssertEqual(LibraryStore(root: root).items.filter { $0.id == orphan.id }.count, 1)
    }

    func testStaleLibraryStoreCannotOverwriteNewerIndex() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let stale = LibraryStore(root: root)
        let book = try XCTUnwrap(store.add(title: "Newer"))
        XCTAssertThrowsError(try stale.save())
        XCTAssertEqual(LibraryStore(root: root).item(book.id)?.title, "Newer")
    }
}
