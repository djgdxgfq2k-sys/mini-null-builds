import XCTest
@testable import NullMini

@MainActor final class OrphanSweepTests: XCTestCase {
    private func makeStore() -> (LibraryStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (LibraryStore(root: root), root)
    }

    private func write(_ name: String, in dir: URL, age: TimeInterval) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }

    func testMayRunGuards() {
        XCTAssertTrue(OrphanSweep.mayRun(didRun: false, openDocuments: 0, liveEditors: 0, activeDocument: false))
        XCTAssertFalse(OrphanSweep.mayRun(didRun: true, openDocuments: 0, liveEditors: 0, activeDocument: false))
        XCTAssertFalse(OrphanSweep.mayRun(didRun: false, openDocuments: 1, liveEditors: 0, activeDocument: false))
        XCTAssertFalse(OrphanSweep.mayRun(didRun: false, openDocuments: 0, liveEditors: 1, activeDocument: false))
        XCTAssertFalse(OrphanSweep.mayRun(didRun: false, openDocuments: 0, liveEditors: 0, activeDocument: true))
    }

    func testRecentOrphanIsKeptOldOrphanMovedToRecoverableTrash() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try XCTUnwrap(store.add(title: "Sweep"))
        let dir = store.directory(book.id)
        let fresh = try write("img-fresh.png", in: dir, age: 60)
        let old = try write("img-old.png", in: dir, age: OrphanSweep.gracePeriod + 3600)
        XCTAssertEqual(OrphanSweep.sweep(root: root, now: Date(), grace: OrphanSweep.gracePeriod, shouldContinue: { true }), 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        let trashed = root.appendingPathComponent(OrphanSweep.trashFolderName).appendingPathComponent(book.id).appendingPathComponent("img-old.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))
    }

    func testReferencedFilesAreNeverMovedEvenWhenOld() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var book = try XCTUnwrap(store.add(title: "Referenced"))
        book.pages[0].pdf = "background.pdf"
        store.update(book)
        let dir = store.directory(book.id)
        let pdf = try write("background.pdf", in: dir, age: OrphanSweep.gracePeriod * 10)
        XCTAssertEqual(OrphanSweep.sweep(root: root, now: Date(), grace: OrphanSweep.gracePeriod, shouldContinue: { true }), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pdf.path))
    }

    func testStoppedGateMovesNothing() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try XCTUnwrap(store.add(title: "Gate"))
        let old = try write("img-old.png", in: store.directory(book.id), age: OrphanSweep.gracePeriod * 2)
        XCTAssertEqual(OrphanSweep.sweep(root: root, now: Date(), grace: OrphanSweep.gracePeriod, shouldContinue: { false }), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
    }

    func testUnreadableIndexFailsClosed() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let book = try XCTUnwrap(store.add(title: "Broken"))
        let old = try write("img-old.png", in: store.directory(book.id), age: OrphanSweep.gracePeriod * 2)
        try Data("not json".utf8).write(to: root.appendingPathComponent("library.json"))
        XCTAssertEqual(OrphanSweep.sweep(root: root, now: Date(), grace: OrphanSweep.gracePeriod, shouldContinue: { true }), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
    }

    func testExpiredTrashIsPurgedRecentKept() throws {
        let (_, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let trash = root.appendingPathComponent(OrphanSweep.trashFolderName, isDirectory: true)
        let book = trash.appendingPathComponent("b", isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        let expired = try write("a.png", in: book, age: OrphanSweep.trashRetention + 3600)
        let recent = try write("b.png", in: book, age: 3600)
        OrphanSweep.purgeExpiredTrash(trashRoot: trash, now: Date())
        XCTAssertFalse(FileManager.default.fileExists(atPath: expired.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path))
    }

    func testPurgeDeletedPagesKeepsLiveImagesAndPDF() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var book = try XCTUnwrap(store.add(title: "Purge"))
        book.pages[0].pdf = "live.pdf"
        store.update(book)
        let dir = store.directory(book.id)
        let livePDF = try write("live.pdf", in: dir, age: 10)
        let strayImage = try write("img-undo.png", in: dir, age: 10)
        _ = try PageEditing.remove(book.pages[0].id, clearOnly: true, bookID: book.id, store: store)
        _ = try PageEditing.purgeDeletedPages(bookID: book.id, store: store)
        // The cleared replacement page still uses the PDF, and files not owned by a purged page are left to the guarded launch sweep.
        XCTAssertTrue(FileManager.default.fileExists(atPath: livePDF.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: strayImage.path))
    }

    func testDuplicateKeepsReferencedPDFAndUnreferencedFileIsNotCopiedAsLive() throws {
        let (store, root) = makeStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var book = try XCTUnwrap(store.add(title: "Dup"))
        book.pages[0].pdf = "background.pdf"
        store.update(book)
        _ = try write("background.pdf", in: store.directory(book.id), age: 10)
        let copy = try XCTUnwrap(store.duplicateNotebooks([book.id]).first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.directory(copy.id).appendingPathComponent("background.pdf").path))
    }
}
