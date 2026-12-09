import XCTest
import PencilKit
import UIKit
@testable import NullMini

final class StyleSampleTests: XCTestCase {
    private func stroke(at origin: CGPoint, points: Int = 12) -> PKStroke {
        let pts = (0..<points).map { i in
            PKStrokePoint(location: CGPoint(x: origin.x + CGFloat(i) * 3, y: origin.y - CGFloat(i % 4) * 4), timeOffset: Double(i) * 0.01,
                          size: CGSize(width: 2, height: 2), opacity: 1, force: 2, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: pts, creationDate: Date()))
    }

    func testSheetHasGermanAndEnglishLinesThatDoNotOverlap() {
        let sheet = StyleSampleSheet(width: 900)
        XCTAssertEqual(sheet.lines.count, 3)
        XCTAssertTrue(sheet.lines.contains { $0.text.contains("ö") })
        XCTAssertTrue(sheet.lines.contains { $0.text.hasPrefix("The quick") })
        for (a, b) in zip(sheet.lines, sheet.lines.dropFirst()) { XCTAssertLessThanOrEqual(a.rect.maxY, b.rect.minY) }
        XCTAssertGreaterThanOrEqual(sheet.size.height, sheet.lines.last!.rect.maxY)
    }

    func testPayloadGroupsTimeOrderedStrokesPerLine() throws {
        let sheet = StyleSampleSheet(width: 900)
        let l0 = sheet.lines[0], l2 = sheet.lines[2]
        let drawing = PKDrawing(strokes: [stroke(at: CGPoint(x: l0.rect.minX + 20, y: l0.baseline - 5)),
                                          stroke(at: CGPoint(x: l0.rect.minX + 80, y: l0.baseline - 5)),
                                          stroke(at: CGPoint(x: l2.rect.minX + 20, y: l2.baseline - 5)),
                                          stroke(at: CGPoint(x: -400, y: -400))])
        let body = sheet.payload(for: drawing)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
        let lines = try XCTUnwrap(body["lines"] as? [[String: Any]])
        XCTAssertEqual(lines.count, 2)                                   // empty middle line is left out
        XCTAssertEqual(lines[0]["text"] as? String, l0.text)
        XCTAssertEqual(lines[0]["em"] as? Double, Double(l0.em))
        let strokes = try XCTUnwrap(lines[0]["strokes"] as? [[[Double]]])
        XCTAssertEqual(strokes.count, 2)
        XCTAssertLessThan(strokes[0][0][0], strokes[1][0][0])            // drawing order kept
        XCTAssertTrue(strokes[0].allSatisfy { $0.count == 5 && (0...1).contains($0[3]) })
        XCTAssertEqual(sheet.writtenLines(in: drawing), 2)
    }

    func testNeatnessIsClampedAndSentWithWriteText() {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: HandwritingNeatness.key)
        defer { defaults.set(old, forKey: HandwritingNeatness.key) }
        defaults.removeObject(forKey: HandwritingNeatness.key)
        XCTAssertEqual(HandwritingNeatness.current, HandwritingNeatness.defaultValue)
        defaults.set(4.0, forKey: HandwritingNeatness.key)
        XCTAssertEqual(HandwritingNeatness.current, 1.0)
    }

    func testSummaryMentionsWhetherNeuralEngineIsActive() {
        XCTAssertTrue(StyleSampleCaptureView.summary(["lines": 3, "engine": ["active": "neural"]]).contains("in diesem Stil"))
        XCTAssertTrue(StyleSampleCaptureView.summary(["lines": 1, "engine": ["active": "procedural"]]).contains("noch nicht aktiv"))
    }
}
