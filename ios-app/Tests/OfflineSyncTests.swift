import XCTest
@testable import NullMini

final class OfflineSyncTests: XCTestCase {
    func testBothChangedUsesRevisionEvenIfServerClockRunsSlow() {
        var queue = SyncLedger()
        var book = LibraryItem(title: "Probe")
        queue.record(book.id, revision: "a")
        queue.acknowledge(book)
        XCTAssertEqual(queue.action(book, remote: "a", modified: 0), .none)
        XCTAssertEqual(queue.action(book, remote: "b", modified: 0), .download)
        book.modified = book.modified.addingTimeInterval(0.01)
        XCTAssertEqual(queue.action(book, remote: "a", modified: 0), .upload)
        XCTAssertEqual(queue.action(book, remote: "b", modified: 0), .conflict)
    }

    func testDurableCoalescingAndLateAck() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = SyncLedger.location(root: root, endpoint: .lanDefault)
        var queue = SyncLedger()
        let old = LibraryItem(title: "Probe")
        var new = old
        new.modified = old.modified.addingTimeInterval(0.1)
        queue.reconcile([old])
        queue.reconcile([new])
        queue.acknowledge(old)
        try queue.write(url)
        var restored = try SyncLedger.read(url)
        XCTAssertEqual(restored.pending, [new.id: new.modified])
        restored.acknowledge(new)
        restored.reconcile([new])
        XCTAssertTrue(restored.pending.isEmpty)
        XCTAssertNotEqual(url, SyncLedger.location(root: root, endpoint: ServerEndpoint(host: "example.test", port: 80, tls: false)))
    }
}
