import XCTest
import PencilKit
@testable import NullMini

@MainActor final class NotebookHistoryTests: XCTestCase {
    func testOnePageThenWholeBookAndReturnToPreviousStateAfterReopening() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Old"))
        let dir = store.directory(book.id)
        let a = book.pages[0], b = NotebookPage()
        book.pages.append(b)
        let asset = dir.appendingPathComponent("shared.png")
        let image = PageImage(file: "shared.png", x: 1, y: 1, width: 10, height: 10)
        try Data([1]).write(to: asset)
        try PageImageDisk.save([image], directory: dir, pageID: a.id)
        try PageImageDisk.save([image], directory: dir, pageID: b.id)
        let oldInk = PKDrawing(strokes: [StrokeFactory.stroke(points: [.zero, CGPoint(x: 25, y: 36)], color: .blue, width: 3)])
        try DrawingDisk.save(oldInk, directory: dir, page: a.id)
        store.update(book)
        let original = try NotebookHistory.capture(book, root: root, reason: .manual)
        try Data([2]).write(to: asset)
        try DrawingDisk.save(PKDrawing(), directory: dir, page: a.id)
        let neighbour = PageImageDisk.url(dir, b.id)
        let neighbourBytes = try Data(contentsOf: neighbour)
        book.pages.reverse()
        book.pages[0].paper = "grid"
        book.pages[1].paper = "blank"
        book.title = "Current"
        store.update(book)
        let reopened = LibraryStore(root: root)
        let version = try XCTUnwrap(NotebookHistory.versions(book.id, root: root).first)
        XCTAssertEqual(version.id, original.id)
        try NotebookHistory.restore(version, pageID: a.id, store: reopened)
        let single = try XCTUnwrap(reopened.item(book.id))
        XCTAssertEqual(single.title, "Current")
        XCTAssertEqual(single.pages.map(\.id), [b.id, a.id])
        XCTAssertEqual(single.pages[0], book.pages[0])
        XCTAssertEqual(single.pages[1], a)
        XCTAssertEqual(try Data(contentsOf: neighbour), neighbourBytes)
        XCTAssertEqual(try Data(contentsOf: asset), Data([2]))
        let restored = try XCTUnwrap(PageImageDisk.load(dir, a.id).first)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(restored.file)), Data([1]))
        XCTAssertEqual(try DrawingDisk.load(dir, a.id).strokes.count, 1)
        let safety = try XCTUnwrap(NotebookHistory.versions(book.id, root: root).first { $0.reason == .beforeRestore })
        try NotebookHistory.restore(version, store: reopened)
        XCTAssertEqual(reopened.item(book.id)?.title, "Old")
        XCTAssertEqual(reopened.item(book.id)?.pages.map(\.id), [a.id, b.id])
        XCTAssertEqual(try Data(contentsOf: asset), Data([1]))
        try NotebookHistory.restore(safety, store: reopened)
        let final = LibraryStore(root: root)
        XCTAssertEqual(final.item(book.id)?.pages, book.pages)
        XCTAssertEqual(final.item(book.id)?.title, "Current")
        XCTAssertEqual(try DrawingDisk.load(dir, a.id).strokes.count, 0)
        XCTAssertEqual(try Data(contentsOf: asset), Data([2]))
    }

    func testSelectOlderDeletedPageAndUndoByRestoringSafetyVersion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        var book = try XCTUnwrap(store.add(title: "Deleted"))
        let a = book.pages[0], b = NotebookPage(), c = NotebookPage()
        book.pages = [a, b, c]
        store.update(book)
        try PageEditing.remove(a.id, clearOnly: false, bookID: book.id, store: store)
        try PageEditing.remove(b.id, clearOnly: false, bookID: book.id, store: store)
        let reopened = LibraryStore(root: root)
        try NotebookHistory.restoreDeleted(a.id, bookID: book.id, store: reopened)
        XCTAssertEqual(reopened.item(book.id)?.pages, [c, a])
        XCTAssertEqual(reopened.item(book.id)?.deletedPages, [b])
        let safety = try XCTUnwrap(NotebookHistory.versions(book.id, root: root).first)
        try NotebookHistory.restore(safety, store: reopened)
        XCTAssertEqual(reopened.item(book.id)?.pages, [c])
        XCTAssertEqual(reopened.item(book.id)?.deletedPages, [a, b])
    }

    func testInterruptedRestoreFollowsIndexCommitPoint() throws {
        for committed in [false, true] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = LibraryStore(root: root)
            var book = try XCTUnwrap(store.add(title: "Before"))
            let transaction = root.appendingPathComponent(".restore")
            let fm = FileManager.default
            try fm.createDirectory(at: transaction, withIntermediateDirectories: false)
            let live = store.directory(book.id)
            let attachment = live.appendingPathComponent("sample.png")
            try Data([1]).write(to: attachment)
            book.modified = book.modified.addingTimeInterval(60)
            book.title = "After"
            let record = NotebookHistory.RestoreRecord(book: book.id, modified: book.modified)
            try JSONEncoder().encode(record).write(to: transaction.appendingPathComponent("record.json"))
            try fm.moveItem(at: live, to: transaction.appendingPathComponent("old"))
            try fm.createDirectory(at: live, withIntermediateDirectories: false)
            try Data([2]).write(to: attachment)
            if committed { try store.acceptSynced(book) }
            let reopened = LibraryStore(root: root)
            XCTAssertNil(reopened.error)
            XCTAssertEqual(reopened.item(book.id)?.title, committed ? "After" : "Before")
            XCTAssertEqual(try Data(contentsOf: attachment), committed ? Data([2]) : Data([1]))
            XCTAssertFalse(fm.fileExists(atPath: transaction.path))
        }
    }

    func testIncompleteVersionCannotReplaceLiveBookAndHistoryIsOutsideExport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let book = try XCTUnwrap(store.add(title: "Retention"))
        let dir = store.directory(book.id)
        let attachment = dir.appendingPathComponent("evidence.png")
        try Data([3]).write(to: attachment)
        let version = try NotebookHistory.capture(book, root: root, reason: .opening)
        XCTAssertEqual(try NotebookHistory.capture(book, root: root, reason: .opening).id, version.id)
        try FileManager.default.removeItem(at: NotebookHistory.files(version, root: root).appendingPathComponent("evidence.png"))
        XCTAssertThrowsError(try NotebookHistory.restore(version, store: store))
        XCTAssertEqual(try Data(contentsOf: attachment), Data([3]))
        let archive = root.appendingPathComponent("export.nullmini")
        try NotebookArchive.exportNative(item: book, directory: dir, to: archive)
        XCTAssertFalse(try NotebookArchive.entries(archive).keys.contains { $0.contains(".versions") || $0.contains("version.json") })
        store.deletePermanently(book.id)
        XCTAssertTrue(try NotebookHistory.versions(book.id, root: root).isEmpty)
    }
}
