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

    func testCoverSourceIsFoundOrFallsBackToAFade() {
        let visible = CGRect(x: 0, y: 100, width: 1180, height: 700)
        let card = CGRect(x: 250, y: 150, width: 108, height: 150)
        XCTAssertEqual(LibraryMotion.coverSource(frame: card, visible: visible), card)
        XCTAssertNil(LibraryMotion.coverSource(frame: nil, visible: visible))
        XCTAssertNil(LibraryMotion.coverSource(frame: card.offsetBy(dx: 0, dy: 900), visible: visible))
        XCTAssertNil(LibraryMotion.coverSource(frame: .zero, visible: visible))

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
