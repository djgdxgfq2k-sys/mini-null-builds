import XCTest
@testable import NullMini

@MainActor final class QuickControlsTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "quick-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testDefaultsAvoidCanvasUndoRedoTaps() {
        let map = QuickGestureMap.defaults
        XCTAssertEqual(map.gesture(for: .toggleZen), .fourFingerTap)
        XCTAssertEqual(map.action(for: .threeFingerLongPress), .answerLastQuestion)
        XCTAssertEqual(map.action(for: .fourFingerLongPress), .toggleMic)
        XCTAssertNil(map.action(for: .none))
        XCTAssertEqual(map.activeGestures.count, 3)
    }

    func testAssigningAGestureMovesIt() {
        var map = QuickGestureMap.defaults
        map.assign(.fourFingerTap, to: .toggleMic)
        XCTAssertEqual(map.action(for: .fourFingerTap), .toggleMic)
        XCTAssertEqual(map.gesture(for: .toggleZen), QuickGesture.none)
        map.assign(.none, to: .toggleMic)
        XCTAssertNil(map.action(for: .fourFingerTap))
    }

    func testMapPersistsAndBrokenDataFallsBack() {
        let defaults = freshDefaults()
        var map = QuickGestureMap.defaults
        map.assign(.edgeSwipeRight, to: .answerLastQuestion)
        map.save(to: defaults)
        XCTAssertEqual(QuickGestureMap.load(from: defaults), map)
        defaults.set(Data("nope".utf8), forKey: QuickGestureMap.storageKey)
        XCTAssertEqual(QuickGestureMap.load(from: defaults), .defaults)
        defaults.set(try? JSONEncoder().encode(["toggleZen": "warpDrive"]), forKey: QuickGestureMap.storageKey)
        XCTAssertEqual(QuickGestureMap.load(from: defaults).gesture(for: .toggleZen), .fourFingerTap)
    }

    func testZenStateNotifiesOnlyOnChange() {
        let state = QuickControlsState(defaults: freshDefaults())
        var events: [Bool] = []
        state.onZenChange = { events.append($0) }
        state.setZen(true); state.setZen(true); state.setZen(false)
        XCTAssertEqual(events, [true, false])
        XCTAssertFalse(state.zen)
    }

    func testInkParkingKeepsArrivalOrderAndHoldsEverythingDuringZen() {
        struct F: Equatable { let page: Int; let n: Int }
        let parked = [F(page: 1, n: 1), F(page: 2, n: 2), F(page: 1, n: 3)]
        XCTAssertTrue(InkParkingPolicy.shouldPark(framePage: 1, currentPage: 1, zen: true))
        XCTAssertTrue(InkParkingPolicy.shouldPark(framePage: 2, currentPage: 1, zen: false))
        XCTAssertFalse(InkParkingPolicy.shouldPark(framePage: 1, currentPage: 1, zen: false))
        let zen = InkParkingPolicy.release(parked, page: { $0.page }, currentPage: 1, zen: true)
        XCTAssertTrue(zen.ready.isEmpty); XCTAssertEqual(zen.remaining, parked)
        let out = InkParkingPolicy.release(parked, page: { $0.page }, currentPage: 1, zen: false)
        XCTAssertEqual(out.ready, [F(page: 1, n: 1), F(page: 1, n: 3)])
        XCTAssertEqual(out.remaining, [F(page: 2, n: 2)])
    }

    func testControllerZenKeepsAudioAndParksInk() {
        let controller = CompanionController()
        controller.setZen(true)
        XCTAssertTrue(controller.quick.zen)
        XCTAssertFalse(controller.listening)          // Zen never starts/stops the microphone by itself
        controller.setZen(false)
        XCTAssertFalse(controller.quick.zen)
    }
}
