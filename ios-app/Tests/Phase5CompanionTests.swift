import XCTest
import PencilKit
import UIKit
@testable import NullMini

final class Phase5CompanionTests: XCTestCase {
    // MARK: Exam Sprint

    func testDeckFlipMarkAndReviewRound() {
        var deck = SprintDeck(SprintCard.parse(["cards": [["q": "A?", "a": "a"], ["q": "B?", "a": "b"], ["q": "", "a": "x"], ["q": "C?", "a": "c"]]]))
        XCTAssertEqual(deck.progress.total, 3)
        deck.flipped = true
        deck.mark(.known)
        XCTAssertFalse(deck.flipped)
        deck.mark(.review)
        deck.mark(.known)
        XCTAssertTrue(deck.finished)
        XCTAssertEqual(deck.known, 2)
        XCTAssertEqual(deck.toReview.map(\.q), ["B?"])
        XCTAssertEqual(deck.json.first(where: { ($0["q"] as? String) == "B?" })?["status"] as? String, "review")
        deck.restartWithReview()
        XCTAssertEqual(deck.progress.total, 1)
        XCTAssertEqual(deck.current?.q, "B?")
        deck.mark(.known)
        XCTAssertTrue(deck.finished && deck.toReview.isEmpty)
        deck.mark(.review)   // past the end: no crash, nothing changes
        XCTAssertEqual(deck.known, 3)
    }

    func testOperatorQuestionAndFeynmanParsing() {
        let qs = OperatorQuestion.parse(["questions": [["operator": "Erläutern Sie", "question": "die Osmose.", "afb": "II", "points": 6,
                                                         "expectations": ["Membran", "Gefälle"]], ["question": "ohne Operator"]]])
        XCTAssertEqual(qs.count, 1)
        XCTAssertEqual(qs[0].points, 6)
        XCTAssertEqual(qs[0].json["expectations"] as? [String], ["Membran", "Gefälle"])
        XCTAssertNil(FeynmanResult(["score": 50]))
        let r = FeynmanResult(["score": 80, "missing": ["x"], "correction": "Satz eins. Satz zwei.", "concept": "Osmose"])
        XCTAssertEqual(r?.score, 80)
        XCTAssertEqual(r?.json(explanation: "e")["explanation"] as? String, "e")
    }

    // MARK: .goodnotes export payload

    func testTemplateMappingAndHex() {
        XCTAssertEqual(GoodnotesInkExport.template(for: "lined"), "lined")
        XCTAssertEqual(GoodnotesInkExport.template(for: "grid"), "grid")
        XCTAssertEqual(GoodnotesInkExport.template(for: "dotted"), "dotted")
        XCTAssertEqual(GoodnotesInkExport.template(for: "plain"), "blank")
        let c = GoodnotesInkExport.hex(UIColor(red: 1, green: 0, blue: 0.5, alpha: 0.5))
        XCTAssertEqual(c.hex, "#FF0080")
        XCTAssertEqual(c.alpha, 0.5, accuracy: 0.001)
        XCTAssertEqual(GoodnotesInkExport.hex(.black).hex, "#000000")
        XCTAssertEqual(GoodnotesInkExport.fileName("Bio/Chemie: Test"), "Bio_Chemie_ Test.goodnotes")
        XCTAssertEqual(GoodnotesInkExport.fileName("  "), "Notizbuch.goodnotes")
    }

    func testStrokeExportAppliesTransformAndInkType() throws {
        let points = (0..<20).map { i in
            PKStrokePoint(location: CGPoint(x: Double(i) * 5, y: 10), timeOffset: Double(i) * 0.01, size: CGSize(width: 3, height: 3),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pencil, color: .blue), path: PKStrokePath(controlPoints: points, creationDate: Date()),
                              transform: CGAffineTransform(translationX: 100, y: 50))
        let out = try XCTUnwrap(GoodnotesInkExport.stroke(stroke))
        XCTAssertEqual(out["ink"] as? String, PKInk.InkType.pencil.rawValue)
        let pts = try XCTUnwrap(out["points"] as? [[Double]])
        XCTAssertGreaterThan(pts.count, 10)
        XCTAssertEqual(pts.first?[0] ?? 0, 100, accuracy: 1)
        XCTAssertEqual(pts.first?[1] ?? 0, 60, accuracy: 1)
        XCTAssertEqual(pts.last?[0] ?? 0, 195, accuracy: 2)
        XCTAssertEqual(out["width"] as? Double ?? 0, 3, accuracy: 0.5)
    }

    func testPayloadReadsSavedDrawings() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var page = NotebookPage(); page.paper = "grid"
        let pts = (0..<5).map { PKStrokePoint(location: CGPoint(x: 10 + $0 * 10, y: 20), timeOffset: 0, size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2) }
        let drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: pts, creationDate: Date()))])
        try DrawingDisk.save(drawing, directory: dir, page: page.id)
        let payload = try GoodnotesInkExport.payload(pages: [page, NotebookPage()], directory: dir, title: "T")
        let pages = try XCTUnwrap(payload["pages"] as? [[String: Any]])
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages[0]["template"] as? String, "grid")
        XCTAssertEqual((pages[0]["strokes"] as? [Any])?.count, 1)
        XCTAssertEqual((pages[1]["strokes"] as? [Any])?.count, 0)
        XCTAssertThrowsError(try GoodnotesInkExport.payload(pages: [], directory: dir, title: "T"))
    }

    // MARK: Diagram collision boxes

    func testMergedBoxesJoinsNeighboursAndCaps() {
        let rects = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 12, y: 0, width: 10, height: 10),
                     CGRect(x: 200, y: 200, width: 5, height: 5), .null]
        let merged = CompanionController.mergedBoxes(rects)
        XCTAssertEqual(merged.count, 2)
        XCTAssertTrue(merged.contains(CGRect(x: 0, y: 0, width: 22, height: 10)))
        let many = (0..<50).map { CGRect(x: CGFloat($0) * 100, y: 0, width: 5, height: 5) }
        XCTAssertEqual(CompanionController.mergedBoxes(many, limit: 10).count, 10)
    }
}
