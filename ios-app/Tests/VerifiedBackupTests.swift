import XCTest
import PencilKit
@testable import NullMini

@MainActor final class VerifiedBackupTests: XCTestCase {
    func testDamagedLaterVersionDoesNotReplaceGoodBackup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LibraryStore(root: root)
        let item = try XCTUnwrap(store.add(title: "Probe"))
        let dir = store.directory(item.id)
        let folder = root.appendingPathComponent("archives")
        let page = try XCTUnwrap(item.pages.first)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ink = StrokeFactory.stroke(points: [.zero, CGPoint(x: 12, y: 20)], color: .black, width: 2)
        try DrawingDisk.save(PKDrawing(strokes: [ink]), directory: dir, page: page.id)
        let first = try VerifiedBackup.create(item: item, directory: dir, folder: folder)
        let latest = try VerifiedBackup.create(item: item, directory: dir, folder: folder)
        XCTAssertNotEqual(first, latest)
        try Data([0, 1]).write(to: latest)
        XCTAssertThrowsError(try VerifiedBackup.verify(latest))
        XCTAssertNoThrow(try VerifiedBackup.verify(first))
        let copy = try NotebookArchive.importFile(first, into: store, parent: nil)
        XCTAssertNotEqual(copy.id, item.id)
        XCTAssertEqual(try DrawingDisk.load(store.directory(copy.id), page.id).strokes.count, 1)
        try Data([0, 1]).write(to: DrawingDisk.url(dir, page.id))
        XCTAssertThrowsError(try VerifiedBackup.create(item: item, directory: dir, folder: folder))
        XCTAssertEqual(VerifiedBackup.list(in: folder).count, 2)
    }
}
