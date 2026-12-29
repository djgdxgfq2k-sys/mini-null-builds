import PencilKit
import XCTest
@testable import NullMini

@MainActor final class HandwritingTrainingTests: XCTestCase {
    private func stroke(_ type: PKInkingTool.InkType = .pen, from: CGPoint, to: CGPoint) -> PKStroke {
        let points = (0..<12).map { i -> PKStrokePoint in
            let t = CGFloat(i) / 11
            return PKStrokePoint(location: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), timeOffset: Double(i) * 0.01,
                                 size: CGSize(width: 2, height: 2), opacity: 1, force: 0.5, azimuth: 0, altitude: 1)
        }
        return PKStroke(ink: PKInk(type, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    func testOfflineSheetHasTheGermanPrompts() {
        let sheet = HandwritingTemplate.offline
        XCTAssertEqual(sheet.pages.count, 2)
        XCTAssertEqual(sheet.pages.map(\.boxes.count), [8, 8])
        XCTAssertEqual(sheet.pages[1].boxes.last?.id, "p2_b08")
        let text = sheet.pages.flatMap(\.boxes).map(\.prompt).joined()
        for part in ["Aufgabe 1", "abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "ä ö ü", "ß", "0 1 2 3 4 5 6 7 8 9", "→", "=", "+", "°", "€"] {
            XCTAssertTrue(text.contains(part), part)
        }
        for page in sheet.pages { for box in page.boxes { XCTAssertTrue(CGRect(origin: .zero, size: sheet.size).contains(box.rect), box.id) } }
    }

    func testParsesServerSheetAndRejectsJunk() {
        let json: [String: Any] = ["page_size": ["width": 595.28, "height": 841.89], "pages": [["page_index": 0, "title": "Eins", "boxes": [
            ["box_id": "p1_b01", "prompt": "Größe", "bbox": ["x": 42, "y": 92, "width": 511.28, "height": 74], "baseline_y": 145.28, "em_pt": 24]
        ]]]]
        XCTAssertEqual(HandwritingTemplate.parse(json)?.pages.first?.boxes.first, HandwritingTemplate.Box(id: "p1_b01", prompt: "Größe", rect: CGRect(x: 42, y: 92, width: 511.28, height: 74), baseline: 145.28, em: 24))
        XCTAssertNil(HandwritingTemplate.parse(["pages": []]))
        XCTAssertNil(HandwritingTemplate.parse(["pages": [["page_index": 0]]]))
    }

    func testCollectsPenInkInPageCoordinates() throws {
        let drawing = PKDrawing(strokes: [stroke(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 60, y: 20)), stroke(.marker, from: .zero, to: CGPoint(x: 9, y: 9))])
        let collected = HandwritingStroke.collect(from: drawing, applying: CGAffineTransform(translationX: 100, y: 0))
        XCTAssertEqual(collected.count, 1, "highlighter is not handwriting")
        let first = try XCTUnwrap(collected.first?.points.first)
        XCTAssertEqual(first.count, 5)
        XCTAssertEqual(first[0], 110, accuracy: 0.6)
        XCTAssertEqual(first[1], 20, accuracy: 0.6)
    }

    func testCountsWrittenBoxes() {
        let sheet = HandwritingTemplate.offline
        let drawing = PKDrawing(strokes: [stroke(from: CGPoint(x: 60, y: 140), to: CGPoint(x: 200, y: 140)), stroke(from: CGPoint(x: 60, y: 20), to: CGPoint(x: 200, y: 20))])
        XCTAssertEqual(sheet.written(in: drawing, page: 0), 1, "ink above the first box belongs to none")
        XCTAssertEqual(sheet.written(in: PKDrawing(), page: 1), 0)
    }

    func testPayloads() throws {
        let ink = [HandwritingStroke(width: 2, points: [[1, 2, 0, 0.5, 2], [3, 4, 0.1, 0.5, 2]])]
        let calibration = HandwritingPayload.calibration([1: ink, 0: []])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(calibration))
        XCTAssertEqual(calibration["auto_retrain"] as? Bool, false)
        let pages = try XCTUnwrap(calibration["pages"] as? [[String: Any]])
        XCTAssertEqual(pages.count, 1, "an empty page is not sent")
        XCTAssertEqual(pages[0]["page_index"] as? Int, 1)
        XCTAssertEqual((pages[0]["strokes"] as? [[String: Any]])?.first?["points"] as? [[Double]], ink[0].points)
        let page = HandwritingPayload.page(ink, notebook: "Bio")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(page))
        XCTAssertEqual(page["confirm"] as? Bool, false)
        XCTAssertEqual(page["notebook"] as? String, "Bio")
        let confirm = HandwritingPayload.confirmation(draft: "d1", lines: [HandwritingLine(id: "l1", text: "Osmose", confidence: 0.9), HandwritingLine(id: "l2", text: "xx", confidence: 0.2, accepted: false)])
        XCTAssertEqual(confirm["draft_id"] as? String, "d1")
        XCTAssertEqual((confirm["lines"] as? [[String: Any]])?.map { $0["accepted"] as? Bool }, [true, false])
    }

    func testRetrainStatus() {
        let running = RetrainStatus.parse(["state": "running", "progress": 0.4, "message": "Epoche 2", "user_samples": 12])
        XCTAssertTrue(running.active)
        XCTAssertEqual(running.progress, 0.4)
        let done = RetrainStatus.parse(["state": "completed", "progress": 1, "baseline_pass_rate": 0.5, "candidate_pass_rate": 0.75, "live_checkpoint": "/models/ductus-personal-90"])
        XCTAssertFalse(done.active)
        XCTAssertEqual(done.checkpoint, "ductus-personal-90")
        XCTAssertEqual(done.comparison, "Lesbarkeit im Test: vorher 50 %, jetzt 75 %")
        XCTAssertEqual(RetrainStatus.parse(["state": "???"]).state, .idle)
    }

    /// Recognise → untick → confirm → retrain → follow until finished, against a scripted server.
    func testPageFlowSendsOnlyConfirmedLinesAndFollowsTraining() async throws {
        var calls: [(path: String, body: [String: Any]?)] = []
        var polls = 0
        let model = HandwritingTrainingModel(pollInterval: .milliseconds(5)) { path, _, body, _ in
            calls.append((path, body))
            switch (path as NSString).lastPathComponent {
            case "ingest-page" where body?["draft_id"] == nil:
                return ["mode": "review", "draft_id": "d1", "lines": [["line_id": "l1", "text": "Osmose", "confidence": 0.9], ["line_id": "l2", "text": "Kringel", "confidence": 0.3]]]
            case "retrain-status":
                polls += 1
                return polls == 1 ? ["state": "completed", "progress": 1] : (polls < 4 ? ["state": "running", "progress": 0.5] : ["state": "completed", "progress": 1, "user_samples": 7])
            case "retrain": return ["state": "queued"]
            default: return [:]
            }
        }
        await model.ingestPage([HandwritingStroke(width: 2, points: [[0, 0, 0, 1, 2], [1, 1, 1, 1, 2]])], notebook: "Bio")
        XCTAssertEqual(model.phase, .review)
        model.lines[1].accepted = false
        await model.confirmLines()
        let sent = try XCTUnwrap(calls.first { $0.body?["draft_id"] != nil }?.body?["lines"] as? [[String: Any]])
        XCTAssertEqual(sent.map { $0["accepted"] as? Bool }, [true, false])
        XCTAssertEqual(model.status.state, .queued)
        for _ in 0..<400 where model.status.state != .completed { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(model.status.userSamples, 7, "the finished state of the previous run is not taken for the new one")
        XCTAssertGreaterThanOrEqual(polls, 4)
    }

    func testFailedConfirmationKeepsTheChecklist() async {
        let model = HandwritingTrainingModel { _, _, body, _ in
            if body?["draft_id"] != nil { throw CompanionHTTP.Failure.unreachable }
            return ["draft_id": "d1", "lines": [["line_id": "l1", "text": "Osmose"]]]
        }
        await model.ingestPage([HandwritingStroke(width: 2, points: [[0, 0, 0, 1, 2], [1, 1, 1, 1, 2]])], notebook: "Bio")
        await model.confirmLines()
        XCTAssertEqual(model.phase, .review)
        XCTAssertEqual(model.lines.count, 1)
        XCTAssertNotNil(model.failure)
    }
}
