import SwiftUI
import XCTest
@testable import NullMini

final class AnswerHUDTests: XCTestCase {
    private let flash: [String: Any] = [
        "type": "hud_flash", "question_id": "q1",
        "headline": "Wasser bewegt sich zur Membran", "anchor": "Osmose"
    ]

    private func verified(corrected: Bool) -> [String: Any] {
        [
            "type": "hud_verified", "question_id": "q1",
            "headline": corrected ? "Wasser passiert die Membran" : "Wasser bewegt sich zur Membran",
            "anchor": "Osmose", "bullets": ["Wasser kann hindurch.", "Die gelösten Stoffe bleiben zurück."],
            "grounding_source": "worksheet", "confidence": 0.93, "correction_override": corrected
        ]
    }

    @MainActor func testEditorAlignment() {
        let alignment = AnswerHUD.alignment
        XCTAssertEqual(alignment.horizontal, .trailing)
        XCTAssertEqual(alignment.vertical, .top)
    }

    func testFlashThenVerified() {
        var state = AnswerHUDState()
        XCTAssertTrue(state.apply(["type": "question", "question_id": "q1"]))
        XCTAssertTrue(state.apply(flash))
        XCTAssertEqual(state.phase, .flash)
        XCTAssertEqual(state.anchor, "Osmose")
        XCTAssertTrue(state.bullets.isEmpty)
        XCTAssertTrue(state.apply(verified(corrected: false)))
        XCTAssertEqual(state.phase, .verified)
        XCTAssertEqual(state.bullets.count, 2)
        XCTAssertEqual(state.source?.label, "Blatt")
        XCTAssertEqual(state.confidence, 0.93)
        XCTAssertFalse(state.corrected)
        XCTAssertFalse(state.apply(flash))
    }

    func testVerifiedCorrectionReplacesHeadline() {
        var state = AnswerHUDState()
        state.apply(["type": "question", "question_id": "q1"])
        state.apply(flash)
        XCTAssertTrue(state.apply(verified(corrected: true)))
        XCTAssertTrue(state.corrected)
        XCTAssertEqual(state.headline, "Wasser passiert die Membran")
    }

    func testStaleAndMalformedFramesCannotReplaceCurrentAnswer() {
        var state = AnswerHUDState()
        state.apply(["type": "question", "question_id": "q1"])
        state.apply(flash)
        var malformed = verified(corrected: true)
        malformed["confidence"] = 1.1
        XCTAssertFalse(state.apply(malformed))
        XCTAssertEqual(state.phase, .flash)
        state.apply(["type": "question", "question_id": "q2"])
        XCTAssertFalse(state.apply(verified(corrected: true)))
        XCTAssertEqual(state.phase, .pending)
        XCTAssertTrue(state.headline.isEmpty)
    }

    func testAudioOnlyOptsIntoHUD() {
        let config = CompanionConfig(host: "dell.tail", port: 8088, token: "", tls: false)
        for path in ["/ws/audio", "/ws/ink"] {
            let url = config.url(path: path, sessionID: "abcdefgh", resumeFrom: 1)
            let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
            XCTAssertEqual(items?.first { $0.name == "hud" }?.value, path == "/ws/audio" ? "2" : nil)
        }
    }
}
