import XCTest
@testable import NullMini

final class SharedInkLogTests: XCTestCase {
    func testReplayedEventDoesNotDuplicatePendingStroke() {
        var log = SharedInkLog()
        let mine = SharedInkEvent(id: "m", ink: Data([1]))
        let remote = SharedInkEvent(id: "r", ink: Data([2]))
        log.enqueue(mine)
        log.receive([remote])
        XCTAssertEqual(log.pending.count, 1)
        log.receive([mine, remote, mine])
        XCTAssertEqual(log.order.map(\.id), ["r", "m"])
        XCTAssertTrue(log.pending.isEmpty)
    }
}
