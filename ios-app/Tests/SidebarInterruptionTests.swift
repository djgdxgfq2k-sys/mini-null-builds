import XCTest
import SwiftUI
@testable import NullMini

@MainActor final class SidebarInterruptionTests: XCTestCase {
    func testSplitViewKeepsRoomForThePage() {
        XCTAssertEqual(PageDrawerLayout(width: 1180, assistant: true).reservedWidth, 375)
        XCTAssertEqual(PageDrawerLayout(width: 820).reservedWidth, 375)
        XCTAssertEqual(PageDrawerLayout(width: 820, assistant: true).reservedWidth, 0)
        XCTAssertEqual(PageDrawerLayout(width: 650).reservedWidth, 0)
        XCTAssertEqual(PageDrawerLayout(width: 320).width, 320)
    }

    func testFloatingToolsStayOnScreenOnEitherSideOfUndo() {
        for width: CGFloat in [320, 375, 445, 600, 805, 1180] {
            for row in [ContextRow.ink, .shapes, .text, .eraser] {
                let left = FloatingBarPlacement(available: width, preferred: row.width, undoTrailing: false)
                let right = FloatingBarPlacement(available: width, preferred: row.width, undoTrailing: true)
                XCTAssertEqual(left.width, right.width)
                XCTAssertEqual(left.center + right.center, width)
                XCTAssertGreaterThanOrEqual(left.center - left.width / 2, InkRowLayout.sideRoom)
                XCTAssertLessThanOrEqual(left.center + left.width / 2, width - ReferenceLayout.floatingGap)
                if width >= row.width + 2 * InkRowLayout.sideRoom {
                    XCTAssertEqual(left.width, row.width)
                    XCTAssertEqual(left.center, width / 2)
                }
            }
        }
    }

    func testCloseBeforeOpeningStartsRestoresFullCanvas() {
        var slide = SidebarSlide(nil)
        slide.prepare(.pages, drawer: 320, motion: CanvasMotion(travel: 160, scale: 1.4, anchor: .center))
        XCTAssertFalse(slide.reversesPendingSlide(to: .search))
        XCTAssertTrue(slide.reversesPendingSlide(to: nil))
        let pending = slide.generation
        slide.settle(at: nil)
        XCTAssertEqual(slide, SidebarSlide(nil, generation: pending + 1))
    }

    func testReopenBeforeClosingStartsCanSwitchPanels() {
        var slide = SidebarSlide(.pages)
        slide.prepare(nil, drawer: 320, motion: CanvasMotion(travel: 160, scale: 0.7, anchor: .top))
        XCTAssertTrue(slide.reversesPendingSlide(to: .search))
        let pending = slide.generation
        slide.settle(at: .search)
        XCTAssertEqual(slide, SidebarSlide(.search, generation: pending + 1))
        XCTAssertFalse(slide.reversesPendingSlide(to: nil))
    }

    func testNormalCloseStillAnimatesOnceOpeningHasStarted() {
        var slide = SidebarSlide(nil)
        slide.prepare(.pages, drawer: 320, motion: CanvasMotion(travel: 160, scale: 1, anchor: .top))
        slide.slide()
        XCTAssertFalse(slide.reversesPendingSlide(to: nil))
    }
}
