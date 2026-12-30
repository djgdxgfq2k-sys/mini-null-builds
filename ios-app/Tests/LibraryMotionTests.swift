import XCTest
import SwiftUI
@testable import NullMini

@MainActor final class LibraryMotionTests: XCTestCase {
    func testPushAndBackMirrorEachOther() {
        XCTAssertEqual(LibraryPageMotion.push.insertionEdge, .trailing)
        XCTAssertEqual(LibraryPageMotion.push.removalEdge, .leading)
        XCTAssertEqual(LibraryPageMotion.back.insertionEdge, .leading)
        XCTAssertEqual(LibraryPageMotion.back.removalEdge, .trailing)
        XCTAssertNil(LibraryPageMotion.fade.insertionEdge)
        XCTAssertNil(LibraryPageMotion.fade.removalEdge)
    }

    func testReduceMotionAndCapturesUseOneRule() {
        let push = LibraryMotion.push
        XCTAssertEqual(LibraryMotion.resolve(push, reduceMotion: false, capture: false), push)
        XCTAssertNotEqual(LibraryMotion.resolve(push, reduceMotion: true, capture: false), push)
        XCTAssertNil(LibraryMotion.resolve(push, reduceMotion: false, capture: true))
    }

    func testOnlyGridArtworkCanFlyInNormalMotion() {
        XCTAssertTrue(LibraryMotion.canFly(listLayout: false, reduceMotion: false, capture: false))
        XCTAssertFalse(LibraryMotion.canFly(listLayout: true, reduceMotion: false, capture: false))
        XCTAssertFalse(LibraryMotion.canFly(listLayout: false, reduceMotion: true, capture: false))
        XCTAssertFalse(LibraryMotion.canFly(listLayout: false, reduceMotion: false, capture: true))
    }

    func testMenuContentFitsMeasuredFrames() {
        let proposal = CGSize(width: 224, height: 800)
        let filter = UIHostingController(rootView: LibraryFilterMenu(selected: "Alle", select: { _ in }).buttonStyle(.solidPlain))
        let layout = UIHostingController(rootView: LibraryLayoutMenu(
            listLayout: false, sort: .title, ascending: true, selectObjects: {}, setLayout: { _ in }, setSort: { _ in })
            .buttonStyle(.solidPlain))
        XCTAssertEqual(filter.sizeThatFits(in: proposal).height, 118, accuracy: 0.5)
        XCTAssertEqual(layout.sizeThatFits(in: proposal).height, 288, accuracy: 0.5)
    }

    func testMenusGrowFromTheButtonAtReferenceSizeAndAfterClamping() {
        let screen = CGSize(width: 1180, height: 820)
        let left = CGRect(x: 22, y: 98, width: 54, height: 36)
        let right = CGRect(x: 1071, y: 98, width: 28, height: 36)
        let filter = LibraryMenuPlacement(menu: .filter, button: left, available: screen)
        let layout = LibraryMenuPlacement(menu: .layout, button: right, available: screen)
        XCTAssertEqual(filter.frame, CGRect(x: 20, y: 94, width: 224, height: 118))
        XCTAssertEqual(layout.frame, CGRect(x: 883, y: 94, width: 224, height: 288))
        let lowButton = CGRect(x: 282, y: 165, width: 28, height: 36)
        let small = LibraryMenuPlacement(menu: .layout, button: lowButton, available: CGSize(width: 320, height: 220))
        XCTAssertEqual(small.frame, CGRect(x: 80, y: 16, width: 224, height: 188))
        for (menu, button) in [(filter, left), (layout, right), (small, lowButton)] {
            XCTAssertEqual(menu.frame.minX + menu.frame.width * menu.anchor.x, button.midX, accuracy: 0.01)
            XCTAssertEqual(menu.frame.minY + menu.frame.height * menu.anchor.y, button.midY, accuracy: 0.01)
        }
    }

    func testCompactDrawerAndDockedPanelNeverOverlap() {
        let wide = LibrarySidebarLayout(width: 1180, pinned: true, drawerOpen: true)
        XCTAssertTrue(wide.docked)
        XCTAssertFalse(wide.floating)
        XCTAssertEqual(wide.panelWidth, 320)
        for pinned in [false, true] {
            let closed = LibrarySidebarLayout(width: 800, pinned: pinned, drawerOpen: false)
            XCTAssertTrue(closed.compact)
            XCTAssertFalse(closed.docked || closed.floating)
            let open = LibrarySidebarLayout(width: 320, pinned: pinned, drawerOpen: true)
            XCTAssertTrue(open.floating)
            XCTAssertFalse(open.docked)
            XCTAssertEqual(open.panelWidth, 280)
        }
    }

    func testInterruptedZoomCannotRemoveTheNextCover() throws {
        let opening = LibraryOpening()
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        opening.record("card", CGRect(x: 40, y: 60, width: 108, height: 150))
        opening.begin(itemID: "book", sourceKey: "card", image: UIImage(), visible: viewport)
        let first = try XCTUnwrap(opening.cover?.id)
        opening.begin(itemID: "book", sourceKey: "card", image: UIImage(), visible: viewport)
        let next = try XCTUnwrap(opening.cover?.id)
        XCTAssertNotEqual(first, next)
        opening.end(first)
        XCTAssertEqual(opening.cover?.id, next)
        opening.end(next)
        XCTAssertNil(opening.cover)
    }

    func testCoverSourceIsFoundOrFallsBackToAFade() {
        let visible = CGRect(x: 0, y: 100, width: 1180, height: 700)
        let card = CGRect(x: 250, y: 150, width: 108, height: 150)
        XCTAssertEqual(LibraryMotion.coverSource(frame: card, visible: visible), card)
        XCTAssertNil(LibraryMotion.coverSource(frame: nil, visible: visible))
        XCTAssertNil(LibraryMotion.coverSource(frame: card.offsetBy(dx: 0, dy: 900), visible: visible))
        XCTAssertNil(LibraryMotion.coverSource(frame: .zero, visible: visible))
        XCTAssertNil(LibraryMotion.coverSource(frame: .infinite, visible: visible))
        XCTAssertNil(LibraryMotion.coverSource(frame: card, visible: .zero))
        let edge = card.offsetBy(dx: visible.maxX - card.minX - 0.5, dy: 0)
        XCTAssertNil(LibraryMotion.coverSource(frame: edge, visible: visible))
        let partial = edge.offsetBy(dx: -50, dy: 0)
        XCTAssertEqual(LibraryMotion.coverSource(frame: partial, visible: visible), partial)

        let opening = LibraryOpening()
        let picture = UIImage()
        XCTAssertFalse(opening.begin(itemID: "a", sourceKey: "a", image: picture, visible: visible), "never laid out")
        opening.record("a", card)
        XCTAssertFalse(opening.begin(itemID: "a", sourceKey: "a", image: nil, visible: visible), "no thumbnail")
        XCTAssertTrue(opening.begin(itemID: "a", sourceKey: "a", image: picture, visible: visible))
        XCTAssertEqual(opening.cover?.source, card)
        opening.end()
        XCTAssertNil(opening.cover)
    }

    func testCoverEndsCentredInItsOwnShape() {
        let screen = CGSize(width: 1180, height: 820)
        let source = CGRect(x: 250, y: 150, width: 108, height: 150)
        let target = LibraryMotion.coverTarget(source: source, screen: screen)
        XCTAssertEqual(target.midX, 590, accuracy: 0.5)
        XCTAssertEqual(target.width / target.height, source.width / source.height, accuracy: 0.001)
        XCTAssertGreaterThan(target.width, 3 * source.width)
        XCTAssertLessThan(target.height, screen.height)
    }

    func testOnlyTheOpenControlStaysBright() {
        XCTAssertFalse(LibraryControl.filter.isDimmed(open: nil))
        XCTAssertFalse(LibraryControl.new.isDimmed(open: .new))
        XCTAssertTrue(LibraryControl.filter.isDimmed(open: .new))
        XCTAssertTrue(LibraryControl.sync.isDimmed(open: .layout))
        XCTAssertTrue(LibraryControl.layout.isDimmed(open: .item))
    }

    func testTitleAndScrollRestore() {
        XCTAssertEqual(LibraryMotion.titleProgress(minY: 0), 0)
        XCTAssertEqual(LibraryMotion.titleProgress(minY: 60), 0, "pulled down")
        XCTAssertEqual(LibraryMotion.titleProgress(minY: -80), 1)
        XCTAssertEqual(LibraryMotion.restoreAnchor(itemTop: 200, itemHeight: 200, viewport: 700), 0.4, accuracy: 0.001)
        XCTAssertEqual(LibraryMotion.restoreAnchor(itemTop: -50, itemHeight: 200, viewport: 700), 0)
        XCTAssertEqual(LibraryMotion.restoreAnchor(itemTop: 900, itemHeight: 200, viewport: 700), 1)
        XCTAssertEqual(LibraryMotion.restoreAnchor(itemTop: 10, itemHeight: 800, viewport: 700), 0)
    }

    func testRebuiltPreviewStartsWithItsLastPicture() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let page = NotebookPage()
        XCTAssertNil(NotebookThumbnail.lastShown(page: page, directory: directory, cover: true))
        let picture = UIImage()
        NotebookThumbnail.remember(picture, page: page, directory: directory, cover: true)
        XCTAssertTrue(NotebookThumbnail.lastShown(page: page, directory: directory, cover: true) === picture)
        XCTAssertNil(NotebookThumbnail.lastShown(page: page, directory: directory, cover: false))
    }
}
